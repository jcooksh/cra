import SwiftSyntax

struct DisplayLinkSelectorMatch {
    let attribute: AttributeSyntax
    let replacement: String
}

/// Translate the self-targeted NSView selector into a statically typed Swift
/// callback. Reject other target forms and signatures before generating code.
func matchDisplayLinkSelector(_ selector: MacroExpansionExprSyntax, method: String) -> DisplayLinkSelectorMatch? {
    guard let call = selector.parent?.parent?.parent?.as(FunctionCallExprSyntax.self),
          call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == "displayLink",
          call.arguments.count == 2, let target = call.arguments.first, target.label?.text == "target",
          target.expression.as(DeclReferenceExprSyntax.self)?.baseName.text == "self",
          let action = call.arguments.last, action.label?.text == "selector",
          action.expression.id == selector.id,
          call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return nil }

    var scope = call.parent
    while let node = scope {
        if let owner = node.as(ClassDeclSyntax.self) {
            return matchDisplayLinkMethod(named: method, in: owner)
        }
        scope = node.parent
    }
    return nil
}

private func matchDisplayLinkMethod(named name: String, in owner: ClassDeclSyntax) -> DisplayLinkSelectorMatch? {
    let methods = owner.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        .filter { $0.name.text == name }
    guard owner.modifiers.contains(where: { $0.name.text == "final" }),
          owner.inheritanceClause?.inheritedTypes.first?.type.as(IdentifierTypeSyntax.self)?.name.text == "NSView",
          methods.count == 1, let method = methods.first, method.body != nil,
          method.signature.effectSpecifiers == nil, method.signature.returnClause == nil,
          method.genericParameterClause == nil,
          !method.modifiers.contains(where: { ["class", "static"].contains($0.name.text) }),
          method.signature.parameterClause.parameters.count == 1,
          let parameter = method.signature.parameterClause.parameters.first,
          parameter.firstName.text == "_", parameter.secondName != nil,
          parameter.ellipsis == nil, parameter.defaultValue == nil,
          parameter.type.as(IdentifierTypeSyntax.self)?.name.text == "CADisplayLink",
          let attribute = method.attributes.compactMap({ $0.as(AttributeSyntax.self) }).first(where: {
              $0.attributeName.trimmedDescription == "objc" && $0.arguments == nil
          }) else { return nil }

    let type = owner.name.trimmedDescription
    let callback = "AppKit.DisplayLinkSelector(\(type).self) { target, link in target.\(method.name.trimmedDescription)(link) }"
    return DisplayLinkSelectorMatch(attribute: attribute, replacement: callback)
}
