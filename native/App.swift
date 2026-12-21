import AppKit

private let sampleBefore = """
import { useMemo, useState } from 'react';

export function SearchResults({ items, query }) {
  const [limit, setLimit] = useState(8);

  const visibleItems = useMemo(() => {
    return items
      .filter(item => item.name.includes(query))
      .slice(0, limit);
  }, [items, query, limit]);

  return (
    <section className="results">
      <h2>Search results</h2>
      <p>{visibleItems.length} matches</p>
      {visibleItems.map(item => (
        <article key={item.id}>{item.name}</article>
      ))}
      <button onClick={() => setLimit(limit + 8)}>
        Show more
      </button>
    </section>
  );
}
"""

private let sampleAfter = """
import { useDeferredValue, useMemo, useState } from 'react';

export function SearchResults({ items, query, pageSize = 10 }) {
  const [limit, setLimit] = useState(pageSize);
  const deferredQuery = useDeferredValue(query.trim().toLowerCase());

  const visibleItems = useMemo(() => {
    return items
      .filter(item => item.name.toLowerCase().includes(deferredQuery))
      .sort((a, b) => a.name.localeCompare(b.name))
      .slice(0, limit);
  }, [items, deferredQuery, limit]);

  return (
    <section className="results" aria-live="polite">
      <header>
        <h2>Search results</h2>
        <span>{visibleItems.length} matches</span>
      </header>
      {visibleItems.map(item => (
        <article key={item.id}>{item.name}</article>
      ))}
      <button onClick={() => setLimit(current => current + pageSize)}>
        Load more
      </button>
    </section>
  );
}
"""

final class MetricView: NSView {
    let number = NSTextField(labelWithString: "—")
    init(_ label: String, symbol: String, colour: NSColor) {
        super.init(frame: .zero)
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!)
        icon.contentTintColor = colour
        let caption = NSTextField(labelWithString: label)
        caption.font = .systemFont(ofSize: 10)
        caption.textColor = .secondaryLabelColor
        number.font = .monospacedDigitSystemFont(ofSize: 19, weight: .semibold)
        number.textColor = colour
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10, weight: .regular)
        let captionRow = NSStackView(views: [icon, caption])
        captionRow.spacing = 4
        let content = NSStackView(views: [number, captionRow])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 4
        addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            content.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
            content.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4)
        ])
        setAccessibilityElement(true)
        setAccessibilityLabel(label)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func update(_ value: String) { number.stringValue = value; setAccessibilityValue(value) }
}

final class ChangeCell: NSTableCellView {
    let heading = NSTextField(labelWithString: "")
    let detail = NSTextField(labelWithString: "")
    let counts = NSTextField(labelWithString: "")
    let icon = NSImageView(image: NSImage(systemSymbolName: "arrow.left.arrow.right", accessibilityDescription: nil)!)
    let iconBackground = NSView()
    override init(frame: NSRect) {
        super.init(frame: frame)
        heading.font = .systemFont(ofSize: 12, weight: .semibold)
        detail.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        detail.textColor = .secondaryLabelColor
        counts.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        icon.contentTintColor = .secondaryLabelColor
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
        iconBackground.wantsLayer = true
        iconBackground.layer?.cornerRadius = 9
        iconBackground.addSubview(icon)
        icon.translatesAutoresizingMaskIntoConstraints = false
        let top = NSStackView(views: [heading, NSView(), counts])
        let labels = NSStackView(views: [top, detail])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 4
        let stack = NSStackView(views: [iconBackground, labels])
        stack.spacing = 10
        addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconBackground.widthAnchor.constraint(equalToConstant: 30),
            iconBackground.heightAnchor.constraint(equalToConstant: 30),
            icon.centerXAnchor.constraint(equalTo: iconBackground.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: iconBackground.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            top.widthAnchor.constraint(equalTo: labels.widthAnchor)
        ])
        textField = heading
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    var changeColour: NSColor = .controlAccentColor { didSet { refreshTint() } }
    private func refreshTint() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            icon.contentTintColor = changeColour
            iconBackground.layer?.backgroundColor = changeColour.withAlphaComponent(0.12).cgColor
        }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTint()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSToolbarDelegate, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    let original = EditorPane(original: true)
    let modified = EditorPane(original: false)
    var window: NSWindow!
    let language = NSPopUpButton()
    let detail = NSSegmentedControl(labels: ["Characters", "Words", "Lines"], trackingMode: .selectOne, target: nil, action: nil)
    var toggles: [NSButton] = []
    let metrics = [MetricView("Modified", symbol: "pencil", colour: .systemOrange),
                   MetricView("Added", symbol: "plus", colour: .systemGreen),
                   MetricView("Removed", symbol: "minus", colour: .systemRed)]
    let similarityValue = NSTextField(labelWithString: "—")
    let status = NSTextField(labelWithString: "Ready")
    let position = NSTextField(labelWithString: "No changes")
    let indexHeading = NSTextField(labelWithString: "Changes")
    let indexCount = NSTextField(labelWithString: "0")
    let emptyIndex = NSTextField(wrappingLabelWithString: "Your texts match.")
    let table = NSTableView()
    let spinner = NSProgressIndicator()
    var previous: NSToolbarItem?
    var next: NSToolbarItem?
    let splitController = NSSplitViewController()
    let editorController = NSSplitViewController()
    let optionsPopover = NSPopover()
    let optionsButton = NSButton(image: NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: "Comparison options")!, target: nil, action: nil)
    let similarityBar = NSProgressIndicator()
    var comparison: Comparison?
    var generation: UInt64 = 0
    var scheduled: DispatchWorkItem?
    let worker = DispatchQueue(label: "uk.co.diffr.comparison", qos: .userInitiated)
    let fileWorker = DispatchQueue(label: "uk.co.diffr.files", qos: .userInitiated)
    var syncingScroll = false
    var updating = false
    var originalDirty = false
    var modifiedDirty = false
    var originalURL: URL?
    var modifiedURL: URL?
    var originalEncoding = String.Encoding.utf8
    var modifiedEncoding = String.Encoding.utf8
    var originalRevision = 0
    var modifiedRevision = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        applyPreferredAppearance()
        makeMenus()
        makeWindow()
        original.changed = { [weak self] in self?.edited(original: true) }
        modified.changed = { [weak self] in self?.edited(original: false) }
        original.scrolled = { [weak self] pane in self?.linkScroll(from: pane) }
        modified.scrolled = { [weak self] pane in self?.linkScroll(from: pane) }
        original.peer = modified
        modified.peer = original
        original.openRequested = { [weak self] in self?.openOriginal() }
        modified.openRequested = { [weak self] in self?.openModified() }
        original.saveRequested = { [weak self] in self?.saveOriginal() }
        modified.saveRequested = { [weak self] in self?.saveModified() }
        for pane in [original, modified] {
            pane.changeSelected = { [weak self] index in self?.selectChange(index) }
            pane.foldAllRequested = { [weak self] collapsed in
                if collapsed { self?.foldBlocks() } else { self?.unfoldBlocks() }
            }
            pane.foldToggled = { [weak self] source, line, folded in
                guard let self, let comparison = self.comparison else { return }
                let target = source.original ? self.modified : self.original
                let mapped = self.mapLine(line, fromOriginal: source.original, comparison: comparison)
                self.syncingScroll = true
                target.toggleFold(onLine: mapped, folded: folded)
                self.syncingScroll = false
            }
        }
        original.text.openFile = { [weak self] url in self?.read(url, original: true) }
        modified.text.openFile = { [weak self] url in self?.read(url, original: false) }
        updating = true
        original.replace(sampleBefore)
        modified.replace(sampleAfter)
        updating = false
        updateEditorOptions()
        scheduleComparison(immediate: true)
        window.center()
        window.makeKeyAndOrderFront(nil)
        installAppearanceControl()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.window.contentView?.layoutSubtreeIfNeeded()
            let split = self.editorController.splitView
            split.setPosition((split.bounds.width - split.dividerThickness) / 2, ofDividerAt: 0)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func makeWindow() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1460, height: 900),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = "Diffr"
        window.subtitle = "Untitled comparison"
        window.minSize = NSSize(width: 1000, height: 620)
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.toolbarStyle = .unified
        window.setFrameAutosaveName("DiffrMainWindow")

        configureOptions()
        let rootController = NSViewController()
        let backdrop = NSVisualEffectView()
        backdrop.material = .underWindowBackground
        backdrop.blendingMode = .behindWindow
        backdrop.state = .followsWindowActiveState
        rootController.view = backdrop
        rootController.addChild(splitController)
        splitController.splitView.isVertical = true
        splitController.splitView.dividerStyle = .thin
        splitController.splitView.autosaveName = "DiffrSidebar"
        editorController.splitView.isVertical = true
        editorController.splitView.dividerStyle = .thin

        for pane in [original, modified] {
            let controller = NSViewController()
            controller.view = pane
            let item = NSSplitViewItem(viewController: controller)
            item.minimumThickness = 280
            item.holdingPriority = .defaultLow
            editorController.addSplitViewItem(item)
        }
        let sidebarController = NSViewController()
        sidebarController.view = makeIndex()
        let sidebar = NSSplitViewItem(sidebarWithViewController: sidebarController)
        sidebar.minimumThickness = 250
        sidebar.maximumThickness = 340
        sidebar.preferredThicknessFraction = 0.18
        sidebar.canCollapseFromWindowResize = false
        sidebar.collapseBehavior = .preferResizingSiblingsWithFixedSplitView
        sidebar.allowsFullHeightLayout = true
        splitController.addSplitViewItem(sidebar)

        let contentController = NSViewController()
        let content = NSView()
        contentController.view = content
        contentController.addChild(editorController)
        let editors = editorController.view
        let footer = makeFooter()
        let workspace = SurfaceBox()
        workspace.surfaceColour = .textBackgroundColor
        workspace.contentView = editors
        editors.wantsLayer = true
        editors.layer?.cornerRadius = 11
        editors.layer?.masksToBounds = true
        content.addSubview(workspace)
        content.addSubview(footer)
        workspace.translatesAutoresizingMaskIntoConstraints = false
        footer.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            workspace.leadingAnchor.constraint(equalTo: content.safeAreaLayoutGuide.leadingAnchor, constant: 14),
            workspace.trailingAnchor.constraint(equalTo: content.safeAreaLayoutGuide.trailingAnchor, constant: -14),
            workspace.topAnchor.constraint(equalTo: content.safeAreaLayoutGuide.topAnchor, constant: 12),
            workspace.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),
            footer.leadingAnchor.constraint(equalTo: content.safeAreaLayoutGuide.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: content.safeAreaLayoutGuide.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            footer.heightAnchor.constraint(equalToConstant: 32)
        ])
        let contentItem = NSSplitViewItem(viewController: contentController)
        contentItem.minimumThickness = 560
        // macOS 26 provides this property even when building with the 15.x SDK.
        #if compiler(>=6.2)
        contentItem.automaticallyAdjustsSafeAreaInsets = true
        #else
        contentItem.setValue(true, forKey: "automaticallyAdjustsSafeAreaInsets")
        #endif
        splitController.addSplitViewItem(contentItem)
        let split = splitController.view
        backdrop.addSubview(split)
        split.translatesAutoresizingMaskIntoConstraints = false
        // NSStackView's cross-axis alignment is optional. NSSplitView's
        // holding priorities can otherwise shrink and offset the workspace.
        // Anchor the controller's complete split view directly to the window.
        NSLayoutConstraint.activate([
            split.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
            split.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
            split.topAnchor.constraint(equalTo: backdrop.topAnchor),
            split.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor)
        ])
        window.contentViewController = rootController
        let toolbar = NSToolbar(identifier: "DiffrNativeToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        window.toolbar = toolbar
    }

    func configureOptions() {
        let defaults = UserDefaults.standard
        language.addItems(withTitles: languageNames)
        language.selectItem(at: min(max(0, defaults.integer(forKey: "language")), languageNames.count - 1))
        language.controlSize = .regular
        language.target = self
        language.action = #selector(optionsChanged)
        language.setAccessibilityLabel("Language")
        detail.selectedSegment = min(max(0, defaults.integer(forKey: "detail")), 2)
        detail.target = self
        detail.action = #selector(optionsChanged)
        detail.setAccessibilityLabel("Comparison detail")
        detail.toolTip = "Compare characters, words or whole lines"
        let names = ["Ignore case", "Ignore whitespace", "Ignore blank lines", "Syntax colours", "Wrap long lines", "Linked scrolling", "Show minimap"]
        toggles = names.enumerated().map { index, name in
            let button = NSButton(checkboxWithTitle: name, target: self, action: #selector(optionsChanged))
            button.font = .systemFont(ofSize: 12)
            let key = "option\(index)"
            button.state = defaults.object(forKey: key) == nil ? (index >= 3 ? .on : .off) : (defaults.bool(forKey: key) ? .on : .off)
            return button
        }
        let title = label("Comparison options", size: 15, weight: .semibold)
        let comparisonLabel = label("Compare", size: 11, weight: .semibold, colour: .secondaryLabelColor)
        let displayLabel = label("Editor", size: 11, weight: .semibold, colour: .secondaryLabelColor)
        let languageRow = NSStackView(views: [label("Language", size: 12), NSView(), language])
        languageRow.distribution = .fill
        let stack = NSStackView(views: [title, languageRow, separator(), comparisonLabel] + Array(toggles.prefix(3))
                                + [separator(), displayLabel] + Array(toggles.dropFirst(3)))
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.distribution = .fill
        stack.spacing = 12
        let controller = NSViewController()
        controller.view = NSView()
        controller.view.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor, constant: -22),
            stack.topAnchor.constraint(equalTo: controller.view.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: controller.view.bottomAnchor, constant: -22),
            controller.view.widthAnchor.constraint(equalToConstant: 300),
            languageRow.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        for view in stack.arrangedSubviews where view is NSBox {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        optionsPopover.contentViewController = controller
        optionsPopover.contentSize = controller.view.fittingSize
        optionsPopover.behavior = .transient
        optionsPopover.animates = true
        optionsButton.bezelStyle = .automatic
        optionsButton.target = self
        optionsButton.action = #selector(showOptions)
        optionsButton.toolTip = "Comparison options"
    }

    func label(_ title: String, size: CGFloat, weight: NSFont.Weight = .regular, colour: NSColor = .labelColor) -> NSTextField {
        let field = NSTextField(labelWithString: title)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = colour
        return field
    }
    func separator() -> NSView {
        let view = NSBox()
        view.boxType = .separator
        return view
    }
    func makeFooter() -> NSView {
        let footer = NSView()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.widthAnchor.constraint(equalToConstant: 12).isActive = true
        spinner.heightAnchor.constraint(equalToConstant: 12).isActive = true
        status.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        status.textColor = .secondaryLabelColor
        position.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        position.textColor = .secondaryLabelColor
        let lock = NSImageView(image: NSImage(systemSymbolName: "lock", accessibilityDescription: "Local only")!)
        lock.contentTintColor = .tertiaryLabelColor
        lock.widthAnchor.constraint(equalToConstant: 11).isActive = true
        let privacy = label("On this Mac", size: 10, colour: .secondaryLabelColor)
        let stack = NSStackView(views: [lock, privacy, NSView(), spinner, status, label("·", size: 10, colour: .tertiaryLabelColor), position])
        stack.spacing = 8
        footer.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -16),
            stack.centerYAnchor.constraint(equalTo: footer.centerYAnchor)
        ])
        return footer
    }
    func makeIndex() -> NSView {
        // NSSplitViewItem supplies the native glass. A legacy sidebar material
        // here would cover it and flatten the window's colour and depth.
        let sidebar = NSView(frame: NSRect(x: 0, y: 0, width: 270, height: 800))
        let title = label("Comparison", size: 19, weight: .semibold)
        let subtitle = label("Original → Modified", size: 11, colour: .secondaryLabelColor)
        similarityValue.font = .monospacedDigitSystemFont(ofSize: 30, weight: .semibold)
        similarityValue.textColor = .labelColor
        let similarityRow = NSStackView(views: [label("Similarity", size: 12, weight: .medium, colour: .secondaryLabelColor), NSView(), similarityValue])
        similarityBar.style = .bar
        similarityBar.isIndeterminate = false
        similarityBar.minValue = 0
        similarityBar.maxValue = 100
        similarityBar.controlSize = .small
        let counts = NSStackView(views: metrics)
        counts.distribution = .fillEqually
        counts.spacing = 8
        let rule = separator()
        let summaryContent = NSStackView(views: [similarityRow, similarityBar, rule, counts])
        summaryContent.orientation = .vertical
        summaryContent.alignment = .leading
        summaryContent.spacing = 14
        summaryContent.setCustomSpacing(8, after: similarityRow)
        let summary = SurfaceBox()
        summary.surfaceColour = .controlBackgroundColor
        summary.surfaceOpacity = 0.55
        summary.contentView?.addSubview(summaryContent)
        summaryContent.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            summaryContent.leadingAnchor.constraint(equalTo: summary.contentView!.leadingAnchor, constant: 14),
            summaryContent.trailingAnchor.constraint(equalTo: summary.contentView!.trailingAnchor, constant: -14),
            summaryContent.topAnchor.constraint(equalTo: summary.contentView!.topAnchor, constant: 14),
            summaryContent.bottomAnchor.constraint(equalTo: summary.contentView!.bottomAnchor, constant: -14)
        ])
        for view in [similarityRow, similarityBar, rule, counts] {
            view.widthAnchor.constraint(equalTo: summaryContent.widthAnchor).isActive = true
        }
        indexHeading.font = .systemFont(ofSize: 12, weight: .semibold)
        indexCount.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        indexCount.textColor = .secondaryLabelColor
        let changesRow = NSStackView(views: [indexHeading, NSView(), indexCount])
        let header = NSStackView(views: [title, subtitle, summary, changesRow])
        header.orientation = .vertical
        header.alignment = .leading
        header.distribution = .fill
        header.spacing = 6
        header.setCustomSpacing(20, after: subtitle)
        header.setCustomSpacing(24, after: summary)
        summary.widthAnchor.constraint(equalTo: header.widthAnchor).isActive = true
        changesRow.widthAnchor.constraint(equalTo: header.widthAnchor).isActive = true
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("change"))
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 62
        table.intercellSpacing = NSSize(width: 0, height: 4)
        table.style = .sourceList
        table.backgroundColor = .clear
        table.usesAlternatingRowBackgroundColors = false
        table.dataSource = self
        table.delegate = self
        table.allowsEmptySelection = true
        table.setAccessibilityLabel("Changes")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.borderType = .noBorder
        sidebar.addSubview(header)
        sidebar.addSubview(scroll)
        header.translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -16),
            header.topAnchor.constraint(equalTo: sidebar.safeAreaLayoutGuide.topAnchor, constant: 22),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 4),
            scroll.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -4),
            scroll.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -12)
        ])
        emptyIndex.stringValue = "Your texts match."
        emptyIndex.font = .systemFont(ofSize: 12)
        emptyIndex.textColor = .secondaryLabelColor
        emptyIndex.alignment = .center
        sidebar.addSubview(emptyIndex)
        emptyIndex.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            emptyIndex.centerXAnchor.constraint(equalTo: sidebar.centerXAnchor),
            emptyIndex.topAnchor.constraint(equalTo: scroll.topAnchor, constant: 24),
            emptyIndex.widthAnchor.constraint(lessThanOrEqualTo: sidebar.widthAnchor, constant: -32)
        ])
        return sidebar
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .init("sidebarSeparator"), .init("open"), .flexibleSpace, .init("detail"),
         .init("navigation"), .init("appearance"), .init("options"), .init("more")]
    }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .init("sidebarSeparator"), .init("open"), .flexibleSpace, .init("detail"),
         .flexibleSpace, .init("navigation"), .init("appearance"), .init("options"), .init("more")]
    }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        if id == .init("sidebarSeparator") {
            return NSTrackingSeparatorToolbarItem(identifier: id, splitView: splitController.splitView, dividerIndex: 0)
        }
        if id == .init("detail") {
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Diff detail"
            item.view = detail
            return item
        }
        if id == .init("appearance") {
            let item = NSMenuToolbarItem(itemIdentifier: id)
            item.label = "Appearance"
            item.image = NSImage(systemSymbolName: "circle.lefthalf.filled", accessibilityDescription: "Appearance")
            item.toolTip = "Switch Light and Dark. Open the menu to follow the system appearance."
            item.target = self
            item.action = #selector(toggleAppearance)
            item.menu = makeAppearanceMenu()
            return item
        }
        if id == .init("navigation") {
            let group = NSToolbarItemGroup(itemIdentifier: id)
            group.label = "Navigate changes"
            let definitions: [(String, String, Selector)] = [("Previous change", "chevron.up", #selector(previousChange)),
                                                           ("Next change", "chevron.down", #selector(nextChange))]
            group.subitems = definitions.enumerated().map { index, definition in
                let item = NSToolbarItem(itemIdentifier: .init("change\(index)"))
                item.label = definition.0
                item.toolTip = definition.0
                item.image = NSImage(systemSymbolName: definition.1, accessibilityDescription: definition.0)
                item.target = self
                item.action = definition.2
                item.autovalidates = false
                return item
            }
            previous = group.subitems[0]
            next = group.subitems[1]
            updateNavigation()
            return group
        }
        if id == .init("options") {
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Options"
            item.view = optionsButton
            return item
        }
        if id == .init("open") || id == .init("more") {
            let item = NSMenuToolbarItem(itemIdentifier: id)
            let isOpen = id == .init("open")
            item.label = isOpen ? "Open files" : "More"
            item.image = NSImage(systemSymbolName: isOpen ? "folder" : "ellipsis", accessibilityDescription: item.label)
            let menu = NSMenu()
            if isOpen {
                add(menu, "Open Original…", #selector(openOriginal), "")
                add(menu, "Open Modified…", #selector(openModified), "")
            } else {
                add(menu, "Swap Sides", #selector(swapSides), "")
                add(menu, "Load Sample", #selector(loadSample), "")
                menu.addItem(.separator())
                add(menu, "Fold All Blocks", #selector(foldBlocks), "")
                add(menu, "Unfold All Blocks", #selector(unfoldBlocks), "")
                menu.addItem(.separator())
                add(menu, "Clear", #selector(clear), "")
            }
            item.menu = menu
            item.showsIndicator = isOpen
            return item
        }
        if id == .toggleSidebar {
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Toggle Sidebar"
            item.image = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: item.label)
            item.target = self
            item.action = #selector(toggleSidebar)
            return item
        }
        return nil
    }
    @objc func toggleSidebar() { splitController.toggleSidebar(nil) }
    private var preferredAppearance: String {
        let saved = UserDefaults.standard.string(forKey: "appearanceMode") ?? "system"
        return ["system", "light", "dark"].contains(saved) ? saved : "system"
    }
    func applyPreferredAppearance() {
        switch preferredAppearance {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
    @objc func toggleAppearance() {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        UserDefaults.standard.set(dark ? "light" : "dark", forKey: "appearanceMode")
        applyPreferredAppearance()
    }
    @objc func chooseAppearance(_ sender: NSMenuItem) {
        guard let mode = sender.representedObject as? String, ["system", "light", "dark"].contains(mode) else { return }
        UserDefaults.standard.set(mode, forKey: "appearanceMode")
        applyPreferredAppearance()
    }
    func makeAppearanceMenu() -> NSMenu {
        let menu = NSMenu(title: "Appearance")
        menu.delegate = self
        for (title, mode, symbol) in [("System", "system", "desktopcomputer"), ("Light", "light", "sun.max"), ("Dark", "dark", "moon")] {
            let item = NSMenuItem(title: title, action: #selector(chooseAppearance(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.state = mode == preferredAppearance ? .on : .off
            menu.addItem(item)
        }
        return menu
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        for item in menu.items {
            item.state = (item.representedObject as? String) == preferredAppearance ? .on : .off
        }
    }
    private func installAppearanceControl() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "appearanceToolbarInstalled"), let toolbar = window.toolbar else { return }
        if !toolbar.items.contains(where: { $0.itemIdentifier == .init("appearance") }) {
            let index = toolbar.items.firstIndex(where: { $0.itemIdentifier == .init("options") }) ?? toolbar.items.count
            toolbar.insertItem(withItemIdentifier: .init("appearance"), at: index)
        }
        defaults.set(true, forKey: "appearanceToolbarInstalled")
    }
    @objc func showOptions() {
        if optionsPopover.isShown { optionsPopover.performClose(nil) }
        else { optionsPopover.show(relativeTo: optionsButton.bounds, of: optionsButton, preferredEdge: .minY) }
    }

    func edited(original isOriginal: Bool) {
        if isOriginal { originalRevision += 1 } else { modifiedRevision += 1 }
        guard !updating else { return }
        if isOriginal { originalDirty = true } else { modifiedDirty = true }
        window.isDocumentEdited = originalDirty || modifiedDirty
        scheduleComparison()
    }
    @objc func optionsChanged(_ sender: Any?) {
        UserDefaults.standard.set(language.indexOfSelectedItem, forKey: "language")
        UserDefaults.standard.set(detail.selectedSegment, forKey: "detail")
        for (index, button) in toggles.enumerated() { UserDefaults.standard.set(button.state == .on, forKey: "option\(index)") }
        updateEditorOptions()
        scheduleComparison()
    }
    func updateEditorOptions() {
        for pane in [original, modified] {
            pane.syntaxEnabled = toggles[3].state == .on
            pane.setWrap(toggles[4].state == .on)
            pane.setMinimapVisible(toggles[6].state == .on)
            pane.refreshColours()
        }
    }
    func scheduleComparison(immediate: Bool = false) {
        generation = diffr_new_generation()
        scheduled?.cancel()
        comparison = nil
        original.invalidateComparison()
        modified.invalidateComparison()
        table.reloadData()
        updateNavigation()
        emptyIndex.stringValue = "Comparing…"
        emptyIndex.isHidden = false
        indexCount.stringValue = "—"
        metrics.forEach { $0.update("—") }
        similarityValue.stringValue = "—"
        similarityBar.doubleValue = 0
        status.stringValue = "Comparing…"
        spinner.startAnimation(nil)
        let current = generation
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.generation == current else { return }
            let before = self.original.text.string
            let after = self.modified.text.string
            let flags = self.toggles.prefix(3).enumerated().reduce(UInt32(0)) { value, pair in
                value | (pair.element.state == .on ? UInt32(1 << pair.offset) : 0)
            }
            let detail = UInt32(self.detail.selectedSegment)
            let language = UInt32(self.language.indexOfSelectedItem)
            self.worker.async { [weak self] in
                let result = Comparison.calculate(before, after, flags: flags, detail: detail, language: language, generation: current)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == current else { return }
                    self.spinner.stopAnimation(nil)
                    guard let result else {
                        self.status.stringValue = "Comparison failed. Change an option to try again."
                        self.emptyIndex.stringValue = "Comparison unavailable"
                        return
                    }
                    self.apply(result)
                }
            }
        }
        scheduled = task
        DispatchQueue.main.asyncAfter(deadline: .now() + (immediate ? 0 : 0.12), execute: task)
    }
    func apply(_ result: Comparison) {
        comparison = result
        original.setComparison(result)
        modified.setComparison(result)
        let s = result.summary
        let values = [s.modified, s.added, s.removed]
        for (index, value) in values.enumerated() { metrics[index].update(value.formatted()) }
        similarityValue.stringValue = "\(s.similarity)%"
        similarityBar.doubleValue = Double(s.similarity)
        indexCount.stringValue = s.hunk_count.formatted()
        emptyIndex.stringValue = "✓ Your texts match."
        emptyIndex.isHidden = s.hunk_count > 0
        table.reloadData()
        updateNavigation()
        let name = languageNames[min(Int(s.language), languageNames.count - 1)]
        status.stringValue = "\(name) · \(String(format: "%.1f", s.elapsed_ms)) ms\(s.coarse != 0 ? " · Broad highlights in complex regions" : "")"
    }

    func numberOfRows(in tableView: NSTableView) -> Int { comparison?.hunks.count ?? 0 }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let comparison, comparison.hunks.indices.contains(row) else { return nil }
        let id = NSUserInterfaceItemIdentifier("ChangeCell")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? ChangeCell) ?? ChangeCell()
        cell.identifier = id
        let hunk = comparison.hunks[row]
        let added = hunk.before_lines == 0
        let removed = hunk.after_lines == 0
        cell.heading.stringValue = "\(row + 1). \(added ? "Added" : removed ? "Removed" : "Modified")"
        cell.changeColour = added ? .systemGreen : (removed ? .systemRed : .systemOrange)
        cell.icon.image = NSImage(systemSymbolName: added ? "plus" : (removed ? "minus" : "arrow.left.arrow.right"), accessibilityDescription: nil)
        cell.detail.stringValue = "L\(hunk.before_line + 1) → L\(hunk.after_line + 1)"
        let count = NSMutableAttributedString(string: "−\(hunk.before_lines)", attributes: [.foregroundColor: NSColor.systemRed])
        count.append(NSAttributedString(string: "   +\(hunk.after_lines)", attributes: [.foregroundColor: NSColor.systemGreen]))
        cell.counts.attributedStringValue = count
        cell.setAccessibilityLabel("Change \(row + 1), original line \(hunk.before_line + 1), modified line \(hunk.after_line + 1), \(hunk.before_lines) removed, \(hunk.after_lines) added")
        return cell
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        let index = table.selectedRow
        guard let comparison, comparison.hunks.indices.contains(index) else { updateNavigation(); return }
        let hunk = comparison.hunks[index]
        syncingScroll = true
        original.jump(to: hunk.before_start, end: hunk.before_end)
        modified.jump(to: hunk.after_start, end: hunk.after_end)
        syncingScroll = false
        updateNavigation()
    }
    func updateNavigation() {
        let count = comparison?.hunks.count ?? 0
        previous?.isEnabled = count > 0
        next?.isEnabled = count > 0
        original.minimap.activeHunk = table.selectedRow
        modified.minimap.activeHunk = table.selectedRow
        position.stringValue = count == 0 ? "No changes" : table.selectedRow >= 0 ? "\(table.selectedRow + 1) of \(count)" : "\(count) changes"
    }
    func navigate(_ direction: Int) {
        guard let comparison, !comparison.hunks.isEmpty else { return }
        let count = comparison.hunks.count
        let index = table.selectedRow < 0 ? (direction > 0 ? 0 : count - 1) : (table.selectedRow + direction + count) % count
        selectChange(index)
    }
    func selectChange(_ index: Int) {
        guard let comparison, comparison.hunks.indices.contains(index) else { return }
        if table.selectedRow == index { tableViewSelectionDidChange(Notification(name: NSTableView.selectionDidChangeNotification)) }
        else { table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false) }
        table.scrollRowToVisible(index)
    }
    @objc func previousChange() { navigate(-1) }
    @objc func nextChange() { navigate(1) }

    // Map the top logical line through the change index, interpolating inside
    // replacements. This keeps unchanged sections together after insertions.
    func linkScroll(from source: EditorPane) {
        guard !updating, !syncingScroll, toggles.count >= 6, toggles[5].state == .on, let comparison else { return }
        let target = source.original ? modified : original
        guard source.text.textStorage!.length > 0, target.text.textStorage!.length > 0 else { return }
        let sourceLines = comparison.lines(source.original)
        let targetLines = comparison.lines(!source.original)
        guard !sourceLines.isEmpty, !targetLines.isEmpty else { return }
        let character = source.topCharacter()
        let line = max(0, lowerBound(sourceLines) { $0 <= character } - 1)
        var targetLine = mapLine(line, fromOriginal: source.original, comparison: comparison)
        targetLine = max(0, min(targetLines.count - 1, targetLine))
        let glyph = source.layout.glyphIndexForCharacter(at: min(character, max(0, source.text.textStorage!.length - 1)))
        let rect = source.layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let fraction = source.scroll.contentView.bounds.minY - rect.minY - source.text.textContainerOrigin.y
        syncingScroll = true
        target.scrollToCharacter(targetLines[targetLine], fraction: fraction, horizontal: source.scroll.contentView.bounds.minX)
        syncingScroll = false
    }
    func mapLine(_ line: Int, fromOriginal: Bool, comparison: Comparison) -> Int {
        var targetLine = line
        let hunkIndex = lowerBound(comparison.hunks) {
            (fromOriginal ? $0.before_line : $0.after_line) <= line
        } - 1
        if hunkIndex >= 0 {
            let h = comparison.hunks[hunkIndex]
            let start = fromOriginal ? h.before_line : h.after_line
            let other = fromOriginal ? h.after_line : h.before_line
            let sourceLines = comparison.lines(fromOriginal)
            let otherLines = comparison.lines(!fromOriginal)
            let sourceEnd = fromOriginal ? h.before_end : h.after_end
            let otherEnd = fromOriginal ? h.after_end : h.before_end
            // Physical line spans include ignored blank lines, unlike the
            // summary's comparison-token counts.
            let count = max(0, lowerBound(sourceLines) { $0 < sourceEnd } - start)
            let otherCount = max(0, lowerBound(otherLines) { $0 < otherEnd } - other)
            targetLine = line < start + count && count > 0
                ? other + (line - start) * otherCount / count
                : line + other + otherCount - start - count
        }
        return targetLine
    }
    @objc func foldBlocks() {
        syncingScroll = true
        original.fold(); modified.fold()
        syncingScroll = false
        status.stringValue = "Blocks folded · Editing or change navigation unfolds the text"
    }
    @objc func unfoldBlocks() { original.unfold(); modified.unfold() }
    @objc func toggleCurrentFold() {
        guard let text = window.firstResponder as? CodeTextView,
              let pane = text.delegate as? EditorPane,
              let comparison = pane.comparison else { return }
        let lines = comparison.lines(pane.original)
        let line = max(0, lowerBound(lines) { $0 <= text.selectedRange().location } - 1)
        if let folded = pane.toggleFold(onLine: line) { pane.foldToggled?(pane, line, folded) }
    }

    @objc func loadSample() {
        confirmReplacement {
            self.originalURL = nil; self.modifiedURL = nil
            self.originalEncoding = .utf8; self.modifiedEncoding = .utf8
            self.original.title.stringValue = "Original text"; self.modified.title.stringValue = "Modified text"
            self.replaceBoth(sampleBefore, sampleAfter)
        }
    }
    @objc func clear() {
        confirmReplacement {
            self.replaceBoth("", "")
            self.window.makeFirstResponder(self.original.text)
        }
    }
    @objc func swapSides() {
        let before = original.text.string
        let after = modified.text.string
        swap(&originalURL, &modifiedURL)
        swap(&originalEncoding, &modifiedEncoding)
        original.title.stringValue = originalURL?.lastPathComponent ?? "Original text"
        modified.title.stringValue = modifiedURL?.lastPathComponent ?? "Modified text"
        replaceBoth(after, before)
    }
    func replaceBoth(_ before: String, _ after: String) {
        updating = true
        original.replace(before); modified.replace(after)
        updating = false
        originalDirty = true; modifiedDirty = true
        window.isDocumentEdited = true
        scheduleComparison(immediate: true)
    }
    func confirmReplacement(_ action: @escaping () -> Void) {
        guard originalDirty || modifiedDirty else { action(); return }
        let alert = NSAlert()
        alert.messageText = "Replace the current comparison?"
        alert.informativeText = "Unsaved edits in either editor will be replaced. You can save each side from the File menu."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Replace")
        alert.beginSheetModal(for: window) { if $0 == .alertSecondButtonReturn { action() } }
    }
    @objc func openOriginal() { open(original: true) }
    @objc func openModified() { open(original: false) }
    func open(original: Bool) {
        let panel = NSOpenPanel()
        panel.title = original ? "Open original" : "Open modified"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK, let url = panel.url { self?.read(url, original: original) }
        }
    }
    func read(_ url: URL, original isOriginal: Bool) {
        let dirty = isOriginal ? originalDirty : modifiedDirty
        if dirty {
            let alert = NSAlert()
            alert.messageText = "Replace unsaved \(isOriginal ? "original" : "modified") text?"
            alert.addButton(withTitle: "Cancel"); alert.addButton(withTitle: "Open")
            alert.beginSheetModal(for: window) { [weak self] response in
                if response == .alertSecondButtonReturn { self?.readConfirmed(url, original: isOriginal) }
            }
        } else { readConfirmed(url, original: isOriginal) }
    }
    func readConfirmed(_ url: URL, original isOriginal: Bool) {
        let revision = isOriginal ? originalRevision : modifiedRevision
        status.stringValue = "Opening \(url.lastPathComponent)…"
        fileWorker.async { [weak self] in
            do {
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                var encoding = String.Encoding.utf8
                let value: String
                if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]), let decoded = String(data: data, encoding: .utf16) {
                    value = decoded; encoding = .utf16
                } else if let decoded = String(data: data, encoding: .utf8), !data.contains(0) {
                    value = decoded
                } else {
                    throw NSError(domain: "Diffr", code: 1, userInfo: [NSLocalizedDescriptionKey: "Choose a UTF-8 or UTF-16 text file. Binary files cannot be compared."])
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    guard revision == (isOriginal ? self.originalRevision : self.modifiedRevision) else {
                        self.status.stringValue = "Opening cancelled because the editor changed."
                        return
                    }
                    self.updating = true
                    let pane = isOriginal ? self.original : self.modified
                    pane.replace(value)
                    pane.title.stringValue = url.lastPathComponent
                    pane.title.toolTip = url.path
                    if isOriginal { self.originalURL = url; self.originalDirty = false; self.originalEncoding = encoding }
                    else { self.modifiedURL = url; self.modifiedDirty = false; self.modifiedEncoding = encoding }
                    self.window.isDocumentEdited = self.originalDirty || self.modifiedDirty
                    self.updating = false
                    self.scheduleComparison(immediate: true)
                }
            } catch {
                DispatchQueue.main.async { [weak self] in self?.showError(error) }
            }
        }
    }
    @objc func saveOriginal() { save(original: true) }
    @objc func saveModified() { save(original: false) }
    func save(original isOriginal: Bool) {
        let panel = NSSavePanel()
        panel.title = isOriginal ? "Save original" : "Save modified"
        let url = isOriginal ? originalURL : modifiedURL
        panel.nameFieldStringValue = url?.lastPathComponent ?? (isOriginal ? "original.txt" : "modified.txt")
        panel.directoryURL = url?.deletingLastPathComponent()
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let self, let url = panel.url else { return }
            let pane = isOriginal ? self.original : self.modified
            let value = pane.text.string
            let encoding = isOriginal ? self.originalEncoding : self.modifiedEncoding
            let revision = isOriginal ? self.originalRevision : self.modifiedRevision
            self.fileWorker.async { [weak self] in
                do {
                    try value.write(to: url, atomically: true, encoding: encoding)
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        if isOriginal { self.originalURL = url; if revision == self.originalRevision { self.originalDirty = false } }
                        else { self.modifiedURL = url; if revision == self.modifiedRevision { self.modifiedDirty = false } }
                        pane.title.stringValue = url.lastPathComponent
                        self.window.isDocumentEdited = self.originalDirty || self.modifiedDirty
                        self.status.stringValue = "Saved \(url.lastPathComponent)"
                    }
                } catch { DispatchQueue.main.async { [weak self] in self?.showError(error) } }
            }
        }
    }
    func showError(_ error: Error) { NSAlert(error: error).beginSheetModal(for: window) }

    func makeMenus() {
        let main = NSMenu()
        let app = NSMenu(title: "Diffr")
        add(app, "About Diffr", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), "", target: NSApp)
        app.addItem(.separator())
        add(app, "Hide Diffr", #selector(NSApplication.hide(_:)), "h", target: NSApp)
        app.addItem(.separator())
        add(app, "Quit Diffr", #selector(NSApplication.terminate(_:)), "q", target: NSApp)
        let file = NSMenu(title: "File")
        add(file, "Open Original…", #selector(openOriginal), "o")
        add(file, "Open Modified…", #selector(openModified), "o", modifiers: [.command, .shift])
        file.addItem(.separator())
        add(file, "Save Original As…", #selector(saveOriginal), "s")
        add(file, "Save Modified As…", #selector(saveModified), "s", modifiers: [.command, .shift])
        file.addItem(.separator())
        add(file, "Close Window", #selector(NSWindow.performClose(_:)), "w", target: nil)
        let edit = NSMenu(title: "Edit")
        add(edit, "Undo", Selector(("undo:")), "z", target: nil)
        add(edit, "Redo", Selector(("redo:")), "z", modifiers: [.command, .shift], target: nil)
        edit.addItem(.separator())
        add(edit, "Cut", #selector(NSText.cut(_:)), "x", target: nil)
        add(edit, "Copy", #selector(NSText.copy(_:)), "c", target: nil)
        add(edit, "Paste", #selector(NSText.paste(_:)), "v", target: nil)
        add(edit, "Select All", #selector(NSText.selectAll(_:)), "a", target: nil)
        edit.addItem(.separator())
        let find = add(edit, "Find…", #selector(NSTextView.performFindPanelAction(_:)), "f", target: nil)
        find.tag = NSTextFinder.Action.showFindInterface.rawValue
        let findNext = add(edit, "Find Next", #selector(NSTextView.performFindPanelAction(_:)), "g", target: nil)
        findNext.tag = NSTextFinder.Action.nextMatch.rawValue
        let findPrevious = add(edit, "Find Previous", #selector(NSTextView.performFindPanelAction(_:)), "g", modifiers: [.command, .shift], target: nil)
        findPrevious.tag = NSTextFinder.Action.previousMatch.rawValue
        let compare = NSMenu(title: "Comparison")
        add(compare, "Next Change", #selector(nextChange), String(UnicodeScalar(NSDownArrowFunctionKey)!), modifiers: [.control, .option])
        add(compare, "Previous Change", #selector(previousChange), String(UnicodeScalar(NSUpArrowFunctionKey)!), modifiers: [.control, .option])
        compare.addItem(.separator())
        add(compare, "Swap Sides", #selector(swapSides), "s", modifiers: [.control, .command])
        add(compare, "Load Sample", #selector(loadSample), "")
        add(compare, "Clear", #selector(clear), "")
        compare.addItem(.separator())
        add(compare, "Toggle Fold at Current Line", #selector(toggleCurrentFold), "l", modifiers: [.option, .command])
        add(compare, "Fold Blocks", #selector(foldBlocks), "[", modifiers: [.option, .command])
        add(compare, "Unfold Blocks", #selector(unfoldBlocks), "]", modifiers: [.option, .command])
        let viewMenu = NSMenu(title: "View")
        let appearance = NSMenuItem(title: "Appearance", action: nil, keyEquivalent: "")
        appearance.submenu = makeAppearanceMenu()
        viewMenu.addItem(appearance)
        viewMenu.addItem(.separator())
        add(viewMenu, "Toggle Sidebar", #selector(toggleSidebar), "s", modifiers: [.control, .option, .command])
        add(viewMenu, "Comparison Options…", #selector(showOptions), ",")
        let windowMenu = NSMenu(title: "Window")
        add(windowMenu, "Minimise", #selector(NSWindow.performMiniaturize(_:)), "m", target: nil)
        add(windowMenu, "Zoom", #selector(NSWindow.performZoom(_:)), "", target: nil)
        for menu in [app, file, edit, viewMenu, compare, windowMenu] {
            let item = NSMenuItem(); item.submenu = menu; main.addItem(item)
        }
        NSApp.mainMenu = main
        NSApp.windowsMenu = windowMenu
    }
    @discardableResult
    func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String,
             modifiers: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        // App actions live on the delegate; standard actions use the responder chain.
        let delegateActions: Set<String> = ["openOriginal", "openModified", "saveOriginal", "saveModified", "nextChange", "previousChange", "swapSides", "loadSample", "clear", "foldBlocks", "unfoldBlocks", "toggleCurrentFold", "toggleSidebar", "showOptions"]
        item.target = delegateActions.contains(NSStringFromSelector(action)) ? self : target
        menu.addItem(item)
        return item
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard originalDirty || modifiedDirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Close without saving your edits?"
        alert.informativeText = "Save each side from the File menu to keep your work."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Close Without Saving")
        return alert.runModal() == .alertSecondButtonReturn
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if window.isVisible && !windowShouldClose(window) { return .terminateCancel }
        return .terminateNow
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
