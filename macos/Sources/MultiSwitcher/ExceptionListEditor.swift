import AppKit
import MultiSwitcherCore
import UniformTypeIdentifiers

/// Редактор одного списка-исключений (приложения или слова): таблица + кнопки «+»/«−».
/// Привязка к данным — через замыкания get/set, чтобы один класс обслуживал любой список.
@MainActor
final class ExceptionListEditor: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    enum Kind { case apps, words }

    private let kind: Kind
    private let getList: () -> [String]
    private let setList: ([String]) -> Void
    private let isProtected: (String) -> Bool
    private let addWordPrompt: String
    var onPreferredHeightChange: ((CGFloat) -> Void)?

    private var items: [String] = []
    private var visibleItems: [String] = []
    private var showUninstalledApps = false
    private let table = GraphiteTableView()
    private let emptyStateLabel = NSTextField(wrappingLabelWithString: "")
    private let addButton = GraphiteButton()
    private let removeButton = GraphiteButton()
    private let toggleUninstalledButton = NSButton()
    private let countLabel = NSTextField(labelWithString: "")
    /// Кэш имени/иконки по bundle id, чтобы не дёргать NSWorkspace на каждый vend ячейки.
    private var infoCache: [String: (text: String, icon: NSImage?, installed: Bool)] = [:]

    private var rowStride: CGFloat { table.rowHeight + table.intercellSpacing.height }

    var preferredHeight: CGFloat {
        let stripH: CGFloat = 38
        if visibleItems.isEmpty { return 84 }
        // Exact integer multiple of rowStride + macOS .inset NSTableView top inset (10pt)
        // so exactly visibleRows fit cleanly without slicing the last row or peeking the next.
        let topInset: CGFloat = 10
        let visibleRows = min(5, max(2, visibleItems.count))
        return CGFloat(visibleRows) * rowStride + topInset + stripH
    }

    func setCompactMode(_ compact: Bool) {
        table.rowHeight = compact ? 26 : 30
        table.intercellSpacing = NSSize(width: 0, height: 2)
        onPreferredHeightChange?(preferredHeight)
    }

    init(kind: Kind,
         get: @escaping () -> [String],
         set: @escaping ([String]) -> Void,
         isProtected: @escaping (String) -> Bool = { _ in false },
         addWordPrompt: String = "") {
        self.kind = kind
        self.getList = get
        self.setList = set
        self.isProtected = isProtected
        self.addWordPrompt = addWordPrompt
        super.init()
        self.table.rowHeight = 30
        self.table.intercellSpacing = NSSize(width: 0, height: 2)
        self.items = get()
    }

    /// Контейнер: прокручиваемая таблица + строка кнопок «+»/«−» снизу.
    func makeContainer(frame: NSRect) -> NSView {
        let container = NSView(frame: frame)
        container.autoresizesSubviews = true
        let stripH: CGFloat = 38

        let scroll = NSScrollView(frame: NSRect(x: 0, y: stripH, width: frame.width, height: frame.height - stripH))
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("col"))
        col.width = frame.width - 4
        col.minWidth = 120
        col.maxWidth = .greatestFiniteMagnitude
        col.resizingMask = .autoresizingMask
        table.addTableColumn(col)
        table.autoresizingMask = [.width]
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.headerView = nil
        table.rowHeight = 30
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.onDeleteSelection = { [weak self] in self?.removeTapped() }
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        let item = NSMenuItem(title: L10n.uiRemove, action: #selector(removeTapped), keyEquivalent: "")
        item.target = self; menu.addItem(item); table.menu = menu
        table.dataSource = self
        table.delegate = self
        scroll.documentView = table
        container.addSubview(scroll)

        emptyStateLabel.stringValue = kind == .apps ? L10n.exceptionsEmptyApps : L10n.exceptionsEmptyWords
        emptyStateLabel.alignment = .center
        emptyStateLabel.textColor = DesignPalette.secondary
        emptyStateLabel.maximumNumberOfLines = 2
        emptyStateLabel.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(emptyStateLabel)
        NSLayoutConstraint.activate([
            emptyStateLabel.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            emptyStateLabel.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            emptyStateLabel.leadingAnchor.constraint(greaterThanOrEqualTo: scroll.leadingAnchor, constant: 18),
            emptyStateLabel.trailingAnchor.constraint(lessThanOrEqualTo: scroll.trailingAnchor, constant: -18),
            emptyStateLabel.widthAnchor.constraint(lessThanOrEqualTo: scroll.widthAnchor, constant: -36)
        ])

        addButton.frame = NSRect(x: 0, y: 0, width: 28, height: 24)
        addButton.autoresizingMask = [.maxYMargin]
        addButton.title = ""
        addButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: L10n.uiAdd)
        addButton.imagePosition = .imageOnly
        addButton.setAccessibilityLabel(L10n.uiAdd)
        addButton.toolTip = L10n.uiAdd
        addButton.bezelStyle = .rounded
        addButton.target = self
        addButton.action = #selector(addTapped)
        container.addSubview(addButton)

        removeButton.frame = NSRect(x: 32, y: 0, width: 28, height: 24)
        removeButton.autoresizingMask = [.maxYMargin]
        removeButton.title = ""
        removeButton.image = NSImage(systemSymbolName: "minus", accessibilityDescription: L10n.uiRemove)
        removeButton.imagePosition = .imageOnly
        removeButton.setAccessibilityLabel(L10n.uiRemove)
        removeButton.toolTip = L10n.uiRemove
        removeButton.bezelStyle = .rounded
        removeButton.target = self
        removeButton.action = #selector(removeTapped)
        removeButton.isEnabled = false
        container.addSubview(removeButton)

        toggleUninstalledButton.isBordered = false
        toggleUninstalledButton.font = SystemTypography.font(.footnote)
        toggleUninstalledButton.contentTintColor = DesignPalette.secondary
        toggleUninstalledButton.target = self
        toggleUninstalledButton.action = #selector(toggleUninstalledTapped)
        toggleUninstalledButton.translatesAutoresizingMaskIntoConstraints = false
        toggleUninstalledButton.isHidden = true
        container.addSubview(toggleUninstalledButton)

        let separator = NSBox(frame: NSRect(x: 0, y: 31, width: frame.width, height: 1))
        separator.boxType = .separator; separator.autoresizingMask = [.width, .maxYMargin]
        container.addSubview(separator)

        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.alignment = .right; countLabel.font = SystemTypography.font(.footnote)
        countLabel.textColor = DesignPalette.secondary
        container.addSubview(countLabel)

        NSLayoutConstraint.activate([
            countLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            countLabel.centerYAnchor.constraint(equalTo: removeButton.centerYAnchor),
            toggleUninstalledButton.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 68),
            toggleUninstalledButton.centerYAnchor.constraint(equalTo: removeButton.centerYAnchor),
            toggleUninstalledButton.trailingAnchor.constraint(lessThanOrEqualTo: countLabel.leadingAnchor, constant: -8),
        ])

        rebuildVisibleItems()
        return container
    }

    // MARK: - Table data

    func numberOfRows(in tableView: NSTableView) -> Int { visibleItems.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard visibleItems.indices.contains(row) else { return nil }
        let id = visibleItems[row]
        let info = cellInfo(id)
        let protected = isProtected(id)
        let cell = NSTableCellView()

        let text = NSTextField(labelWithString: info.text)
        text.lineBreakMode = .byTruncatingTail
        text.toolTip = kind == .apps
            ? (protected ? "\(info.text)\n\(id)\n\(L10n.exceptionsProtectedTooltip)" : "\(info.text)\n\(id)")
            : info.text
        text.translatesAutoresizingMaskIntoConstraints = false
        if protected || (kind == .apps && !info.installed && !id.hasSuffix("*")) {
            text.textColor = DesignPalette.secondary
        }
        cell.addSubview(text)

        var leading: CGFloat = 6
        if kind == .apps {
            let fallbackSymbol = id.hasSuffix("*") ? "square.stack.3d.up" : "app.dashed"
            let iv = NSImageView(image: info.icon ?? NSImage(systemSymbolName: fallbackSymbol, accessibilityDescription: nil) ?? NSImage())
            iv.contentTintColor = DesignPalette.secondary
            iv.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(iv)
            NSLayoutConstraint.activate([
                iv.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
                iv.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                iv.widthAnchor.constraint(equalToConstant: 16),
                iv.heightAnchor.constraint(equalToConstant: 16),
            ])
            leading = 28
        }
        if protected {
            let lock = NSImageView(image: NSImage(systemSymbolName: "lock.fill", accessibilityDescription: L10n.exceptionsProtectedTooltip) ?? NSImage())
            lock.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            lock.contentTintColor = DesignPalette.secondary
            lock.toolTip = L10n.exceptionsProtectedTooltip
            lock.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(lock)
            NSLayoutConstraint.activate([
                lock.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
                lock.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                lock.widthAnchor.constraint(equalToConstant: 14),
                lock.heightAnchor.constraint(equalToConstant: 14),
                text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: leading),
                text.trailingAnchor.constraint(equalTo: lock.leadingAnchor, constant: -6),
                text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        } else {
            NSLayoutConstraint.activate([
                text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: leading),
                text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
                text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        table.needsDisplay = true
        updateRemoveButton()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let row = table.selectedRow
        let removable = row >= 0 && row < visibleItems.count && !isProtected(visibleItems[row])
        menu.items.first?.isEnabled = removable
    }

    private func updateRemoveButton() {
        let row = table.selectedRow
        removeButton.isEnabled = row >= 0 && row < visibleItems.count && !isProtected(visibleItems[row])
    }

    // MARK: - Actions

    @objc private func toggleUninstalledTapped() {
        showUninstalledApps.toggle()
        rebuildVisibleItems()
    }

    @objc private func addTapped() {
        switch kind {
        case .apps: presentAddAppMenu()
        case .words: addWord()
        }
    }

    @objc private func removeTapped() {
        let row = table.selectedRow
        guard row >= 0, row < visibleItems.count else { return }
        let value = visibleItems[row]
        guard !isProtected(value) else { return }
        MultiDeletionConfirmation.request(window: table.window,
            defaults: MultiAuditEnvironment.defaults(appID: "com.multiswitcher.app"),
            kind: kind == .apps ? "apps" : "words",
            title: L10n.languageCode == "ru" ? "удалить «\(displayText(value))»?" : "delete ‘\(displayText(value))’?",
            russian: L10n.languageCode == "ru") { [weak self] in
                guard let self, !self.isProtected(value) else { return }
                self.items = self.getList(); self.items.removeAll { $0 == value }
                self.setList(self.items)
                guard self.getList() == self.items else {
                    self.items = self.getList()
                    throw NSError(domain: "MultiSwitcher", code: 1, userInfo: [NSLocalizedDescriptionKey: L10n.languageCode == "ru" ? "не удалось сохранить список. повторите удаление." : "could not save the list. please retry."])
                }
                self.rebuildVisibleItems()
                if !self.visibleItems.isEmpty {
                    self.table.selectRowIndexes(IndexSet(integer: min(row, self.visibleItems.count - 1)), byExtendingSelection: false)
                }
            }
    }

    private func presentAddAppMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let runningHeader = NSMenuItem(title: L10n.exceptionsAddRunning, action: nil, keyEquivalent: "")
        runningHeader.isEnabled = false
        menu.addItem(runningHeader)

        let existing = Set(getList())
        let selfID = Bundle.main.bundleIdentifier
        var seen = Set<String>()
        let running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> (id: String, name: String, icon: NSImage?)? in
                guard let id = app.bundleIdentifier, id != selfID, !existing.contains(id), seen.insert(id).inserted else { return nil }
                return (id: id, name: app.localizedName ?? displayText(id), icon: app.icon)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        if running.isEmpty {
            let empty = NSMenuItem(title: L10n.exceptionsAddRunningEmpty, action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for app in running {
                let item = NSMenuItem(title: app.name, action: #selector(addRunningApp(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = app.id
                if let icon = app.icon?.copy() as? NSImage {
                    icon.size = NSSize(width: 16, height: 16)
                    item.image = icon
                }
                menu.addItem(item)
            }
        }
        menu.addItem(.separator())
        let chooseFile = NSMenuItem(title: L10n.exceptionsAddFromFinder, action: #selector(addAppFromPanel), keyEquivalent: "")
        chooseFile.target = self
        menu.addItem(chooseFile)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: addButton.bounds.maxY + 2), in: addButton)
    }

    @objc private func addRunningApp(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        items = getList()
        guard !items.contains(id) else { return }
        items.append(id)
        persist()
    }

    @objc private func addAppFromPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [UTType.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK else { return }
        items = getList()
        var added = false
        for url in panel.urls {
            guard let id = Bundle(url: url)?.bundleIdentifier, !items.contains(id) else { continue }
            items.append(id)
            added = true
        }
        if added { persist() }
    }

    private func addWord() {
        let alert = GraphiteAlert()
        alert.messageText = addWordPrompt
        let field = GraphiteTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        alert.accessoryView = field
        alert.addButton(withTitle: L10n.commonAdd)
        alert.addButton(withTitle: L10n.commonCancel)
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let word = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        items = getList()
        guard !word.isEmpty,
              !items.contains(where: { $0.caseInsensitiveCompare(word) == .orderedSame }) else { return }
        items.append(word)
        persist()
    }

    private func persist() {
        setList(items)
        rebuildVisibleItems()
    }

    func reloadFromStore() {
        items = getList()
        rebuildVisibleItems()
    }

    private func rebuildVisibleItems() {
        if kind == .apps {
            let installed = items.filter { isInstalledOrWildcard($0) }
            let uninstalled = items.filter { !isInstalledOrWildcard($0) }
            visibleItems = showUninstalledApps ? (installed + uninstalled) : installed
            if uninstalled.isEmpty {
                toggleUninstalledButton.isHidden = true
            } else {
                toggleUninstalledButton.isHidden = false
                toggleUninstalledButton.title = showUninstalledApps
                    ? L10n.exceptionsHideUninstalled
                    : L10n.exceptionsShowUninstalled(uninstalled.count)
            }
        } else {
            visibleItems = items
            toggleUninstalledButton.isHidden = true
        }
        table.reloadData()
        updateEmptyState()
        updateRemoveButton()
    }

    private func isInstalledOrWildcard(_ id: String) -> Bool {
        id.hasSuffix("*") || cellInfo(id).installed
    }

    private func updateEmptyState() {
        emptyStateLabel.isHidden = !visibleItems.isEmpty
        countLabel.stringValue = L10n.exceptionsCount(items.count, apps: kind == .apps)
        onPreferredHeightChange?(preferredHeight)
    }

    // MARK: - Display helpers

    private func cellInfo(_ id: String) -> (text: String, icon: NSImage?, installed: Bool) {
        if let cached = infoCache[id] { return cached }
        let installed = kind == .apps && !id.hasSuffix("*") && NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil
        let info = (text: displayText(id), icon: kind == .apps ? appIcon(id) : nil, installed: installed)
        infoCache[id] = info
        return info
    }

    private func displayText(_ id: String) -> String {
        guard kind == .apps else { return id }
        if id.hasSuffix("*") { return String(id.dropLast()) + "* \(L10n.exceptionsWildcardAll)" }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            let name = FileManager.default.displayName(atPath: url.path)
            return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
        }
        if let known = AutoSwitchPolicy.knownAppDisplayNames[id] {
            return known
        }
        let shortName = id.split(separator: ".").last.map(String.init) ?? id
        return shortName.replacingOccurrences(of: "-", with: " ")
    }

    private func appIcon(_ id: String) -> NSImage? {
        guard !id.hasSuffix("*"),
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}
