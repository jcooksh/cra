import AppKit
import CraCore
import UniformTypeIdentifiers

extension UTType {
    static let craSidebarItem = UTType(exportedAs: "dk.kildahl.cra.sidebar-item")
}

extension NSPasteboard.PasteboardType {
    static let craSidebarItem = Self(UTType.craSidebarItem.identifier)

    #if !os(Windows)
    /// A link's text, next to its URL.
    static let urlName = Self("public.url-name")
    #endif
}

struct SidebarDragItem: Codable {
    let id: UUID
}

@MainActor
enum SidebarDropPasteboard {
    static func draggingItem(_ id: UUID) -> NSDraggingItem? {
        guard let data = try? JSONEncoder().encode(SidebarDragItem(id: id)) else { return nil }
        let item = NSPasteboardItem()
        guard item.setData(data, forType: .craSidebarItem) else { return nil }
        return NSDraggingItem(pasteboardWriter: item)
    }

    static func draggedID(on board: NSPasteboard) -> UUID? {
        board.data(forType: .craSidebarItem).flatMap { try? JSONDecoder().decode(SidebarDragItem.self, from: $0).id }
    }

    static func sourceOperations(_ context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? [.move, .copy, .generic, .private] : []
    }

    static func link(on board: NSPasteboard, search: ((String) -> String)? = nil) -> SidebarLinkDrop.Tab? {
        guard board.availableType(from: [.craSidebarItem]) == nil else { return nil }
        return SidebarLinkDrop.tab(from: (board.pasteboardItems ?? []).map {
            SidebarLinkDrop.Item(url: $0.string(forType: .URL), name: $0.string(forType: .urlName),
                                 text: $0.string(forType: .string), file: $0.string(forType: .fileURL))
        }, search: search)
    }
}
