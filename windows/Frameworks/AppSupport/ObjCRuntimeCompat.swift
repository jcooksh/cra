#if os(Windows)
import AppKit
import Foundation

public typealias Ivar = OpaquePointer
public typealias Method = OpaquePointer
public typealias IMP = OpaquePointer

public func class_getInstanceVariable(_ cls: AnyClass?, _ name: UnsafePointer<CChar>) -> Ivar? {
    nil
}

public func ivar_getOffset(_ v: Ivar) -> Int {
    0
}

public func class_getSuperclass(_ cls: AnyClass?) -> AnyClass? {
    nil
}

public func class_getInstanceMethod(_ cls: AnyClass?, _ name: Selector) -> Method? {
    nil
}

public func class_getClassMethod(_ cls: AnyClass?, _ name: Selector) -> Method? {
    nil
}

public func method_getImplementation(_ m: Method) -> IMP {
    m
}

public func method_getTypeEncoding(_ m: Method) -> UnsafePointer<CChar>? {
    nil
}

@discardableResult
public func method_setImplementation(_ m: Method, _ imp: IMP) -> IMP {
    imp
}

@discardableResult
public func class_addMethod(
    _ cls: AnyClass?,
    _ name: Selector,
    _ imp: IMP,
    _ types: UnsafePointer<CChar>?
) -> Bool {
    false
}

public func object_getClass(_ obj: Any?) -> AnyClass? {
    guard let obj else { return nil }
    return type(of: obj) as? AnyClass
}
#endif
