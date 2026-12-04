import Foundation
import SwiftParser
import SwiftSyntax

private struct Edit {
    let range: Range<Int>
    let replacement: String

    init(_ node: some SyntaxProtocol, _ replacement: String) {
        range = node.positionAfterSkippingLeadingTrivia.utf8Offset..<node.endPositionBeforeTrailingTrivia.utf8Offset
        self.replacement = replacement
    }
}

private struct TranslationError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// The initial compatibility case is a self-targeted button, with a single
/// Swift instance method as its action. Unsupported Objective-C entry points
/// are reported before emitting the generated source.
private final class ButtonActions: SyntaxVisitor {
    private(set) var errors: [String] = []
    private var attributes: [Int: AttributeSyntax] = [:]
    private var usedAttributes: Set<Int> = []
    private var selectors: [Edit] = []
    private let locations: SourceLocationConverter

    init(tree: SourceFileSyntax, file: String) {
        locations = SourceLocationConverter(fileName: file, tree: tree)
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
              let method = argument.expression.as(DeclReferenceExprSyntax.self), method.argumentNames == nil,
              let sequence = node.parent?.parent?.as(SequenceExprSyntax.self),
              let (targetName, _) = assignment(sequence), targetName == "action",
              sequence.elements.last?.id == node.id,
              let initializer = ancestor(InitializerDeclSyntax.self, from: Syntax(sequence)),
              let owner = ancestor(ClassDeclSyntax.self, from: Syntax(initializer)),
              owner.modifiers.contains(where: { $0.name.text == "final" }),
              owner.inheritanceClause?.inheritedTypes.first?.type.as(IdentifierTypeSyntax.self)?.name.text == "NSButton",
              hasSelfTarget(before: sequence, in: initializer),
              let attribute = actionAttribute(named: method.baseName.text, in: owner) else {
            report(node, "Only self-targeted NSButton actions with a parameterless @objc instance method are supported")
            return .skipChildren
        }

        usedAttributes.insert(attribute.positionAfterSkippingLeadingTrivia.utf8Offset)
        let methodName = method.baseName.trimmedDescription
        let typeName = owner.name.trimmedDescription
        selectors.append(Edit(node, "AppKit.Selector(\(typeName).self) { target in target.\(methodName)() }"))
        return .skipChildren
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
            report(attribute, "Unsupported @objc declaration without a translated button action")
        }
        guard errors.isEmpty else { throw TranslationError(message: errors.joined(separator: "\n")) }
        let edits = selectors + usedAttributes.compactMap { attributes[$0].map { Edit($0, "") } }
        var bytes = Array(source.utf8)
        for edit in edits.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            bytes.replaceSubrange(edit.range, with: edit.replacement.utf8)
        }
        return "#sourceLocation(file: \(String(reflecting: file)), line: 1)\n"
            + String(decoding: bytes, as: UTF8.self) + "\n#sourceLocation()\n"
    }
}

do {
    let args = CommandLine.arguments
    guard args.count == 3 else { throw TranslationError(message: "Usage: translate-button-actions source.swift generated.swift") }
    let input = URL(fileURLWithPath: args[1]).standardizedFileURL
    let output = URL(fileURLWithPath: args[2]).standardizedFileURL
    guard input.resolvingSymlinksInPath() != output.resolvingSymlinksInPath() else {
        throw TranslationError(message: "Generated output must differ from the original source path.")
    }
    let source = try String(contentsOf: input, encoding: .utf8)
    let tree = Parser.parse(source: source)
    guard !tree.hasError else { throw TranslationError(message: "The input Swift source contains a parse error.") }
    let actions = ButtonActions(tree: tree, file: input.path)
    actions.walk(tree)
    let generated = try actions.translate(source, file: input.path)
    try generated.write(to: output, atomically: true, encoding: .utf8)
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
