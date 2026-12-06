import SwiftSyntax

/// A field editor reports standard command selectors by name. Only translate
/// identity comparisons here. An invocation needs a real target and action.
func comparedTextCommand(_ selector: MacroExpansionExprSyntax) -> String? {
    guard selector.arguments.count == 1, let argument = selector.arguments.first, argument.label == nil,
          let reference = argument.expression.as(MemberAccessExprSyntax.self),
          let base = reference.base?.trimmedDescription, ["NSResponder", "AppKit.NSResponder"].contains(base),
          reference.declName.argumentNames?.arguments.map({ $0.name.text }) == ["_"] else { return nil }
    let command = reference.declName.baseName.text
    let commands = ["cancelOperation", "complete", "deleteBackward", "insertBacktab", "insertLineBreak",
                    "insertNewline", "insertNewlineIgnoringFieldEditor", "insertTab", "moveDown", "moveRight",
                    "moveToEndOfLine", "moveUp"]
    guard commands.contains(command) else { return nil }
    if let pattern = selector.parent?.as(ExpressionPatternSyntax.self), pattern.parent?.is(SwitchCaseItemSyntax.self) == true {
        return command + ":"
    }
    guard let comparison = selector.parent?.parent?.as(SequenceExprSyntax.self) else { return nil }
    let elements = Array(comparison.elements)
    guard elements.count == 3, elements.first?.id == selector.id || elements.last?.id == selector.id,
          let operation = elements[1].as(BinaryOperatorExprSyntax.self), ["==", "!="].contains(operation.operator.text)
    else { return nil }
    return command + ":"
}

/// Convert a `#selector(...)` argument into its Objective-C selector string
/// (e.g. `uninstallExtension(_:profilePath:)` -> `"uninstallExtension:profilePath:"`).
func objcSelectorName(from expression: ExprSyntax) -> String? {
    let declName: DeclReferenceExprSyntax
    if let direct = expression.as(DeclReferenceExprSyntax.self) {
        declName = direct
    } else if let member = expression.as(MemberAccessExprSyntax.self) {
        declName = member.declName
    } else {
        return nil
    }
    let base = declName.baseName.text
    guard let argumentNames = declName.argumentNames else { return base }
    let labels = argumentNames.arguments.map { $0.name.text }
    guard !labels.isEmpty else { return base }
    var result = base
    for (index, label) in labels.enumerated() {
        if index == 0 {
            if label == "_" {
                result += ":"
            } else {
                result += label.prefix(1).uppercased() + label.dropFirst() + ":"
            }
        } else {
            result += (label == "_" ? "" : label) + ":"
        }
    }
    return result
}

/// Lower symbolic `#selector(...)` uses in `--prepare-application`: switch cases,
/// equality checks, `responds(to:)`, `tryToPerform(_:with:)`, and responder-chain
/// `sendAction(_:to:from:)`.
func symbolicSelectorName(_ selector: MacroExpansionExprSyntax) -> String? {
    if let textCommand = comparedTextCommand(selector) { return textCommand }
    guard selector.arguments.count == 1, let argument = selector.arguments.first, argument.label == nil,
          let name = objcSelectorName(from: argument.expression) else { return nil }

    // `case #selector(...):` in a switch statement (e.g. validateMenuItem).
    if let pattern = selector.parent?.as(ExpressionPatternSyntax.self),
       pattern.parent?.is(SwitchCaseItemSyntax.self) == true {
        return name
    }

    // `action == #selector(...)` or `#selector(...) != action`.
    if let comparison = selector.parent?.parent?.as(SequenceExprSyntax.self) {
        let elements = Array(comparison.elements)
        if elements.count == 3, elements.first?.id == selector.id || elements.last?.id == selector.id,
           let operation = elements[1].as(BinaryOperatorExprSyntax.self),
           ["==", "!="].contains(operation.operator.text) {
            return name
        }
    }

    guard let labeled = selector.parent?.as(LabeledExprSyntax.self),
          let call = labeled.parent?.parent?.as(FunctionCallExprSyntax.self) else { return nil }
    let calledName: String?
    if let member = call.calledExpression.as(MemberAccessExprSyntax.self) {
        calledName = member.declName.baseName.text
    } else if let direct = call.calledExpression.as(DeclReferenceExprSyntax.self) {
        calledName = direct.baseName.text
    } else {
        calledName = nil
    }

    // `responds(to: #selector(...))`
    if calledName == "responds", labeled.label?.text == "to", call.arguments.count == 1 {
        return name
    }

    // `nextResponder?.tryToPerform(#selector(...), with: ...)`
    if calledName == "tryToPerform", labeled.label == nil,
       call.arguments.first?.id == labeled.id,
       call.arguments.map({ $0.label?.text }) == [nil, "with"] {
        return name
    }

    // `NSApp.sendAction(#selector(NSResponder.insertText(_:)), to: nil, from: ...)`
    if calledName == "sendAction", labeled.label == nil,
       call.arguments.first?.id == labeled.id,
       call.arguments.map({ $0.label?.text }) == [nil, "to", "from"] {
        let toArgument = Array(call.arguments)[1].expression.trimmedDescription
        let base = argument.expression.as(MemberAccessExprSyntax.self)?.base?.trimmedDescription
        let isResponder = base == "NSResponder" || base == "AppKit.NSResponder"
        if toArgument == "nil" || isResponder {
            return name
        }
    }

    return nil
}

/// General typed target-action lowering for `--prepare-application` when a
/// `#selector(...)` targets a Swift method declared in the same file (such as
/// gesture recognizers, `NSPopUpButton`, `NSColorPanel`, `RunLoop.main.perform`,
/// tuple arrays of actions, nested `Coordinator` / `Action` helpers, or
/// same-file target classes).
func matchPreparedAction(_ selector: MacroExpansionExprSyntax, in tree: SourceFileSyntax) -> ApplicationActionMatch? {
    guard selector.arguments.count == 1, let argument = selector.arguments.first, argument.label == nil else {
        return nil
    }

    let targetName: String
    let methodRef: DeclReferenceExprSyntax
    let memberBlocks: [MemberBlockSyntax]

    if let direct = argument.expression.as(DeclReferenceExprSyntax.self) {
        guard let resolved = enclosingTargetContainer(from: Syntax(selector), in: tree) else { return nil }
        targetName = resolved.name
        memberBlocks = resolved.memberBlocks
        methodRef = direct
    } else if let member = argument.expression.as(MemberAccessExprSyntax.self),
              let base = member.base {
        let baseText = base.trimmedDescription
        if baseText == "self" || baseText == "Self" {
            guard let resolved = enclosingTargetContainer(from: Syntax(selector), in: tree) else { return nil }
            targetName = resolved.name
            memberBlocks = resolved.memberBlocks
        } else {
            let resolvedBlocks = findMemberBlocks(named: baseText, from: Syntax(selector), in: tree)
            guard !resolvedBlocks.isEmpty else { return nil }
            targetName = baseText
            memberBlocks = resolvedBlocks
        }
        methodRef = member.declName
    } else {
        return nil
    }

    let methodName = methodRef.baseName.text
    let selectorLabels = methodRef.argumentNames?.arguments.map { $0.name.text }
    let candidates = memberBlocks.flatMap { block in
        block.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
    }.filter { decl in
        guard decl.name.text == methodName,
              decl.body != nil,
              decl.signature.effectSpecifiers == nil,
              decl.signature.returnClause == nil,
              decl.genericParameterClause == nil,
              !decl.modifiers.contains(where: { ["class", "static"].contains($0.name.text) }) else {
            return false
        }
        let params = Array(decl.signature.parameterClause.parameters)
        if let selectorLabels {
            return params.map { $0.firstName.text } == selectorLabels
        }
        return params.isEmpty || (params.count == 1 && params[0].firstName.text == "_")
    }

    guard candidates.count == 1, let declaration = candidates.first else { return nil }
    let attribute = declaration.attributes.compactMap { $0.as(AttributeSyntax.self) }
        .first { $0.attributeName.trimmedDescription == "objc" }

    let wrapMainActor = isRunLoopMainPerform(selector)
    func wrap(_ call: String) -> String {
        wrapMainActor ? "MainActor.assumeIsolated { \(call) }" : call
    }

    let parameters = Array(declaration.signature.parameterClause.parameters)
    if parameters.isEmpty {
        return ApplicationActionMatch(
            attribute: attribute,
            replacement: "AppKit.Selector(\(targetName).self) { target in \(wrap("target.\(methodName)()")) }"
        )
    }

    guard parameters.count == 1, let parameter = parameters.first, parameter.ellipsis == nil else { return nil }
    let argPrefix = parameter.firstName.text == "_" ? "" : "\(parameter.firstName.text): "
    let rawType = parameter.type.trimmedDescription

    switch rawType {
    case "Any?":
        return ApplicationActionMatch(
            attribute: attribute,
            replacement: "AppKit.Selector(\(targetName).self) { target in \(wrap("target.\(methodName)(\(argPrefix)nil)")) }"
        )
    case "Notification", "Foundation.Notification":
        return ApplicationActionMatch(
            attribute: attribute,
            replacement: "AppKit.Selector(\(targetName).self, sender: Foundation.NSNotification.self) { target, note in \(wrap("target.\(methodName)(\(argPrefix)note as Foundation.Notification)")) }"
        )
    case "NSNotification", "Foundation.NSNotification":
        return ApplicationActionMatch(
            attribute: attribute,
            replacement: "AppKit.Selector(\(targetName).self, sender: Foundation.NSNotification.self) { target, note in \(wrap("target.\(methodName)(\(argPrefix)note)")) }"
        )
    default:
        let senderType = rawType.hasSuffix("?") ? String(rawType.dropLast()) : rawType
        return ApplicationActionMatch(
            attribute: attribute,
            replacement: "AppKit.Selector(\(targetName).self, sender: \(senderType).self) { target, sender in \(wrap("target.\(methodName)(\(argPrefix)sender)")) }"
        )
    }
}

private func isRunLoopMainPerform(_ selector: MacroExpansionExprSyntax) -> Bool {
    guard let labeled = selector.parent?.as(LabeledExprSyntax.self), labeled.label == nil,
          let call = labeled.parent?.parent?.as(FunctionCallExprSyntax.self),
          call.arguments.first?.id == labeled.id,
          let member = call.calledExpression.as(MemberAccessExprSyntax.self),
          member.declName.baseName.text == "perform",
          let base = member.base?.trimmedDescription else { return false }
    return base.contains("RunLoop")
}

private func enclosingTargetContainer(from node: Syntax, in tree: SourceFileSyntax) -> (name: String, memberBlocks: [MemberBlockSyntax])? {
    var current = node.parent
    while let ancestor = current {
        if let cls = ancestor.as(ClassDeclSyntax.self) {
            let name = cls.name.trimmedDescription
            var blocks = [cls.memberBlock]
            blocks.append(contentsOf: topLevelExtensions(for: name, in: tree))
            return (name, blocks)
        }
        if let ext = ancestor.as(ExtensionDeclSyntax.self) {
            let name = ext.extendedType.trimmedDescription
            var blocks = [ext.memberBlock]
            blocks.append(contentsOf: topLevelClassesAndExtensions(for: name, in: tree, excluding: ext.memberBlock.id))
            return (name, blocks)
        }
        current = ancestor.parent
    }
    return nil
}

private func findMemberBlocks(named typeName: String, from node: Syntax, in tree: SourceFileSyntax) -> [MemberBlockSyntax] {
    let segments = typeName.split(separator: ".").map(String.init)
    guard !segments.isEmpty else { return [] }

    // Walk enclosing nominal containers outward, checking nested declarations.
    var current = node.parent
    while let ancestor = current {
        let block: MemberBlockSyntax?
        if let cls = ancestor.as(ClassDeclSyntax.self) { block = cls.memberBlock }
        else if let st = ancestor.as(StructDeclSyntax.self) { block = st.memberBlock }
        else if let en = ancestor.as(EnumDeclSyntax.self) { block = en.memberBlock }
        else if let ext = ancestor.as(ExtensionDeclSyntax.self) { block = ext.memberBlock }
        else if let act = ancestor.as(ActorDeclSyntax.self) { block = act.memberBlock }
        else { block = nil }

        if let block, let found = findNestedType(segments: segments, in: block.members.map(\.decl)) {
            return [found] + topLevelExtensions(for: typeName, in: tree)
        }
        current = ancestor.parent
    }

    // Fall back to top-level declarations and extensions in the same file.
    var blocks: [MemberBlockSyntax] = []
    let topDecls = tree.statements.compactMap { $0.item.as(DeclSyntax.self) }
    if let found = findNestedType(segments: segments, in: topDecls) {
        blocks.append(found)
    }
    blocks.append(contentsOf: topLevelExtensions(for: typeName, in: tree))
    return blocks
}

private func findNestedType(segments: [String], in decls: [DeclSyntax]) -> MemberBlockSyntax? {
    guard let first = segments.first else { return nil }
    let rest = Array(segments.dropFirst())
    for decl in decls {
        let (name, block): (String?, MemberBlockSyntax?)
        if let cls = decl.as(ClassDeclSyntax.self) { (name, block) = (cls.name.text, cls.memberBlock) }
        else if let st = decl.as(StructDeclSyntax.self) { (name, block) = (st.name.text, st.memberBlock) }
        else if let en = decl.as(EnumDeclSyntax.self) { (name, block) = (en.name.text, en.memberBlock) }
        else if let act = decl.as(ActorDeclSyntax.self) { (name, block) = (act.name.text, act.memberBlock) }
        else { (name, block) = (nil, nil) }

        if name == first, let block {
            if rest.isEmpty { return block }
            return findNestedType(segments: rest, in: block.members.map(\.decl))
        }
    }
    return nil
}

private func topLevelExtensions(for typeName: String, in tree: SourceFileSyntax) -> [MemberBlockSyntax] {
    tree.statements.compactMap { $0.item.as(ExtensionDeclSyntax.self) }
        .filter { $0.extendedType.trimmedDescription == typeName }
        .map(\.memberBlock)
}

private func topLevelClassesAndExtensions(for typeName: String, in tree: SourceFileSyntax,
                                          excluding blockID: SyntaxIdentifier) -> [MemberBlockSyntax] {
    var result: [MemberBlockSyntax] = []
    for stmt in tree.statements {
        if let cls = stmt.item.as(ClassDeclSyntax.self), cls.name.trimmedDescription == typeName,
           cls.memberBlock.id != blockID {
            result.append(cls.memberBlock)
        } else if let ext = stmt.item.as(ExtensionDeclSyntax.self),
                  ext.extendedType.trimmedDescription == typeName,
                  ext.memberBlock.id != blockID {
            result.append(ext.memberBlock)
        }
    }
    return result
}

struct ApplicationActionMatch {
    let attribute: AttributeSyntax?
    let replacement: String
}

/// Lower actions dispatched by the Windows AppKit button and menu item
/// implementations. Use the Swift declaration to prove the receiver and sender
/// types, and leave all other selectors for the ordinary compiler diagnostics.
func matchApplicationAction(_ selector: MacroExpansionExprSyntax) -> ApplicationActionMatch? {
    guard selector.arguments.count == 1, let argument = selector.arguments.first, argument.label == nil,
          let method = argument.expression.as(DeclReferenceExprSyntax.self),
          let owner = enclosing(ClassDeclSyntax.self, from: Syntax(selector)) else { return nil }

    let sender: String
    if isButtonAction(selector, in: owner) {
        sender = "NSButton"
    } else if isMenuAction(selector, in: owner) {
        sender = "NSMenuItem"
    } else {
        return nil
    }

    let arity = method.argumentNames?.arguments.count
    let name = method.baseName.text
    let declarations = owner.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        .filter { $0.name.text == name }
    guard declarations.count == 1, let declaration = declarations.first,
          declaration.body != nil, declaration.signature.effectSpecifiers == nil,
          declaration.signature.returnClause == nil, declaration.genericParameterClause == nil,
          !declaration.modifiers.contains(where: { ["class", "static"].contains($0.name.text) }) else { return nil }
    let attributes = declaration.attributes.compactMap { $0.as(AttributeSyntax.self) }
    let attribute = attributes.first { $0.attributeName.trimmedDescription == "objc" }
    guard attribute?.arguments == nil else { return nil }

    let target = owner.name.trimmedDescription
    let parameters = declaration.signature.parameterClause.parameters
    if parameters.isEmpty, arity == nil {
        return ApplicationActionMatch(attribute: attribute,
            replacement: "AppKit.Selector(\(target).self) { target in target.\(method.baseName.trimmedDescription)() }")
    }
    guard parameters.count == 1, let parameter = parameters.first,
          method.argumentNames?.arguments.first?.name.text == "_" || arity == nil,
          parameter.firstName.text == "_", parameter.secondName != nil,
          parameter.ellipsis == nil, parameter.defaultValue == nil,
          parameter.type.trimmedDescription == sender else { return nil }
    return ApplicationActionMatch(attribute: attribute,
        replacement: "AppKit.Selector(\(target).self, sender: AppKit.\(sender).self) { target, sender in target.\(method.baseName.trimmedDescription)(sender) }")
}

private func isButtonAction(_ selector: MacroExpansionExprSyntax, in owner: ClassDeclSyntax) -> Bool {
    if let action = selector.parent?.as(LabeledExprSyntax.self), action.label?.text == "action",
       let call = action.parent?.parent?.as(FunctionCallExprSyntax.self),
       ["NSButton", "AppKit.NSButton"].contains(call.calledExpression.trimmedDescription) {
        let arguments = Array(call.arguments)
        return arguments.count == 3 && ["image", "title"].contains(arguments[0].label?.text ?? "")
            && arguments[1].label?.text == "target" && arguments[1].expression.trimmedDescription == "self"
            && arguments[2].id == action.id
    }
    guard let assignment = selector.parent?.parent?.as(SequenceExprSyntax.self),
          let (lhs, value) = assigned(assignment), value.id == selector.id,
          let item = assignment.parent?.as(CodeBlockItemSyntax.self),
          let statements = item.parent?.as(CodeBlockItemListSyntax.self),
          let index = statements.firstIndex(where: { $0.id == item.id }),
          index != statements.startIndex,
          let previous = statements[statements.index(before: index)].item.as(SequenceExprSyntax.self),
          let (target, receiver) = assigned(previous), receiver.trimmedDescription == "self" else { return false }
    if lhs == "action" || lhs == "self.action" {
        guard let initializer = enclosing(InitializerDeclSyntax.self, from: Syntax(item)),
              initializer.body?.statements.id == statements.id,
              target == (lhs == "action" ? "target" : "self.target"),
              owner.inheritanceClause?.inheritedTypes.first?.type.trimmedDescription == "NSButton" else { return false }
        if lhs == "self.action" { return true }
        let names = ["target", "action"]
        if initializer.signature.parameterClause.parameters.contains(where: {
            names.contains(($0.secondName ?? $0.firstName).text)
        }) { return false }
        return !statements[..<index].contains {
            $0.item.as(VariableDeclSyntax.self)?.bindings.contains {
                names.contains($0.pattern.trimmedDescription)
            } == true
        }
    }
    guard let member = assignment.elements.first?.as(MemberAccessExprSyntax.self),
          member.declName.baseName.text == "action", let base = member.base?.as(DeclReferenceExprSyntax.self),
          target == "\(base.baseName.text).target" else { return false }
    let name = base.baseName.text
    let localBindings = bindings(named: name, in: statements[..<index])
    if localBindings.count == 1, let local = localBindings.first {
        return local.typeAnnotation?.type.trimmedDescription == "NSButton"
            || (local.typeAnnotation == nil && constructs(local, "NSButton"))
    }
    let properties = owner.memberBlock.members.flatMap { $0.decl.as(VariableDeclSyntax.self)?.bindings.map { $0 } ?? [] }
        .filter { $0.pattern.trimmedDescription == name }
    guard localBindings.isEmpty, properties.count == 1, let property = properties.first,
          !hasShadowingParameter(name, from: Syntax(item)) else { return false }
    return property.typeAnnotation?.type.trimmedDescription == "NSButton"
        || (property.typeAnnotation == nil && constructs(property, "NSButton"))
}

private func isMenuAction(_ selector: MacroExpansionExprSyntax, in owner: ClassDeclSyntax) -> Bool {
    guard let action = selector.parent?.as(LabeledExprSyntax.self), action.label?.text == "action",
          let call = action.parent?.parent?.as(FunctionCallExprSyntax.self),
          let statement = enclosing(CodeBlockItemSyntax.self, from: Syntax(call)),
          let statements = statement.parent?.as(CodeBlockItemListSyntax.self),
          let index = statements.firstIndex(where: { $0.id == statement.id }) else { return false }
    if call.arguments.map({ $0.label?.text }) == ["withTitle", "action", "keyEquivalent"],
       let member = call.calledExpression.as(MemberAccessExprSyntax.self),
       member.declName.baseName.text == "addItem",
       let menu = member.base?.as(DeclReferenceExprSyntax.self),
       let sequence = statement.item.as(SequenceExprSyntax.self),
       let assignment = assigned(sequence), assignment.1.trimmedDescription == "self",
       let target = sequence.elements.first?.as(MemberAccessExprSyntax.self),
       target.base?.id == call.id, target.declName.baseName.text == "target" {
        let name = menu.baseName.text
        let properties = bindings(named: name, in: statements[..<index])
        if properties.count == 1, let property = properties.first { return constructs(property, "NSMenu") }
        let function = enclosing(FunctionDeclSyntax.self, from: Syntax(statement))
        return properties.isEmpty && function?.body?.statements.id == statements.id
            && function?.modifiers.contains(where: { ["class", "static"].contains($0.name.text) }) == false
            && function?.signature.parameterClause.parameters.contains {
                ($0.secondName ?? $0.firstName).text == name && $0.type.trimmedDescription == "NSMenu"
            } == true
    }
    guard call.arguments.map({ $0.label?.text }) == ["title", "action", "keyEquivalent"] else { return false }
    let item: String
    if call.calledExpression.trimmedDescription == "super.init" {
        guard owner.inheritanceClause?.inheritedTypes.first?.type.trimmedDescription == "NSMenuItem",
              statement.item.as(FunctionCallExprSyntax.self)?.id == call.id else { return false }
        item = "target"
    } else {
        guard call.calledExpression.trimmedDescription == "NSMenuItem",
              let declaration = statement.item.as(VariableDeclSyntax.self),
              declaration.bindings.count == 1, let binding = declaration.bindings.first,
              binding.initializer?.value.id == call.id,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else { return false }
        item = "\(name).target"
    }

    let targets = statements[statements.index(after: index)...].compactMap {
        $0.item.as(SequenceExprSyntax.self).flatMap(assigned)
    }.filter { $0.0 == item }
    guard targets.count == 1, let target = targets.first?.1 else { return false }
    if target.trimmedDescription == "self" {
        let function = enclosing(FunctionDeclSyntax.self, from: Syntax(statement))
        return function?.modifiers.contains(where: { ["class", "static"].contains($0.name.text) }) != true
    }
    guard let reference = target.as(DeclReferenceExprSyntax.self) else { return false }
    let candidates = bindings(named: reference.baseName.text, in: statements[..<index])
    guard candidates.count == 1, let binding = candidates.first else { return false }
    return constructs(binding, owner.name.text)
}

private func bindings(named name: String, in items: some Sequence<CodeBlockItemSyntax>) -> [PatternBindingSyntax] {
    items.flatMap { $0.item.as(VariableDeclSyntax.self)?.bindings.filter { $0.pattern.trimmedDescription == name } ?? [] }
}

private func assigned(_ sequence: SequenceExprSyntax) -> (String, ExprSyntax)? {
    let elements = Array(sequence.elements)
    guard elements.count == 3, elements[1].is(AssignmentExprSyntax.self) else { return nil }
    return (elements[0].trimmedDescription, elements[2])
}

private func constructs(_ binding: PatternBindingSyntax, _ type: String) -> Bool {
    binding.initializer?.value.as(FunctionCallExprSyntax.self)?.calledExpression.trimmedDescription == type
}

private func hasShadowingParameter(_ name: String, from node: Syntax) -> Bool {
    // A member proved to be an NSButton can only be used when the unqualified
    // name resolves to that member in an initializer or method.
    guard let block = enclosing(CodeBlockSyntax.self, from: node) else { return true }
    let parameters = block.parent?.as(InitializerDeclSyntax.self)?.signature.parameterClause.parameters
        ?? block.parent?.as(FunctionDeclSyntax.self)?.signature.parameterClause.parameters
    guard let parameters else { return true }
    return parameters.contains { ($0.secondName ?? $0.firstName).text == name }
}

func enclosing<T: SyntaxProtocol>(_ type: T.Type, from node: Syntax) -> T? {
    var current = node.parent
    while let ancestor = current {
        if let match = ancestor.as(type) { return match }
        current = ancestor.parent
    }
    return nil
}
