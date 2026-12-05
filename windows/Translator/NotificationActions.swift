import SwiftSyntax

/// Lower only self-observation on Foundation's center. Notification is bridged
/// through NSObject so it uses the same typed action as other AppKit senders.
func matchNotificationAction(_ selector: MacroExpansionExprSyntax) -> ApplicationActionMatch? {
    guard let action = selector.parent?.as(LabeledExprSyntax.self), action.label?.text == "selector",
          let call = action.parent?.parent?.as(FunctionCallExprSyntax.self),
          call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
          call.arguments.map({ $0.label?.text }) == [nil, "selector", "name", "object"],
          call.arguments.first?.expression.trimmedDescription == "self",
          let member = call.calledExpression.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "addObserver",
          let center = member.base, isDefaultNotificationCenter(center, at: Syntax(call)),
          let owner = enclosing(ClassDeclSyntax.self, from: Syntax(selector)),
          selector.arguments.count == 1, let argument = selector.arguments.first, argument.label == nil
    else { return nil }

    let reference: DeclReferenceExprSyntax
    if let direct = argument.expression.as(DeclReferenceExprSyntax.self) {
        reference = direct
    } else if let qualified = argument.expression.as(MemberAccessExprSyntax.self),
              let type = qualified.base?.trimmedDescription, [owner.name.text, "Self"].contains(type) {
        reference = qualified.declName
    } else {
        return nil
    }

    let name = reference.baseName.text
    let declarations = owner.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }.filter { $0.name.text == name }
    guard declarations.count == 1, let declaration = declarations.first,
          declaration.body != nil, declaration.signature.effectSpecifiers == nil,
          declaration.signature.returnClause == nil, declaration.genericParameterClause == nil,
          !declaration.modifiers.contains(where: { ["class", "static"].contains($0.name.text) }) else { return nil }
    let attribute = declaration.attributes.compactMap { $0.as(AttributeSyntax.self) }
        .first { $0.attributeName.trimmedDescription == "objc" }
    guard attribute?.arguments == nil else { return nil }

    let receiver = owner.name.trimmedDescription
    let parameters = declaration.signature.parameterClause.parameters
    let labels = reference.argumentNames?.arguments.map { $0.name.text }
    if parameters.isEmpty, labels == nil {
        return ApplicationActionMatch(attribute: attribute, replacement: "AppKit.Selector(\(receiver).self) { target in target.\(name)() }")
    }
    guard parameters.count == 1, let parameter = parameters.first,
          labels == nil || labels == ["_"], parameter.firstName.text == "_",
          parameter.secondName != nil, parameter.ellipsis == nil, parameter.defaultValue == nil else { return nil }
    let payload: String
    switch parameter.type.trimmedDescription {
    case "Notification", "Foundation.Notification": payload = "note as Foundation.Notification"
    case "NSNotification", "Foundation.NSNotification": payload = "note"
    default: return nil
    }
    return ApplicationActionMatch(attribute: attribute,
        replacement: "AppKit.Selector(\(receiver).self, sender: Foundation.NSNotification.self) { target, note in target.\(name)(\(payload)) }")
}

private func isDefaultNotificationCenter(_ base: ExprSyntax, at call: Syntax) -> Bool {
    let names = ["NotificationCenter.default", "Foundation.NotificationCenter.default"]
    if names.contains(base.trimmedDescription) { return true }
    guard let reference = base.as(DeclReferenceExprSyntax.self) else { return false }

    // Accept a proved local alias, including calls in its nested if block.
    func bindsAlias(_ conditions: ConditionElementListSyntax) -> Bool {
        conditions.contains {
            $0.condition.as(OptionalBindingConditionSyntax.self)?.pattern.trimmedDescription == reference.baseName.text
        }
    }

    var node = call.parent
    while let current = node {
        if current.is(ClosureExprSyntax.self) || current.is(FunctionDeclSyntax.self)
            || current.is(InitializerDeclSyntax.self) || current.is(DeinitializerDeclSyntax.self)
            || current.is(SwitchCaseSyntax.self) || current.is(ForStmtSyntax.self)
            || current.is(CatchClauseSyntax.self) { return false }
        if let branch = current.as(IfExprSyntax.self), bindsAlias(branch.conditions) { return false }
        if let item = current.as(CodeBlockItemSyntax.self),
           let items = item.parent?.as(CodeBlockItemListSyntax.self),
           let index = items.firstIndex(where: { $0.id == item.id }) {
            let earlier = items[..<index]
            if earlier.contains(where: { $0.item.as(GuardStmtSyntax.self).map { bindsAlias($0.conditions) } == true }) {
                return false
            }
            let aliases = earlier.compactMap { $0.item.as(VariableDeclSyntax.self) }
                .flatMap { declaration in declaration.bindings.filter { $0.pattern.trimmedDescription == reference.baseName.text }
                    .map { (declaration.bindingSpecifier.text, $0) } }
            if !aliases.isEmpty {
                return aliases.count == 1 && aliases[0].0 == "let"
                    && names.contains(aliases[0].1.initializer?.value.trimmedDescription ?? "")
            }
        }
        node = current.parent
    }
    return false
}
