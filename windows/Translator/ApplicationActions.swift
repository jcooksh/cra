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

private func enclosing<T: SyntaxProtocol>(_ type: T.Type, from node: Syntax) -> T? {
    var current = node.parent
    while let ancestor = current {
        if let match = ancestor.as(type) { return match }
        current = ancestor.parent
    }
    return nil
}
