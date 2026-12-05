import AppKit
import AVFoundation
import AudioToolbox

/// Logic-style plugin picker: search field + list grouped by maker.
/// Typing = instant filter · ↑↓ = navigate · Return / click = load · Esc = clear, then close.
final class PluginPicker: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private enum Row {
        case header(String)
        case item(AVAudioUnitComponent, detail: String?)
    }

    private let all: [AVAudioUnitComponent]
    private let onPick: (AVAudioUnitComponent) -> Void
    private var rows: [Row] = []
    private let search = NSSearchField()
    private let table = NSTableView()
    private let countLabel = NSTextField(labelWithString: "")
    private weak var popover: NSPopover?

    /// Shows the picker below `view`. Returns the popover (keep a reference to it).
    @discardableResult
    static func show(_ components: [AVAudioUnitComponent], below view: NSView,
                     onPick: @escaping (AVAudioUnitComponent) -> Void) -> NSPopover {
        let picker = PluginPicker(components: components, onPick: onPick)
        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = false
        pop.contentViewController = picker
        picker.popover = pop
        pop.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
        return pop
    }

    private init(components: [AVAudioUnitComponent], onPick: @escaping (AVAudioUnitComponent) -> Void) {
        self.all = components
        self.onPick = onPick
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 520))

        search.placeholderString = L("Name, maker or type (phaser, reverb, compressor, rhodes…)")
        search.delegate = self
        search.translatesAutoresizingMaskIntoConstraints = false

        let col = NSTableColumn(identifier: .init("c"))
        col.width = 440
        table.addTableColumn(col)
        table.headerView = nil
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked(_:))
        table.rowHeight = 22
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        if #available(macOS 11.0, *) { table.style = .plain }

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false

        countLabel.textColor = .tertiaryLabelColor
        countLabel.font = .systemFont(ofSize: 10)
        countLabel.translatesAutoresizingMaskIntoConstraints = false

        v.addSubview(search)
        v.addSubview(scroll)
        v.addSubview(countLabel)
        NSLayoutConstraint.activate([
            search.topAnchor.constraint(equalTo: v.topAnchor, constant: 10),
            search.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 10),
            search.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -10),
            scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: v.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: countLabel.topAnchor, constant: -4),
            countLabel.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 10),
            countLabel.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -6)
        ])
        view = v
        filter("")
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(search)
        table.sizeLastColumnToFit()
    }

    // MARK: Filter

    private static func fold(_ s: String) -> String { PluginCategories.fold(s) }
    private static func compact(_ s: String) -> String { String(fold(s).filter { $0.isLetter || $0.isNumber }) }
    private func cats(of c: AVAudioUnitComponent) -> Set<String> { PluginCategories.categories(for: c) }

    private func filter(_ query: String) {
        let terms = PluginPicker.fold(query).split(separator: " ").map(String.init)
        rows = []

        // No query: full list grouped by maker
        if terms.isEmpty {
            var lastMaker: String?
            for c in all {
                if c.manufacturerName != lastMaker {
                    rows.append(.header(c.manufacturerName.uppercased()))
                    lastMaker = c.manufacturerName
                }
                rows.append(.item(c, detail: nil))
            }
            table.reloadData()
            countLabel.stringValue = LF("%ld plugins", all.count)
            selectFirstItem()
            return
        }

        // Query: by name/maker first, then by emulated gear ("virus" → OsTIrus), then by category
        let catsPerTerm = terms.map { PluginCategories.categoryIDs(matching: $0) }
        let allMatchedCats = catsPerTerm.reduce(Set<String>()) { $0.union($1) }
        var byName: [AVAudioUnitComponent] = []
        var byEmulation: [(AVAudioUnitComponent, String)] = []
        var byCategory: [AVAudioUnitComponent] = []
        for c in all {
            let hay = PluginPicker.fold(c.name + " " + c.manufacturerName) + " " + PluginCategories.makerInitials(c.manufacturerName)
            let compactHay = PluginPicker.compact(c.name + c.manufacturerName)
            var emuTerms: [String] = []
            var usedCategory = false
            var ok = true
            for (i, t) in terms.enumerated() {
                // "jup8" finds "JUP-8 V", "tb303" finds "TB-303", "prophet5" finds "Prophet-5 V"
                let ct = PluginPicker.compact(t)
                if hay.contains(t) || (ct.count >= 3 && compactHay.contains(ct)) { continue }
                if PluginCategories.emulationMatch(c, terms: [t]) != nil { emuTerms.append(t); continue }
                if cats(of: c).isDisjoint(with: catsPerTerm[i]) { ok = false; break }
                usedCategory = true
            }
            guard ok else { continue }
            if usedCategory { byCategory.append(c) }
            else if !emuTerms.isEmpty {
                byEmulation.append((c, PluginCategories.emulationMatch(c, terms: emuTerms) ?? ""))
            } else { byName.append(c) }
        }

        if !byName.isEmpty {
            rows.append(.header(L("NAME")))
            for c in byName {
                let tag = allMatchedCats.isEmpty ? nil : PluginCategories.shortLabel(for: c, among: allMatchedCats)
                rows.append(.item(c, detail: tag?.isEmpty == false ? tag : nil))
            }
        }
        if !byEmulation.isEmpty {
            rows.append(.header(L("EMULATIONS")))
            for (c, gear) in byEmulation {
                rows.append(.item(c, detail: gear.isEmpty ? nil : "≈ " + gear))
            }
        }
        if !byCategory.isEmpty {
            rows.append(.header("≈ " + PluginCategories.labels(for: allMatchedCats).uppercased()))
            for c in byCategory {
                let tag = PluginCategories.shortLabel(for: c, among: allMatchedCats)
                rows.append(.item(c, detail: tag.isEmpty ? nil : tag))
            }
        }
        table.reloadData()
        countLabel.stringValue = LF("%ld / %ld plugins", byName.count + byEmulation.count + byCategory.count, all.count)
            + (byEmulation.isEmpty ? "" : LF("  ·  %ld emulations", byEmulation.count))
            + (byCategory.isEmpty ? "" : LF("  ·  %ld found by category", byCategory.count))
        selectFirstItem()
    }

    private func isHeader(_ row: Int) -> Bool {
        if case .header = rows[row] { return true }
        return false
    }

    private func selectFirstItem() {
        guard let i = rows.indices.first(where: { !isHeader($0) }) else { return }
        table.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
        table.scrollRowToVisible(max(0, i - 1))
    }

    private func move(_ delta: Int) {
        var r = table.selectedRow
        repeat { r += delta } while r >= 0 && r < rows.count && isHeader(r)
        guard r >= 0, r < rows.count else { return }
        table.selectRowIndexes(IndexSet(integer: r), byExtendingSelection: false)
        table.scrollRowToVisible(r)
    }

    private func pick(row: Int) {
        guard row >= 0, row < rows.count, case .item(let c, _) = rows[row] else { return }
        popover?.close()
        onPick(c)
    }

    @objc private func rowClicked(_ sender: Any?) { pick(row: table.clickedRow) }

    // MARK: Keyboard in the search field

    func controlTextDidChange(_ obj: Notification) { filter(search.stringValue) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.moveDown(_:)): move(+1); return true
        case #selector(NSResponder.moveUp(_:)): move(-1); return true
        case #selector(NSResponder.insertNewline(_:)): pick(row: table.selectedRow); return true
        case #selector(NSResponder.cancelOperation(_:)):
            if search.stringValue.isEmpty { popover?.close() }
            else { search.stringValue = ""; filter("") }
            return true
        default: return false
        }
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { isHeader(row) }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { !isHeader(row) }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .header(let title):
            let l = NSTextField(labelWithString: title)
            l.font = .systemFont(ofSize: 10, weight: .bold)
            l.textColor = .secondaryLabelColor
            return l
        case .item(let c, let detail):
            let v3 = (c.audioComponentDescription.componentFlags & AudioComponentFlags.isV3AudioUnit.rawValue) != 0
            let searching = !search.stringValue.isEmpty
            let text = NSMutableAttributedString(string: "    " + c.name,
                                                 attributes: [.font: NSFont.systemFont(ofSize: 13),
                                                              .foregroundColor: NSColor.labelColor])
            var extra: [String] = []
            if searching { extra.append(c.manufacturerName) }
            if let detail { extra.append(detail) }
            else if let gear = PluginCategories.emulates(c).first { extra.append("≈ " + gear) }   // OsTIrus ≈ Access Virus TI
            if v3 { extra.append("AUv3") }
            if !extra.isEmpty {
                text.append(NSAttributedString(string: "   " + extra.joined(separator: " · "),
                                               attributes: [.font: NSFont.systemFont(ofSize: 11),
                                                            .foregroundColor: NSColor.secondaryLabelColor]))
            }
            let l = NSTextField(labelWithAttributedString: text)
            l.lineBreakMode = .byTruncatingTail
            return l
        }
    }
}
