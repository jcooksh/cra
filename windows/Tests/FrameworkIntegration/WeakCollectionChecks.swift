import Foundation

func checkWeakCollections() -> [(Bool, String)] {
    func afterDraining<T>(_ action: () -> T) -> T {
        #if canImport(ObjectiveC)
        return autoreleasepool(invoking: action)
        #else
        return action()
        #endif
    }
    final class Page: NSObject {}
    let pages = NSHashTable<Page>.weakObjects()
    var first: Page? = Page()
    let second = Page()
    let unique = afterDraining {
        pages.add(first!)
        pages.add(first!)
        pages.add(second)
        return pages.allObjects.count == 2 && pages.contains(first!) && pages.contains(second)
    }
    weak var released = first
    first = nil
    let weak = released == nil && pages.allObjects.count == 1
    pages.remove(second)
    let removed = !pages.contains(second) && pages.allObjects.isEmpty
    let a = NSMutableString(string: "tab"), b = NSMutableString(string: "tab")
    let guards = NSMapTable<NSMutableString, NSObject>.weakToStrongObjects()
    let guardObject = NSObject()
    var replacement: NSObject? = NSObject()
    weak var retained = replacement
    guards.setObject(guardObject, forKey: a)
    guards.setObject(replacement, forKey: b)
    replacement = nil
    let equal = afterDraining { retained != nil && guards.object(forKey: a) === retained }
    guards.removeObject(forKey: b)
    return [(unique && weak && removed, "Weak page membership deduplicates and releases closed pages"),
            (equal && retained == nil && guards.object(forKey: a) == nil, "Weak map keys use object equality and strongly hold live values")]
}
