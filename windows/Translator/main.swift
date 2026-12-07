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

/// Translate supported self-targeted controls, menu items and display links into typed
/// Swift callbacks. Unsupported Objective-C entry points
/// are reported before emitting the generated source.
private final class CompatibilityEdits: SyntaxVisitor {
    private(set) var errors: [String] = []
    private var attributes: [Int: AttributeSyntax] = [:]
    private var usedAttributes: Set<Int> = []
    private var edits: [Edit] = []
    private let fileName: String
    private let prepareApplication: Bool
    private let tree: SourceFileSyntax
    private let locations: SourceLocationConverter

    init(tree: SourceFileSyntax, file: String, prepareApplication: Bool = false) {
        self.tree = tree
        self.prepareApplication = prepareApplication
        locations = SourceLocationConverter(fileName: file, tree: tree)
        fileName = URL(fileURLWithPath: file).lastPathComponent
        super.init(viewMode: .sourceAccurate)
    }

    private func report(_ node: some SyntaxProtocol, _ message: String) {
        let location = locations.location(for: node.positionAfterSkippingLeadingTrivia)
        errors.append("\(location.file):\(location.line):\(location.column): \(message)")
    }

    override func visit(_ node: ImportDeclSyntax) -> SyntaxVisitorContinueKind {
        guard prepareApplication, node.importKindSpecifier == nil else { return .visitChildren }
        switch node.path.trimmedDescription {
        case "Carbon.HIToolbox": edits.append(Edit(node.path, "Carbon"))
        case "IOKit.ps": edits.append(Edit(node.path, "IOKitPowerSources"))
        default: break
        }
        return .skipChildren
    }

    override func visit(_ node: IfConfigDeclSyntax) -> SyntaxVisitorContinueKind {
        guard prepareApplication else { return .visitChildren }
        // Under `-parse-as-library`, Swift parses inactive `#if` branches at top level as
        // declaration lists and rejects top-level statements/expressions such as `runCraApplication()`.
        let topLevel = isTopLevel(node)
        if topLevel, node.clauses.count == 1, let clause = node.clauses.first,
           ["os(macOS)", "!os(Windows)", "canImport(ObjectiveC)"].contains(clause.condition?.trimmedDescription),
           containsTopLevelStatementsOrExpressions(clause.elements) {
            edits.append(Edit(node, ""))
            return .skipChildren
        }
        var matchedActiveBranch = false
        for clause in node.clauses {
            if matchedActiveBranch {
                if topLevel, case .statements(let statements) = clause.elements,
                   containsTopLevelStatementsOrExpressions(clause.elements) {
                    edits.append(Edit(statements, ""))
                }
                continue
            }
            switch clause.condition?.trimmedDescription {
            case "os(macOS)", "!os(Windows)", "canImport(ObjectiveC)":
                if topLevel, case .statements(let statements) = clause.elements,
                   containsTopLevelStatementsOrExpressions(clause.elements) {
                    edits.append(Edit(statements, ""))
                }
                continue
            case "os(Windows)", "!os(macOS)", "!canImport(ObjectiveC)", nil:
                if let elements = clause.elements { walk(elements) }
                matchedActiveBranch = true
            default:
                break
            }
            if !matchedActiveBranch { break }
        }
        return .skipChildren
    }

    override func visit(_ node: AttributeSyntax) -> SyntaxVisitorContinueKind {
        let name = node.attributeName.trimmedDescription
        if name == "objc" {
            attributes[node.positionAfterSkippingLeadingTrivia.utf8Offset] = node
        } else if name == "objcMembers" {
            if prepareApplication {
                attributes[node.positionAfterSkippingLeadingTrivia.utf8Offset] = node
            } else {
                report(node, "Unsupported Objective-C attribute @\(name)")
            }
        } else if ["IBAction", "IBOutlet", "IBInspectable"].contains(name) {
            if !prepareApplication { report(node, "Unsupported Objective-C attribute @\(name)") }
        }
        return .visitChildren
    }

    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        // Windows AppKit defines NSColor as a struct; strip `convenience` on its extension initializers.
        if prepareApplication,
           let convenience = node.modifiers.first(where: { $0.name.text == "convenience" }),
           let ext = directEnclosingExtension(from: Syntax(node)),
           ["NSColor", "AppKit.NSColor"].contains(ext.extendedType.trimmedDescription) {
            edits.append(Edit(convenience, ""))
        }
        return .visitChildren
    }

    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        guard prepareApplication else { return .visitChildren }
        // macOS private WindowServer CGS APIs are unavailable on Windows.
        if fileName == "PictureInPictureChrome.swift", node.name.text == "BackgroundCursor",
           node.memberBlock.trimmedDescription.contains("@convention(c)") {
            for member in node.memberBlock.members {
                if let alias = member.decl.as(TypeAliasDeclSyntax.self),
                   ["MainConnection", "SetProperty"].contains(alias.name.text) {
                    edits.append(Edit(alias, ""))
                } else if let variable = member.decl.as(VariableDeclSyntax.self),
                          variable.bindings.count == 1,
                          variable.bindings.first?.pattern.trimmedDescription == "calls" {
                    edits.append(Edit(variable, ""))
                } else if let function = member.decl.as(FunctionDeclSyntax.self),
                          function.name.text == "allow",
                          let body = function.body {
                    edits.append(Edit(body, "{ guard on != isAllowed else { return }; isAllowed = on }"))
                }
            }
            return .skipChildren
        }
        if fileName == "WindowSpaces.swift", node.name.text == "WindowSpaces",
           node.memberBlock.trimmedDescription.contains("@convention(c)") {
            for member in node.memberBlock.members {
                if let alias = member.decl.as(TypeAliasDeclSyntax.self),
                   ["MainConnection", "SpacesForWindows", "SpaceType", "ManagedSpaces"].contains(alias.name.text) {
                    edits.append(Edit(alias, ""))
                } else if let variable = member.decl.as(VariableDeclSyntax.self),
                          variable.bindings.count == 1,
                          let name = variable.bindings.first?.pattern.trimmedDescription,
                          ["connection", "spacesForWindows", "spaceType", "managedSpaces"].contains(name) {
                    edits.append(Edit(variable, ""))
                } else if let function = member.decl.as(FunctionDeclSyntax.self) {
                    switch function.name.text {
                    case "symbol":
                        edits.append(Edit(function, ""))
                    case "fullScreenSpaceCount":
                        if let body = function.body {
                            edits.append(Edit(body, "{ nil }"))
                        }
                    case "space":
                        if let body = function.body {
                            edits.append(Edit(body, "{ .unknown }"))
                        }
                    default:
                        break
                    }
                }
            }
            return .skipChildren
        }
        return .visitChildren
    }

    override func visit(_ node: TypeAliasDeclSyntax) -> SyntaxVisitorContinueKind {
        if prepareApplication, fileName == "WindowColourProbe.swift", node.name.text == "CaptureFn",
           let owner = ancestor(EnumDeclSyntax.self, from: Syntax(node)), owner.name.text == "WindowColourProbe",
           let attributed = node.initializer.value.as(AttributedTypeSyntax.self),
           let convention = attributed.attributes.compactMap({ $0.as(AttributeSyntax.self) })
               .first(where: { $0.attributeName.trimmedDescription == "convention" }) {
            edits.append(Edit(convention, ""))
        }
        return .visitChildren
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        guard prepareApplication else { return .visitChildren }
        if node.bindings.count == 1, let binding = node.bindings.first {
            let name = binding.pattern.trimmedDescription
            // Windows NSObject does not declare AppleScripting's `objectSpecifier`.
            if name == "objectSpecifier",
               binding.typeAnnotation?.type.trimmedDescription == "NSScriptObjectSpecifier?",
               let overrideModifier = node.modifiers.first(where: { $0.name.text == "override" }) {
                edits.append(Edit(overrideModifier, ""))
            }
            // macOS CoreGraphics WindowServer probe is unavailable on Windows.
            if fileName == "WindowColourProbe.swift", name == "capture",
               binding.typeAnnotation?.type.trimmedDescription == "CaptureFn?",
               let owner = ancestor(EnumDeclSyntax.self, from: Syntax(node)), owner.name.text == "WindowColourProbe",
               let initializer = binding.initializer?.value,
               initializer.trimmedDescription != "nil" {
                edits.append(Edit(initializer, "nil"))
                return .skipChildren
            }
            // macOS private NSThemeFrame._cornerRadius Objective-C runtime introspection.
            if fileName == "FloatingSidebar.swift", name == "cornersReadout",
               let getter = binding.accessorBlock?.accessors.as(CodeBlockItemListSyntax.self) {
                let statements = Array(getter)
                if let firstIndex = statements.firstIndex(where: { $0.item.as(TypeAliasDeclSyntax.self)?.name.text == "RadiusIMP" }),
                   let lastIndex = statements.firstIndex(where: {
                       $0.item.as(VariableDeclSyntax.self)?.bindings.first?.pattern.trimmedDescription == "panelRadius"
                   }),
                   firstIndex < lastIndex {
                    edits.append(Edit(from: statements[firstIndex], through: statements[lastIndex],
                                      "_ = frameView; let panelRadius: CGFloat? = nil"))
                    return .skipChildren
                }
            }
            // macOS private NSPanel._preventsActivation Objective-C runtime introspection.
            if fileName == "LittleWindowController.swift", name == "preventsActivation",
               let owner = ancestor(ClassDeclSyntax.self, from: Syntax(node)), owner.name.text == "LittleWindow",
               let block = binding.accessorBlock,
               block.trimmedDescription.contains("@convention(c)") {
                edits.append(Edit(block, "{ nil }"))
                return .skipChildren
            }
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        guard prepareApplication else { return .visitChildren }
        if fileName == "LittleWindowController.swift",
           let owner = ancestor(ClassDeclSyntax.self, from: Syntax(node)), owner.name.text == "LittleWindow",
           let body = node.body,
           body.trimmedDescription.contains("@convention(c)") {
            if node.name.text == "becomeActivating" {
                edits.append(Edit(body, "{ styleMask.remove(.nonactivatingPanel) }"))
                return .skipChildren
            }
            if node.name.text == "cornerRadius",
               node.modifiers.contains(where: { $0.name.text == "static" }) {
                edits.append(Edit(body, "{ LittleMetrics.cornerRadius }"))
                return .skipChildren
            }
        }
        return .visitChildren
    }

    override func visit(_ node: MacroExpansionExprSyntax) -> SyntaxVisitorContinueKind {
        guard node.macroName.text == "selector" else { return .visitChildren }
        if prepareApplication, let name = symbolicSelectorName(node) {
            edits.append(Edit(node, "AppKit.Selector(\"\(name)\")"))
        } else if let match = matchApplicationAction(node) ?? matchNotificationAction(node), prepareApplication || match.attribute != nil {
            if let attribute = match.attribute {
                usedAttributes.insert(attribute.positionAfterSkippingLeadingTrivia.utf8Offset)
            }
            edits.append(Edit(node, match.replacement))
        } else if node.arguments.count == 1, let argument = node.arguments.first, argument.label == nil,
                  let method = argument.expression.as(DeclReferenceExprSyntax.self),
                  method.argumentNames == nil || method.argumentNames?.arguments.map({ $0.name.text }) == ["_"],
                  let display = matchDisplayLinkSelector(node, method: method.baseName.text,
                                                         allowApplicationReceiver: prepareApplication) {
            if let attribute = display.attribute {
                usedAttributes.insert(attribute.positionAfterSkippingLeadingTrivia.utf8Offset)
            }
            edits.append(Edit(node, display.replacement))
        } else if prepareApplication, let match = matchPreparedAction(node, in: tree) {
            if let attribute = match.attribute {
                usedAttributes.insert(attribute.positionAfterSkippingLeadingTrivia.utf8Offset)
            }
            edits.append(Edit(node, match.replacement))
        } else if !prepareApplication {
            report(node, "Unsupported selector. Expected a typed AppKit action, a NotificationCenter observer or an NSView display link")
        }
        return .skipChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        if prepareApplication, fileName == "AppDelegate.swift",
           node.calledExpression.trimmedDescription == "PageWindowStart.install",
           node.arguments.isEmpty, node.trailingClosure == nil {
            edits.append(Edit(node, """
                CraCEFRuntime.setStartupTabFilter { [weak self] url, folder in
                    guard let self, let target = CraCEFRuntime.startupPageIdentity(url) else { return false }
                    let duplicate = self.store.allTabs().contains { item in
                        guard let raw = item.tab?.url, CraCEFRuntime.startupPageIdentity(raw) == target,
                              let space = self.store.spaceID(ofItem: item.id) else { return false }
                        return self.store.profileDirectoryName(space: space) == folder
                    }
                    if duplicate { CraLog.note("extension startup: suppressed duplicate tab") }
                    return duplicate
                }
                PageWindowStart.install()
                """))
            return .skipChildren
        }
        // The Windows CraCEF and AppKit protocols supply Swift defaults for optional
        // Objective-C requirements. The delegate itself is still weak and optional.
        if prepareApplication, let optional = node.calledExpression.as(OptionalChainingExprSyntax.self),
           let member = optional.expression.as(MemberAccessExprSyntax.self) {
            let methodName = member.declName.baseName.text
            if methodName == "browser",
               let receiver = member.base?.as(OptionalChainingExprSyntax.self)?.expression,
               ["delegate", "self.delegate"].contains(receiver.trimmedDescription),
               node.arguments.first?.expression.trimmedDescription == "self",
               let owner = ancestor(ClassDeclSyntax.self, from: Syntax(node)),
               owner.inheritanceClause?.inheritedTypes.first?.type.trimmedDescription == "CraBrowser" {
                switch node.arguments.map({ $0.label?.text }) {
                case [nil, "didChangeCommittedLoad"], [nil, "didReportBackgroundColor"],
                     [nil, "handsOffNavigationToURL", "method"]:
                    edits.append(Edit(optional.questionMark, ""))
                default: break
                }
            } else if ["windowDidBecomeKey", "windowDidResignKey", "windowDidResize", "menuNeedsUpdate"].contains(methodName),
                      let base = member.base?.as(OptionalChainingExprSyntax.self)?.expression,
                      isDelegateExpression(base) {
                edits.append(Edit(optional.questionMark, ""))
            }
        }
        // `(CraCEFRuntime.self as AnyObject).responds(to: ...)` -> `CraCEFRuntime.responds(to: ...)`
        if prepareApplication,
           let member = node.calledExpression.as(MemberAccessExprSyntax.self),
           member.declName.baseName.text == "responds",
           node.arguments.map({ $0.label?.text }) == ["to"],
           let tuple = member.base?.as(TupleExprSyntax.self),
           tuple.elements.count == 1, let element = tuple.elements.first, element.label == nil,
           let typeBase = anyObjectMetatypeOperand(element.expression) {
            edits.append(Edit(tuple, typeBase))
        }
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

    private func isDelegateExpression(_ expression: ExprSyntax) -> Bool {
        if let direct = expression.as(DeclReferenceExprSyntax.self) {
            return direct.baseName.text == "delegate"
        }
        if let member = expression.as(MemberAccessExprSyntax.self) {
            return member.declName.baseName.text == "delegate"
        }
        return false
    }

    private func anyObjectMetatypeOperand(_ expression: ExprSyntax) -> String? {
        guard let sequence = expression.as(SequenceExprSyntax.self) else { return nil }
        let parts = Array(sequence.elements)
        guard parts.count == 3,
              let metatype = parts[0].as(MemberAccessExprSyntax.self),
              metatype.declName.baseName.text == "self",
              let base = metatype.base?.trimmedDescription,
              let cast = parts[1].as(UnresolvedAsExprSyntax.self), cast.questionOrExclamationMark == nil,
              parts[2].as(TypeExprSyntax.self)?.type.as(IdentifierTypeSyntax.self)?.name.text == "AnyObject" else { return nil }
        return base
    }

    private func directEnclosingExtension(from node: Syntax) -> ExtensionDeclSyntax? {
        var parent = node.parent
        while let level = parent {
            if let ext = level.as(ExtensionDeclSyntax.self) { return ext }
            if level.is(ClassDeclSyntax.self) || level.is(StructDeclSyntax.self)
                || level.is(EnumDeclSyntax.self) || level.is(ActorDeclSyntax.self) {
                return nil
            }
            parent = level.parent
        }
        return nil
    }

    private func anyObjectOperand(_ expression: ExprSyntax) -> String? {
        guard let sequence = expression.as(SequenceExprSyntax.self) else { return nil }
        let parts = Array(sequence.elements)
        guard parts.count == 3, let operand = parts[0].as(DeclReferenceExprSyntax.self),
              let cast = parts[1].as(UnresolvedAsExprSyntax.self), cast.questionOrExclamationMark == nil,
              parts[2].as(TypeExprSyntax.self)?.type.as(IdentifierTypeSyntax.self)?.name.text == "AnyObject" else { return nil }
        return operand.baseName.text
    }

    private func isTopLevel(_ node: some SyntaxProtocol) -> Bool {
        var parent = node.parent
        while let level = parent {
            if level.is(SourceFileSyntax.self) { return true }
            if level.is(CodeBlockItemSyntax.self)
                || level.is(CodeBlockItemListSyntax.self)
                || level.is(IfConfigClauseSyntax.self)
                || level.is(IfConfigClauseListSyntax.self)
                || level.is(IfConfigDeclSyntax.self) {
                parent = level.parent
                continue
            }
            return false
        }
        return false
    }

    private func containsTopLevelStatementsOrExpressions(_ elements: IfConfigClauseSyntax.Elements?) -> Bool {
        guard case .statements(let statements) = elements else { return false }
        return statements.contains { item in
            switch item.item {
            case .stmt, .expr:
                return true
            case .decl(let decl):
                if let nestedIf = decl.as(IfConfigDeclSyntax.self) {
                    return nestedIf.clauses.contains { containsTopLevelStatementsOrExpressions($0.elements) }
                }
                return false
            }
        }
    }

    private func ancestor<T: SyntaxProtocol>(_ type: T.Type, from node: Syntax) -> T? {
        var parent = node.parent
        while let level = parent {
            if let match = level.as(type) { return match }
            parent = level.parent
        }
        return nil
    }

    func translate(_ source: String, file: String) throws -> String {
        let strippedAttributes: [AttributeSyntax]
        if prepareApplication {
            strippedAttributes = Array(attributes.values)
        } else {
            for (offset, attribute) in attributes.sorted(by: { $0.key < $1.key })
            where !usedAttributes.contains(offset) {
                report(attribute, "Unsupported @objc declaration without a translated selector")
            }
            strippedAttributes = usedAttributes.compactMap { attributes[$0] }
        }
        guard errors.isEmpty else { throw TranslationError(message: errors.joined(separator: "\n")) }
        let replacements = edits + strippedAttributes.map { Edit($0, "") }
        if prepareApplication, replacements.isEmpty { return source }
        var bytes = Array(source.utf8)
        for edit in replacements.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            let removed = bytes[edit.range]
            let newlines = prepareApplication ? removed.count(where: { $0 == 10 }) : 0
            let ending = removed.contains(13) ? "\r\n" : "\n"
            let replacement = edit.replacement + String(repeating: ending, count: newlines)
            bytes.replaceSubrange(edit.range, with: replacement.utf8)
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
    let adaptLoopObserver = args.first == "--adapt-main-loop-observer"
    let translateSelectors = args.first == "--translate-selectors"
    let prepareApplication = args.first == "--prepare-application"
    if extractSiteKey || adaptCarbon || adaptPower || adaptSigning || extractSigning || adaptLoopObserver || translateSelectors || prepareApplication { args.removeFirst() }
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
        let compatibility = CompatibilityEdits(tree: tree, file: input.path, prepareApplication: prepareApplication)
        compatibility.walk(tree)
        generated = try compatibility.translate(source, file: input.path)
    }
    if prepareApplication, generated == source {
        print(input.path)
    } else {
        if (try? String(contentsOf: output, encoding: .utf8)) != generated {
            try generated.write(to: output, atomically: true, encoding: .utf8)
        }
        if prepareApplication { print(output.path) }
    }
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
