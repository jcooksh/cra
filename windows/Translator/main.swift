import Foundation
import SwiftParser
import SwiftSyntax

private struct Edit {
    let range: Range<Int>
    let replacement: String

    init(_ node: some SyntaxProtocol, _ replacement: String) {
        self.init(from: node, through: node, replacement)
    }

    init(from first: some SyntaxProtocol, through last: some SyntaxProtocol, _ replacement: String) {
        range = first.positionAfterSkippingLeadingTrivia.utf8Offset..<last.endPositionBeforeTrailingTrivia.utf8Offset
        self.replacement = replacement
    }
}

private struct TranslationError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private func newestCopySigningSource(_ source: String, tree: SourceFileSyntax, input: URL,
                                     extract: Bool) throws -> String {
    let candidates = tree.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }.filter { $0.name.text == "NewestCopy" }
    guard input.lastPathComponent == "NewestCopy.swift", candidates.count == 1,
          let owner = candidates.first else {
        throw TranslationError(message: "Expected the upstream NewestCopy.swift enum.")
    }
    let methods = owner.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        .filter { $0.name.text == "teamID" }
    guard methods.count == 1, let method = methods.first, let statements = method.body?.statements,
          statements.count == 4,
          let declaration = statements.dropFirst().first?.item.as(VariableDeclSyntax.self),
          declaration.bindings.count == 1,
          let binding = declaration.bindings.first, binding.pattern.trimmedDescription == "info",
          let type = binding.typeAnnotation?.type, type.trimmedDescription == "CFDictionary?",
          let validation = statements.dropFirst(2).first?.item.as(GuardStmtSyntax.self),
          let create = validation.conditions.first?.condition.as(SequenceExprSyntax.self)?.elements.first?
            .as(FunctionCallExprSyntax.self),
          create.calledExpression.trimmedDescription == "SecStaticCodeCreateWithPath",
          let path = create.arguments.first?.expression, path.trimmedDescription == "bundle as CFURL",
          let result = statements.last?.item.as(ReturnStmtSyntax.self),
          let lookup = result.expression?.as(SequenceExprSyntax.self)?.elements.first?
            .as(SubscriptCallExprSyntax.self),
          let dictionary = lookup.calledExpression.as(OptionalChainingExprSyntax.self)?.expression,
          dictionary.trimmedDescription == "(info as? [String: Any])" else {
        throw TranslationError(message: "Unsupported Core Foundation bridges in NewestCopy.teamID.")
    }
    var edits = [Edit(type, "[String: Any]?"), Edit(path, "bundle"), Edit(dictionary, "info")]
    let locations = SourceLocationConverter(fileName: input.path, tree: tree)
    let originalLine = locations.location(for: method.positionAfterSkippingLeadingTrivia).line
    let methodStart = method.positionAfterSkippingLeadingTrivia.utf8Offset
    var bytes = Array(source.utf8)
    if extract {
        // Give the focused check access to the same method generated for the app.
        guard let access = method.modifiers.first(where: { $0.name.text == "private" }) else {
            throw TranslationError(message: "Expected private NewestCopy.teamID.")
        }
        edits.append(Edit(access, ""))
        bytes = Array(bytes[methodStart..<method.endPositionBeforeTrailingTrivia.utf8Offset])
    }
    let offset = extract ? methodStart : 0
    for edit in edits.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
        bytes.replaceSubrange((edit.range.lowerBound - offset)..<(edit.range.upperBound - offset), with: edit.replacement.utf8)
    }
    let translated = String(decoding: bytes, as: UTF8.self)
    let location = "#sourceLocation(file: \(String(reflecting: input.path)), line: \(extract ? originalLine : 1))\n"
    if extract {
        return "import Foundation\nimport Security\nenum NewestCopy {\n" + location + translated + "\n#sourceLocation()\n}\n"
    }
    return location + translated + "\n#sourceLocation()\n"
}

/// Translate supported self-targeted controls and display links into typed
/// Swift callbacks. Unsupported Objective-C entry points
/// are reported before emitting the generated source.
private final class CompatibilityEdits: SyntaxVisitor {
    private(set) var errors: [String] = []
    private var attributes: [Int: AttributeSyntax] = [:]
    private var usedAttributes: Set<Int> = []
    private var edits: [Edit] = []
    private let fileName: String
    private let locations: SourceLocationConverter

    init(tree: SourceFileSyntax, file: String) {
        locations = SourceLocationConverter(fileName: file, tree: tree)
        fileName = URL(fileURLWithPath: file).lastPathComponent
        super.init(viewMode: .sourceAccurate)
    }

    private func report(_ node: some SyntaxProtocol, _ message: String) {
        let location = locations.location(for: node.positionAfterSkippingLeadingTrivia)
        errors.append("\(location.file):\(location.line):\(location.column): \(message)")
    }

    override func visit(_ node: AttributeSyntax) -> SyntaxVisitorContinueKind {
        let name = node.attributeName.trimmedDescription
        if name == "objc" {
            attributes[node.positionAfterSkippingLeadingTrivia.utf8Offset] = node
        } else if ["objcMembers", "IBAction", "IBOutlet", "IBInspectable"].contains(name) {
            report(node, "Unsupported Objective-C attribute @\(name)")
        }
        return .visitChildren
    }

    override func visit(_ node: MacroExpansionExprSyntax) -> SyntaxVisitorContinueKind {
        guard node.macroName.text == "selector" else { return .visitChildren }
        guard node.arguments.count == 1, let argument = node.arguments.first, argument.label == nil,
              let method = argument.expression.as(DeclReferenceExprSyntax.self), method.argumentNames == nil else {
            report(node, "Expected an unqualified Swift instance method for the selector")
            return .skipChildren
        }
        if let display = matchDisplayLinkSelector(node, method: method.baseName.text) {
            usedAttributes.insert(display.attribute.positionAfterSkippingLeadingTrivia.utf8Offset)
            edits.append(Edit(node, display.replacement))
            return .skipChildren
        }

        guard let sequence = node.parent?.parent?.as(SequenceExprSyntax.self),
              let (targetName, _) = assignment(sequence), targetName == "action",
              sequence.elements.last?.id == node.id,
              let initializer = ancestor(InitializerDeclSyntax.self, from: Syntax(sequence)),
              let owner = ancestor(ClassDeclSyntax.self, from: Syntax(initializer)),
              owner.modifiers.contains(where: { $0.name.text == "final" }),
              owner.inheritanceClause?.inheritedTypes.first?.type.as(IdentifierTypeSyntax.self)?.name.text == "NSButton",
              hasSelfTarget(before: sequence, in: initializer),
              let attribute = actionAttribute(named: method.baseName.text, in: owner) else {
            report(node, "Unsupported selector. Expected a self-targeted NSButton action or an NSView display link")
            return .skipChildren
        }

        usedAttributes.insert(attribute.positionAfterSkippingLeadingTrivia.utf8Offset)
        let methodName = method.baseName.trimmedDescription
        let typeName = owner.name.trimmedDescription
        edits.append(Edit(node, "AppKit.Selector(\(typeName).self) { target in target.\(methodName)() }"))
        return .skipChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        if let call = node.calledExpression.as(MemberAccessExprSyntax.self),
           let base = call.base, let function = ancestor(FunctionDeclSyntax.self, from: Syntax(node)),
           let owner = ancestor(EnumDeclSyntax.self, from: Syntax(function)) {
            if fileName == "ChromiumLocale.swift", owner.name.text == "ChromiumLocale", function.name.text == "pick",
               base.trimmedDescription == "Bundle", call.declName.baseName.text == "preferredLocalizations" {
                guard node.arguments.map({ $0.label?.text }) == ["from", "forPreferences"] else {
                    report(node, "Unsupported Bundle localization arguments")
                    return .skipChildren
                }
                edits.append(Edit(base, "CraWindowsFoundation"))
            } else if fileName == "CommandBarScore.swift", owner.name.text == "CommandBarScore",
                      ["unicodeScore", "stringScore"].contains(function.name.text),
                      call.declName.baseName.text == "contains",
                      ["(t + \" \" + u)", "t", "u", "bareHost", "hay"].contains(base.trimmedDescription) {
                guard node.arguments.count == 1, node.arguments.first?.label == nil,
                      node.trailingClosure == nil, node.additionalTrailingClosures.isEmpty else {
                    report(node, "Unsupported command-bar String.contains arguments")
                    return .skipChildren
                }
                edits.append(Edit(call.declName.baseName, "craContainsWholeCharacters"))
            }
        }
        guard fileName == "SettingsMerge.swift",
              let call = node.calledExpression.as(MemberAccessExprSyntax.self),
              call.declName.baseName.text == "isEqual" else { return .visitChildren }
        guard let function = ancestor(FunctionDeclSyntax.self, from: Syntax(node)), function.name.text == "same",
              function.modifiers.contains(where: { $0.name.text == "static" }),
              let owner = ancestor(EnumDeclSyntax.self, from: Syntax(function)), owner.name.text == "SettingsMerge",
              let base = call.base?.as(TupleExprSyntax.self), base.elements.count == 1,
              let lhs = base.elements.first, lhs.label == nil, anyObjectOperand(lhs.expression) == "a",
              node.arguments.count == 1, let rhs = node.arguments.first, rhs.label == nil,
              anyObjectOperand(rhs.expression) == "b", node.trailingClosure == nil,
              node.additionalTrailingClosures.isEmpty else {
            report(node, "Unsupported dynamic equality in SettingsMerge")
            return .skipChildren
        }

        // These operands are JSONSerialization values. On Windows the same
        // Foundation comparison is available on a typed NSObject receiver.
        edits.append(Edit(node, "((a as? NSObject)?.isEqual(b as AnyObject) ?? false)"))
        return .skipChildren
    }

    override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
        guard fileName == "ArcThemeImport.swift",
              let owner = ancestor(EnumDeclSyntax.self, from: Syntax(node)), owner.name.text == "ArcThemeImport"
        else { return .visitChildren }
        let parts = Array(node.elements)
        let casts = parts.indices.dropLast().filter { index in
            parts[index].as(UnresolvedAsExprSyntax.self)?.questionOrExclamationMark?.text == "?" &&
            parts[index + 1].as(TypeExprSyntax.self)?.type.as(IdentifierTypeSyntax.self)?.name.text == "Double"
        }
        if casts.isEmpty { return .visitChildren }
        guard casts == [1] else {
            report(node, "Unsupported position of an Arc theme optional Double cast")
            return .skipChildren
        }
        edits.append(Edit(from: parts[0], through: parts[2], "CraWindowsFoundation.double(\(parts[0].trimmedDescription))"))
        return .visitChildren
    }

    private func anyObjectOperand(_ expression: ExprSyntax) -> String? {
        guard let sequence = expression.as(SequenceExprSyntax.self) else { return nil }
        let parts = Array(sequence.elements)
        guard parts.count == 3, let operand = parts[0].as(DeclReferenceExprSyntax.self),
              let cast = parts[1].as(UnresolvedAsExprSyntax.self), cast.questionOrExclamationMark == nil,
              parts[2].as(TypeExprSyntax.self)?.type.as(IdentifierTypeSyntax.self)?.name.text == "AnyObject" else { return nil }
        return operand.baseName.text
    }

    private func ancestor<T: SyntaxProtocol>(_ type: T.Type, from node: Syntax) -> T? {
        var parent = node.parent
        while let level = parent {
            if let match = level.as(type) { return match }
            parent = level.parent
        }
        return nil
    }

    private func assignment(_ expression: SequenceExprSyntax) -> (name: String, value: ExprSyntax)? {
        let elements = Array(expression.elements)
        guard elements.count == 3, let ref = elements[0].as(DeclReferenceExprSyntax.self),
              elements[1].is(AssignmentExprSyntax.self) else { return nil }
        return (ref.baseName.text, elements[2])
    }

    /// Match the adjacent target/action statements that end the initializer.
    /// A conditional target or further mutations require another translation rule.
    private func hasSelfTarget(before action: SequenceExprSyntax, in initializer: InitializerDeclSyntax) -> Bool {
        guard let body = initializer.body else { return false }
        let statements = Array(body.statements)
        guard statements.count >= 2, statements.last?.item.as(SequenceExprSyntax.self)?.id == action.id,
              let target = statements[statements.count - 2].item.as(SequenceExprSyntax.self),
              let (name, value) = assignment(target), name == "target" else { return false }
        return value.as(DeclReferenceExprSyntax.self)?.baseName.text == "self"
    }

    private func actionAttribute(named name: String, in owner: ClassDeclSyntax) -> AttributeSyntax? {
        let matching = owner.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }.filter { $0.name.text == name }
        guard matching.count == 1, let method = matching.first, method.body != nil,
              method.signature.parameterClause.parameters.isEmpty, method.signature.effectSpecifiers == nil,
              method.signature.returnClause == nil, method.genericParameterClause == nil,
              !method.modifiers.contains(where: { ["class", "static"].contains($0.name.text) }) else { return nil }
        return method.attributes.compactMap { $0.as(AttributeSyntax.self) }.first {
            $0.attributeName.trimmedDescription == "objc" && $0.arguments == nil
        }
    }

    func translate(_ source: String, file: String) throws -> String {
        for (offset, attribute) in attributes where !usedAttributes.contains(offset) {
            report(attribute, "Unsupported @objc declaration without a translated selector")
        }
        guard errors.isEmpty else { throw TranslationError(message: errors.joined(separator: "\n")) }
        let replacements = edits + usedAttributes.compactMap { attributes[$0].map { Edit($0, "") } }
        var bytes = Array(source.utf8)
        for edit in replacements.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            bytes.replaceSubrange(edit.range, with: edit.replacement.utf8)
        }
        return "#sourceLocation(file: \(String(reflecting: file)), line: 1)\n"
            + String(decoding: bytes, as: UTF8.self) + "\n#sourceLocation()\n"
    }
}

/// The isolated CEF proof needs SiteKey, not the unrelated AppSettings
/// extensions that share LinkRouting.swift. Emit the original declaration verbatim.
private func siteKeySource(from tree: SourceFileSyntax, input: URL) throws -> String {
    let declarations = tree.statements.compactMap { $0.item.as(EnumDeclSyntax.self) }.filter { $0.name.text == "SiteKey" }
    let imports = tree.statements.compactMap { $0.item.as(ImportDeclSyntax.self) }
    guard input.lastPathComponent == "LinkRouting.swift", declarations.count == 1, let declaration = declarations.first,
          imports.count == 1, let foundation = imports.first, foundation.path.trimmedDescription == "Foundation" else {
        throw TranslationError(message: "Expected the upstream LinkRouting.swift with Foundation and exactly one SiteKey declaration")
    }
    let locations = SourceLocationConverter(fileName: input.path, tree: tree)
    let line = locations.location(for: declaration.positionAfterSkippingLeadingTrivia).line
    return foundation.trimmedDescription + "\n#sourceLocation(file: \(String(reflecting: input.path)), line: \(line))\n"
        + declaration.trimmedDescription + "\n#sourceLocation()\n"
}

/// Extract the original pixel normalization for a focused check without the app's Dock dependencies.
private func appIconNormalizationSource(from tree: SourceFileSyntax, input: URL) throws -> String {
    let owners = tree.statements.compactMap { $0.item.as(ClassDeclSyntax.self) }.filter { $0.name.text == "AppIconManager" }
    guard input.lastPathComponent == "AppIconManager.swift", owners.count == 1, let owner = owners.first else {
        throw TranslationError(message: "Expected the upstream AppIconManager.swift class.")
    }
    let members = owner.memberBlock.members.map(\.decl)
    let locations = SourceLocationConverter(fileName: input.path, tree: tree)
    func source(_ declaration: DeclSyntax) -> String {
        let line = locations.location(for: declaration.positionAfterSkippingLeadingTrivia).line
        return "#sourceLocation(file: \(String(reflecting: input.path)), line: \(line))\n"
            + declaration.trimmedDescription + "\n#sourceLocation()\n"
    }
    let gridBody = members.filter { declaration in
        guard let variable = declaration.as(VariableDeclSyntax.self), variable.bindings.count == 1 else { return false }
        return variable.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "gridBody"
    }
    guard gridBody.count == 1, let grid = gridBody.first else {
        throw TranslationError(message: "Expected one AppIconManager.gridBody declaration.")
    }
    let methods = try ["iconPNG", "analyse", "bitmap", "fit"].map { name in
        let matching = members.filter { $0.as(FunctionDeclSyntax.self)?.name.text == name }
        guard matching.count == 1, let declaration = matching.first else {
            throw TranslationError(message: "Expected one AppIconManager.\(name) declaration.")
        }
        return source(declaration)
    }
    return "import AppKit\nimport Foundation\n@MainActor enum AppIconManager {\n"
        + source(grid) + methods.joined() + "}\n"
}

private func platformImportSource(_ source: String, tree: SourceFileSyntax, input: URL,
                                  oldPath: String, newPath: String) throws -> String {
    let imports = tree.statements.compactMap { $0.item.as(ImportDeclSyntax.self) }
        .filter { $0.path.trimmedDescription == oldPath && $0.importKindSpecifier == nil }
    guard imports.count == 1, let entry = imports.first else {
        throw TranslationError(message: "Expected exactly one top-level \(oldPath) import in \(input.lastPathComponent).")
    }
    let edit = Edit(entry.path, newPath)
    var bytes = Array(source.utf8)
    bytes.replaceSubrange(edit.range, with: edit.replacement.utf8)
    return "#sourceLocation(file: \(String(reflecting: input.path)), line: 1)\n"
        + String(decoding: bytes, as: UTF8.self) + "\n#sourceLocation()\n"
}

do {
    var args = Array(CommandLine.arguments.dropFirst())
    let extractSiteKey = args.first == "--extract-site-key"
    let adaptCarbon = args.first == "--adapt-carbon-import"
    let adaptPower = args.first == "--adapt-power-source-import"
    let adaptSigning = args.first == "--adapt-newest-copy-signing"
    let extractSigning = args.first == "--extract-newest-copy-signing"
    let extractAppIconNormalization = args.first == "--extract-app-icon-normalization"
    let adaptLoopObserver = args.first == "--adapt-main-loop-observer"
    if extractSiteKey || adaptCarbon || adaptPower || adaptSigning || extractSigning || adaptLoopObserver || extractAppIconNormalization {
        args.removeFirst()
    }
    guard args.count == 2 else {
        throw TranslationError(message: "Usage: translate-button-actions [mode] source.swift generated.swift")
    }
    let input = URL(fileURLWithPath: args[0]).standardizedFileURL
    let output = URL(fileURLWithPath: args[1]).standardizedFileURL
    guard input.resolvingSymlinksInPath() != output.resolvingSymlinksInPath() else {
        throw TranslationError(message: "Generated output must differ from the original source path.")
    }
    let source = try String(contentsOf: input, encoding: .utf8)
    let tree = Parser.parse(source: source)
    guard !tree.hasError else { throw TranslationError(message: "The input Swift source contains a parse error.") }
    let generated: String
    if extractSiteKey {
        generated = try siteKeySource(from: tree, input: input)
    } else if extractAppIconNormalization {
        generated = try appIconNormalizationSource(from: tree, input: input)
    } else if adaptCarbon {
        generated = try platformImportSource(source, tree: tree, input: input,
                                             oldPath: "Carbon.HIToolbox", newPath: "Carbon")
    } else if adaptPower {
        generated = try platformImportSource(source, tree: tree, input: input,
                                             oldPath: "IOKit.ps", newPath: "IOKitPowerSources")
    } else if adaptSigning || extractSigning {
        generated = try newestCopySigningSource(source, tree: tree, input: input, extract: extractSigning)
    } else if adaptLoopObserver {
        guard input.lastPathComponent == "MainLoopObserver.swift" else {
            throw TranslationError(message: "Expected the upstream MainLoopObserver.swift.")
        }
        generated = "import CoreFoundation\n#sourceLocation(file: \(String(reflecting: input.path)), line: 1)\n"
            + source + "\n#sourceLocation()\n"
    } else {
        let compatibility = CompatibilityEdits(tree: tree, file: input.path)
        compatibility.walk(tree)
        generated = try compatibility.translate(source, file: input.path)
    }
    try generated.write(to: output, atomically: true, encoding: .utf8)
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
