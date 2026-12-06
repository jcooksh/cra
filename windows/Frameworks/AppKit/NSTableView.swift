import Foundation

open class NSTableColumn: NSObject {
    public var identifier: NSUserInterfaceItemIdentifier
    public var title = ""
    public var width: CGFloat = 100
    public var minWidth: CGFloat = 10
    public var maxWidth: CGFloat = 1000
    public var isHidden = false

    public init(identifier: NSUserInterfaceItemIdentifier) {
        self.identifier = identifier
        super.init()
    }
}

open class NSTableRowView: NSView {
    public var isSelected = false { didSet { needsDisplay = true } }
    public var isEmphasized = false { didSet { needsDisplay = true } }
    public var isGroupRowStyle = false { didSet { needsDisplay = true } }
    public var backgroundColor: NSColor = .clear { didSet { needsDisplay = true } }
    public var selectionHighlightStyle: NSTableView.SelectionHighlightStyle = .regular

    open override var isFlipped: Bool { true }
}

open class NSTableHeaderView: NSView {
    public weak var tableView: NSTableView?
}

@MainActor
public protocol NSTableViewDataSource: AnyObject {
    func numberOfRows(in tableView: NSTableView) -> Int
}

public extension NSTableViewDataSource {
    func numberOfRows(in tableView: NSTableView) -> Int { 0 }
}

@MainActor
public protocol NSTableViewDelegate: AnyObject {
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView?
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView?
    func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int)
    func tableView(_ tableView: NSTableView, didRemove rowView: NSTableRowView, forRow row: Int)
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool
    func tableViewSelectionDidChange(_ notification: Notification)
}

public extension NSTableViewDelegate {
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? { nil }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { nil }
    func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {}
    func tableView(_ tableView: NSTableView, didRemove rowView: NSTableRowView, forRow row: Int) {}
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { tableView.rowHeight }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { true }
    func tableViewSelectionDidChange(_ notification: Notification) {}
}

open class NSTableView: NSControl {
    public enum SelectionHighlightStyle: Int, Sendable {
        case none = -1
        case regular = 0
        case sourceList = 1
    }

    public enum Style: Int, Sendable {
        case automatic = 0
        case fullWidth = 1
        case inset = 2
        case sourceList = 3
        case plain = 4
    }

    public enum ColumnAutoresizingStyle: UInt, Sendable {
        case noColumnAutoresizing = 0
        case uniformColumnAutoresizingStyle = 1
        case sequentialColumnAutoresizingStyle = 2
        case reverseSequentialColumnAutoresizingStyle = 3
        case lastColumnOnlyAutoresizingStyle = 4
        case firstColumnOnlyAutoresizingStyle = 5
    }

    public weak var dataSource: (any NSTableViewDataSource)?
    public weak var delegate: (any NSTableViewDelegate)?
    public private(set) var tableColumns: [NSTableColumn] = []
    public var headerView: NSTableHeaderView?
    public var backgroundColor: NSColor = .windowBackgroundColor { didSet { needsDisplay = true } }
    public var intercellSpacing = NSSize(width: 3, height: 2) { didSet { needsLayout = true } }
    public var rowHeight: CGFloat = 17 { didSet { needsLayout = true } }
    public var selectionHighlightStyle: SelectionHighlightStyle = .regular
    public var style: Style = .automatic
    public var usesAutomaticRowHeights = false
    public var columnAutoresizingStyle: ColumnAutoresizingStyle = .uniformColumnAutoresizingStyle
    public private(set) var selectedRow: Int = -1
    public private(set) var numberOfRows: Int = 0

    private var rowViews: [NSTableRowView] = []
    private var cellViews: [[NSView?]] = []
    private var rowFrames: [NSRect] = []
    private var reusePool: [NSUserInterfaceItemIdentifier: [NSView]] = [:]

    open override var isFlipped: Bool { true }

    open func addTableColumn(_ tableColumn: NSTableColumn) {
        tableColumns.append(tableColumn)
        needsLayout = true
    }

    open func removeTableColumn(_ tableColumn: NSTableColumn) {
        tableColumns.removeAll { $0 === tableColumn }
        needsLayout = true
    }

    open func makeView(withIdentifier identifier: NSUserInterfaceItemIdentifier, owner: Any?) -> NSView? {
        guard var bucket = reusePool[identifier], !bucket.isEmpty else { return nil }
        let view = bucket.removeLast()
        reusePool[identifier] = bucket
        return view
    }

    open func reloadData() {
        for (index, rowView) in rowViews.enumerated() {
            for cell in cellViews[index].compactMap({ $0 }) {
                cell.removeFromSuperview()
                if let id = cell.identifier {
                    reusePool[id, default: []].append(cell)
                }
            }
            rowView.removeFromSuperview()
            delegate?.tableView(self, didRemove: rowView, forRow: index)
        }
        rowViews.removeAll()
        cellViews.removeAll()
        rowFrames.removeAll()

        numberOfRows = max(0, dataSource?.numberOfRows(in: self) ?? 0)
        if selectedRow >= numberOfRows { selectedRow = -1 }
        let width = tableWidth
        var y: CGFloat = 0
        for row in 0..<numberOfRows {
            let height = max(1, delegate?.tableView(self, heightOfRow: row) ?? rowHeight)
            let rowRect = NSRect(x: 0, y: y, width: width, height: height)
            rowFrames.append(rowRect)
            let rowView = delegate?.tableView(self, rowViewForRow: row) ?? NSTableRowView(frame: rowRect)
            rowView.frame = rowRect
            rowView.selectionHighlightStyle = selectionHighlightStyle
            var cells: [NSView?] = []
            var x: CGFloat = 0
            for column in tableColumns {
                let colWidth = tableColumns.count == 1 ? width : column.width
                let cell = delegate?.tableView(self, viewFor: column, row: row)
                if let cell {
                    cell.frame = NSRect(x: x, y: 0, width: colWidth, height: height)
                    rowView.addSubview(cell)
                }
                cells.append(cell)
                x += colWidth + intercellSpacing.width
            }
            addSubview(rowView)
            rowViews.append(rowView)
            cellViews.append(cells)
            delegate?.tableView(self, didAdd: rowView, forRow: row)
            y += height + intercellSpacing.height
        }
        setFrameSize(NSSize(width: width, height: max(y, enclosingScrollView?.contentSize.height ?? 0)))
        needsDisplay = true
    }

    open func noteHeightOfRows(withIndexesChanged indexSet: IndexSet) {
        relayoutRows()
    }

    open override func layout() {
        super.layout()
        relayoutRows()
    }

    private var tableWidth: CGFloat {
        if let first = tableColumns.first, tableColumns.count == 1, first.width > 0 {
            return max(bounds.width, first.width)
        }
        return max(bounds.width, enclosingScrollView?.contentSize.width ?? 0)
    }

    private func relayoutRows() {
        guard !rowViews.isEmpty else { return }
        let width = tableWidth
        var y: CGFloat = 0
        for row in 0..<rowViews.count {
            let height = max(1, delegate?.tableView(self, heightOfRow: row) ?? rowHeight)
            let rect = NSRect(x: 0, y: y, width: width, height: height)
            if row < rowFrames.count { rowFrames[row] = rect }
            let rowView = rowViews[row]
            rowView.frame = rect
            var x: CGFloat = 0
            for (colIndex, column) in tableColumns.enumerated() {
                let colWidth = tableColumns.count == 1 ? width : column.width
                if colIndex < cellViews[row].count, let cell = cellViews[row][colIndex] {
                    cell.frame = NSRect(x: x, y: 0, width: colWidth, height: height)
                }
                x += colWidth + intercellSpacing.width
            }
            y += height + intercellSpacing.height
        }
        let targetHeight = max(y, enclosingScrollView?.contentSize.height ?? 0)
        if abs(frame.height - targetHeight) > 0.5 || abs(frame.width - width) > 0.5 {
            setFrameSize(NSSize(width: width, height: targetHeight))
        }
    }

    open func rect(ofRow row: Int) -> NSRect {
        guard rowFrames.indices.contains(row) else { return .zero }
        return rowFrames[row]
    }

    open func row(at point: NSPoint) -> Int {
        for (index, rect) in rowFrames.enumerated() {
            if rect.contains(point) { return index }
        }
        return -1
    }

    open func rowView(atRow row: Int, makeIfNecessary: Bool) -> NSTableRowView? {
        guard rowViews.indices.contains(row) else { return nil }
        return rowViews[row]
    }

    open func view(atColumn column: Int, row: Int, makeIfNecessary: Bool) -> NSView? {
        guard cellViews.indices.contains(row), cellViews[row].indices.contains(column) else { return nil }
        return cellViews[row][column]
    }

    open func scrollRowToVisible(_ row: Int) {
        guard rowFrames.indices.contains(row) else { return }
        _ = scrollToVisible(rowFrames[row])
    }
}
