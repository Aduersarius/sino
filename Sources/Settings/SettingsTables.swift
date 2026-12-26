import AppKit
import SwiftUI

struct BarOrderTable: NSViewRepresentable {
    @ObservedObject var prefs: Prefs

    func makeCoordinator() -> Coord { Coord(prefs: prefs) }

    func makeNSView(context: Context) -> NSTableView {
        let tv = NSTableView()
        tv.headerView = nil
        tv.backgroundColor = .clear
        tv.selectionHighlightStyle = .none
        tv.allowsEmptySelection = true
        tv.allowsMultipleSelection = false
        tv.usesAlternatingRowBackgroundColors = false
        tv.rowHeight = 36
        tv.intercellSpacing = .zero
        tv.style = .plain
        tv.delegate = context.coordinator
        tv.dataSource = context.coordinator
        tv.registerForDraggedTypes([.string])
        tv.draggingDestinationFeedbackStyle = .gap
        tv.setDraggingSourceOperationMask(.move, forLocal: true)
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("m"))
        col.resizingMask = .autoresizingMask
        tv.addTableColumn(col)
        tv.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        context.coordinator.table = tv
        return tv
    }

    func updateNSView(_ tv: NSTableView, context: Context) {
        context.coordinator.prefs = prefs
        guard !context.coordinator.dragging else { return }
        tv.reloadData()
        tv.sizeLastColumnToFit()
    }

    final class Coord: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var prefs: Prefs
        weak var table: NSTableView?
        var dragging = false
        init(prefs: Prefs) { self.prefs = prefs }

        func numberOfRows(in tableView: NSTableView) -> Int { prefs.barOrder.count }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            QuietRow()
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let id = prefs.barOrder[row]
            let title = Prefs.modules.first(where: { $0.id == id })?.title ?? id
            let cell = NSTableCellView()
            let grip = NSImageView()
            grip.image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: "Reorder")
            grip.contentTintColor = .tertiaryLabelColor
            grip.translatesAutoresizingMaskIntoConstraints = false
            let lab = NSTextField(labelWithString: title)
            lab.font = .systemFont(ofSize: 13)
            lab.translatesAutoresizingMaskIntoConstraints = false
            let sw = NSSwitch()
            sw.state = prefs.bar.contains(id) ? .on : .off
            sw.identifier = NSUserInterfaceItemIdentifier(id)
            sw.target = self
            sw.action = #selector(tog(_:))
            sw.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(grip)
            cell.addSubview(lab)
            cell.addSubview(sw)
            NSLayoutConstraint.activate([
                grip.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 12),
                grip.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                grip.widthAnchor.constraint(equalToConstant: 16),
                grip.heightAnchor.constraint(equalToConstant: 16),
                lab.leadingAnchor.constraint(equalTo: grip.trailingAnchor, constant: 10),
                lab.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                sw.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -14),
                sw.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                lab.trailingAnchor.constraint(lessThanOrEqualTo: sw.leadingAnchor, constant: -8)
            ])
            return cell
        }

        @objc func tog(_ sender: NSSwitch) {
            let id = sender.identifier?.rawValue ?? ""
            prefs.barBind(id).wrappedValue = sender.state == .on
            table?.reloadData()
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
            let item = NSPasteboardItem()
            item.setString("\(row)", forType: .string)
            return item
        }

        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
            guard dropOperation == .above else { return [] }
            tableView.setDropRow(row, dropOperation: .above)
            return .move
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
            guard let s = info.draggingPasteboard.string(forType: .string), let from = Int(s) else { return false }
            guard from != row, from + 1 != row else { return true }
            prefs.barOrder.move(fromOffsets: IndexSet(integer: from), toOffset: row)
            prefs.save()
            tableView.reloadData()
            return true
        }

        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
            dragging = true
        }

        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            dragging = false
            tableView.reloadData()
        }
    }
}

struct DropOrderTable: NSViewRepresentable {
    @ObservedObject var prefs: Prefs

    func makeCoordinator() -> Coord { Coord(prefs: prefs) }

    func makeNSView(context: Context) -> NSTableView {
        let tv = NSTableView()
        tv.headerView = nil
        tv.backgroundColor = .clear
        tv.selectionHighlightStyle = .none
        tv.allowsEmptySelection = true
        tv.allowsMultipleSelection = false
        tv.usesAlternatingRowBackgroundColors = false
        tv.rowHeight = 36
        tv.intercellSpacing = .zero
        tv.style = .plain
        tv.delegate = context.coordinator
        tv.dataSource = context.coordinator
        tv.registerForDraggedTypes([.string])
        tv.draggingDestinationFeedbackStyle = .gap
        tv.setDraggingSourceOperationMask(.move, forLocal: true)
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("d"))
        col.resizingMask = .autoresizingMask
        tv.addTableColumn(col)
        tv.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        context.coordinator.table = tv
        return tv
    }

    func updateNSView(_ tv: NSTableView, context: Context) {
        context.coordinator.prefs = prefs
        guard !context.coordinator.dragging else { return }
        tv.reloadData()
        tv.sizeLastColumnToFit()
    }

    final class Coord: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var prefs: Prefs
        weak var table: NSTableView?
        var dragging = false
        init(prefs: Prefs) { self.prefs = prefs }

        func numberOfRows(in tableView: NSTableView) -> Int { prefs.dropOrder.count }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            QuietRow()
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let id = prefs.dropOrder[row]
            let item = Prefs.dropElements.first(where: { $0.id == id })
            let title = item?.title ?? id
            let cell = NSTableCellView()

            let grip = NSImageView()
            grip.image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: "Reorder")
            grip.contentTintColor = .tertiaryLabelColor
            grip.translatesAutoresizingMaskIntoConstraints = false

            let icon = NSImageView()
            icon.image = NSImage(systemSymbolName: item?.icon ?? "square", accessibilityDescription: nil)
            icon.contentTintColor = .secondaryLabelColor
            icon.translatesAutoresizingMaskIntoConstraints = false

            let lab = NSTextField(labelWithString: title)
            lab.font = .systemFont(ofSize: 13)
            lab.translatesAutoresizingMaskIntoConstraints = false

            let sw = NSSwitch()
            sw.state = prefs.drop.contains(id) ? .on : .off
            sw.identifier = NSUserInterfaceItemIdentifier(id)
            sw.target = self
            sw.action = #selector(tog(_:))
            sw.translatesAutoresizingMaskIntoConstraints = false

            cell.addSubview(grip)
            cell.addSubview(icon)
            cell.addSubview(lab)
            cell.addSubview(sw)

            NSLayoutConstraint.activate([
                grip.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 12),
                grip.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                grip.widthAnchor.constraint(equalToConstant: 16),
                grip.heightAnchor.constraint(equalToConstant: 16),

                icon.leadingAnchor.constraint(equalTo: grip.trailingAnchor, constant: 10),
                icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 18),
                icon.heightAnchor.constraint(equalToConstant: 18),

                lab.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
                lab.centerYAnchor.constraint(equalTo: cell.centerYAnchor),

                sw.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -14),
                sw.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                lab.trailingAnchor.constraint(lessThanOrEqualTo: sw.leadingAnchor, constant: -8)
            ])
            return cell
        }

        @objc func tog(_ sender: NSSwitch) {
            let id = sender.identifier?.rawValue ?? ""
            prefs.dropBind(id).wrappedValue = sender.state == .on
            table?.reloadData()
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
            let item = NSPasteboardItem()
            item.setString("\(row)", forType: .string)
            return item
        }

        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
            guard dropOperation == .above else { return [] }
            tableView.setDropRow(row, dropOperation: .above)
            return .move
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
            guard let s = info.draggingPasteboard.string(forType: .string), let from = Int(s) else { return false }
            guard from != row, from + 1 != row else { return true }
            prefs.dropOrder.move(fromOffsets: IndexSet(integer: from), toOffset: row)
            prefs.save()
            tableView.reloadData()
            return true
        }

        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
            dragging = true
        }

        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            dragging = false
            tableView.reloadData()
        }
    }
}

struct SideOrderTable: NSViewRepresentable {
    @ObservedObject var prefs: Prefs
    var panel: String

    func makeCoordinator() -> Coord { Coord(prefs: prefs, panel: panel) }

    func makeNSView(context: Context) -> NSTableView {
        let tv = NSTableView()
        tv.headerView = nil
        tv.backgroundColor = .clear
        tv.selectionHighlightStyle = .none
        tv.allowsEmptySelection = true
        tv.allowsMultipleSelection = false
        tv.usesAlternatingRowBackgroundColors = false
        tv.rowHeight = 36
        tv.intercellSpacing = .zero
        tv.style = .plain
        tv.delegate = context.coordinator
        tv.dataSource = context.coordinator
        tv.registerForDraggedTypes([.string])
        tv.draggingDestinationFeedbackStyle = .gap
        tv.setDraggingSourceOperationMask(.move, forLocal: true)
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("s"))
        col.resizingMask = .autoresizingMask
        tv.addTableColumn(col)
        tv.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        context.coordinator.table = tv
        return tv
    }

    func updateNSView(_ tv: NSTableView, context: Context) {
        context.coordinator.prefs = prefs
        context.coordinator.panel = panel
        guard !context.coordinator.dragging else { return }
        tv.reloadData()
        tv.sizeLastColumnToFit()
    }

    final class Coord: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var prefs: Prefs
        var panel: String
        weak var table: NSTableView?
        var dragging = false
        init(prefs: Prefs, panel: String) {
            self.prefs = prefs
            self.panel = panel
        }

        func numberOfRows(in tableView: NSTableView) -> Int {
            prefs.sideOrder[panel]?.count ?? 0
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            QuietRow()
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let items = prefs.sideOrder[panel], row < items.count else { return nil }
            let id = items[row]
            let item = Prefs.sideSections[panel]?.first(where: { $0.id == id })
            let title = item?.title ?? id
            let iconName = item?.icon ?? "square"
            let cell = NSTableCellView()

            let grip = NSImageView()
            grip.image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: "Reorder")
            grip.contentTintColor = .tertiaryLabelColor
            grip.translatesAutoresizingMaskIntoConstraints = false

            let icon = NSImageView()
            icon.image = NSImage(systemSymbolName: iconName, accessibilityDescription: nil)
            icon.contentTintColor = .secondaryLabelColor
            icon.translatesAutoresizingMaskIntoConstraints = false

            let lab = NSTextField(labelWithString: title)
            lab.font = .systemFont(ofSize: 13)
            lab.translatesAutoresizingMaskIntoConstraints = false

            let sw = NSSwitch()
            sw.state = prefs.isSideVisible(panel, id) ? .on : .off
            sw.identifier = NSUserInterfaceItemIdentifier(id)
            sw.target = self
            sw.action = #selector(tog(_:))
            sw.translatesAutoresizingMaskIntoConstraints = false

            cell.addSubview(grip)
            cell.addSubview(icon)
            cell.addSubview(lab)
            cell.addSubview(sw)

            NSLayoutConstraint.activate([
                grip.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 12),
                grip.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                grip.widthAnchor.constraint(equalToConstant: 16),
                grip.heightAnchor.constraint(equalToConstant: 16),

                icon.leadingAnchor.constraint(equalTo: grip.trailingAnchor, constant: 10),
                icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 18),
                icon.heightAnchor.constraint(equalToConstant: 18),

                lab.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
                lab.centerYAnchor.constraint(equalTo: cell.centerYAnchor),

                sw.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -14),
                sw.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                lab.trailingAnchor.constraint(lessThanOrEqualTo: sw.leadingAnchor, constant: -8)
            ])
            return cell
        }

        @objc func tog(_ sender: NSSwitch) {
            let id = sender.identifier?.rawValue ?? ""
            prefs.sideBind(panel, id).wrappedValue = sender.state == .on
            table?.reloadData()
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
            let item = NSPasteboardItem()
            item.setString("\(row)", forType: .string)
            return item
        }

        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
            guard dropOperation == .above else { return [] }
            tableView.setDropRow(row, dropOperation: .above)
            return .move
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
            guard let s = info.draggingPasteboard.string(forType: .string), let from = Int(s) else { return false }
            guard from != row, from + 1 != row else { return true }
            guard var order = prefs.sideOrder[panel] else { return false }
            order.move(fromOffsets: IndexSet(integer: from), toOffset: row)
            prefs.sideOrder[panel] = order
            prefs.save()
            tableView.reloadData()
            return true
        }

        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
            dragging = true
        }

        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            dragging = false
            tableView.reloadData()
        }
    }
}

struct SideSectionsConfigView: View {
    @ObservedObject var prefs: Prefs

    var body: some View {
        VStack(spacing: 8) {
            ForEach(Prefs.sidePanels, id: \.id) { panel in
                accordionItem(for: panel)
            }
        }
    }

    func accordionItem(for panel: (id: String, title: String, icon: String)) -> some View {
        let isExpanded = prefs.expandedAccordionPanel == panel.id
        let count = (prefs.sideOrder[panel.id] ?? []).count
        let activeCount = (prefs.sideOrder[panel.id] ?? []).filter { prefs.isSideVisible(panel.id, $0) }.count

        return SettingsGroup {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if isExpanded {
                        prefs.expandedAccordionPanel = nil
                    } else {
                        prefs.expandedAccordionPanel = panel.id
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 14)

                    Image(systemName: panel.icon)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 16)

                    Text(panel.title)
                        .font(Chrome.text)
                        .foregroundStyle(Color.primary)

                    Spacer()

                    Text("\(activeCount)/\(count) active")
                        .font(Chrome.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .settingsHover(radius: isExpanded ? 0 : 10)

            if isExpanded {
                Divider().padding(.leading, 14)
                SideOrderTable(prefs: prefs, panel: panel.id)
                    .frame(height: CGFloat(max(prefs.sideOrder[panel.id]?.count ?? 1, 1)) * 36)
                    .id(panel.id)
            }
        }
    }
}

struct ToolbarOrderTable: NSViewRepresentable {
    @ObservedObject var prefs: Prefs

    func makeCoordinator() -> Coord { Coord(prefs: prefs) }

    func makeNSView(context: Context) -> NSTableView {
        let tv = NSTableView()
        tv.headerView = nil
        tv.backgroundColor = .clear
        tv.selectionHighlightStyle = .none
        tv.allowsEmptySelection = true
        tv.allowsMultipleSelection = false
        tv.usesAlternatingRowBackgroundColors = false
        tv.rowHeight = 36
        tv.intercellSpacing = .zero
        tv.style = .plain
        tv.delegate = context.coordinator
        tv.dataSource = context.coordinator
        tv.registerForDraggedTypes([.string])
        tv.draggingDestinationFeedbackStyle = .gap
        tv.setDraggingSourceOperationMask(.move, forLocal: true)
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("t"))
        col.resizingMask = .autoresizingMask
        tv.addTableColumn(col)
        tv.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        context.coordinator.table = tv
        return tv
    }

    func updateNSView(_ tv: NSTableView, context: Context) {
        context.coordinator.prefs = prefs
        guard !context.coordinator.dragging else { return }
        tv.reloadData()
        tv.sizeLastColumnToFit()
    }

    final class Coord: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var prefs: Prefs
        weak var table: NSTableView?
        var dragging = false
        init(prefs: Prefs) { self.prefs = prefs }

        func numberOfRows(in tableView: NSTableView) -> Int { prefs.toolbarOrder.count }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            QuietRow()
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let id = prefs.toolbarOrder[row]
            let item = Prefs.toolbarButtons.first(where: { $0.id == id })
            let title: String
            if id == "app1" {
                title = prefs.customApp.isEmpty ? "Shortcut App 1" : "App 1 (\(prefs.customAppName(slot: 1)))"
            } else if id == "app2" {
                title = prefs.customApp2.isEmpty ? "Shortcut App 2" : "App 2 (\(prefs.customAppName(slot: 2)))"
            } else if id == "app3" {
                title = prefs.customApp3.isEmpty ? "Shortcut App 3" : "App 3 (\(prefs.customAppName(slot: 3)))"
            } else {
                title = item?.title ?? id
            }

            let cell = NSTableCellView()
            let grip = NSImageView()
            grip.image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: "Reorder")
            grip.contentTintColor = .tertiaryLabelColor
            grip.translatesAutoresizingMaskIntoConstraints = false

            let icon = NSImageView()
            if let customIcon = customAppIcon(for: id) {
                icon.image = customIcon
            } else {
                icon.image = NSImage(systemSymbolName: item?.icon ?? "square", accessibilityDescription: nil)
                icon.contentTintColor = .secondaryLabelColor
            }
            icon.translatesAutoresizingMaskIntoConstraints = false

            let lab = NSTextField(labelWithString: title)
            lab.font = .systemFont(ofSize: 13)
            lab.translatesAutoresizingMaskIntoConstraints = false

            let sw = NSSwitch()
            sw.state = prefs.toolbar.contains(id) ? .on : .off
            sw.identifier = NSUserInterfaceItemIdentifier(id)
            sw.target = self
            sw.action = #selector(tog(_:))
            sw.translatesAutoresizingMaskIntoConstraints = false

            cell.addSubview(grip)
            cell.addSubview(icon)
            cell.addSubview(lab)
            cell.addSubview(sw)

            NSLayoutConstraint.activate([
                grip.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 12),
                grip.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                grip.widthAnchor.constraint(equalToConstant: 16),
                grip.heightAnchor.constraint(equalToConstant: 16),

                icon.leadingAnchor.constraint(equalTo: grip.trailingAnchor, constant: 10),
                icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 18),
                icon.heightAnchor.constraint(equalToConstant: 18),

                lab.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
                lab.centerYAnchor.constraint(equalTo: cell.centerYAnchor),

                sw.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -14),
                sw.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                lab.trailingAnchor.constraint(lessThanOrEqualTo: sw.leadingAnchor, constant: -8)
            ])
            return cell
        }

        private func customAppIcon(for id: String) -> NSImage? {
            switch id {
            case "app1": return prefs.customAppIcon(slot: 1)
            case "app2": return prefs.customAppIcon(slot: 2)
            case "app3": return prefs.customAppIcon(slot: 3)
            default: return nil
            }
        }

        @objc func tog(_ sender: NSSwitch) {
            let id = sender.identifier?.rawValue ?? ""
            prefs.toolbarBind(id).wrappedValue = sender.state == .on
            table?.reloadData()
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
            let item = NSPasteboardItem()
            item.setString("\(row)", forType: .string)
            return item
        }

        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
            guard dropOperation == .above else { return [] }
            tableView.setDropRow(row, dropOperation: .above)
            return .move
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
            guard let s = info.draggingPasteboard.string(forType: .string), let from = Int(s) else { return false }
            guard from != row, from + 1 != row else { return true }
            prefs.toolbarOrder.move(fromOffsets: IndexSet(integer: from), toOffset: row)
            prefs.save()
            tableView.reloadData()
            return true
        }

        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
            dragging = true
        }

        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            dragging = false
            tableView.reloadData()
        }
    }
}

final class QuietRow: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {}
    override func drawBackground(in dirtyRect: NSRect) {}
}
