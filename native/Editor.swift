import AppKit
import CoreText

// Opaque, appearance-aware colours keep both levels of diff emphasis readable.
enum DiffPalette {
    static func colour(_ light: UInt32, _ dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255,
                           green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        }
    }
    static func line(_ original: Bool) -> NSColor {
        original ? colour(0xffebe9, 0x35191e) : colour(0xe6ffec, 0x142d20)
    }
    static func emphasis(_ original: Bool) -> NSColor {
        original ? colour(0xffc1c0, 0x9e2936) : colour(0xabf2bc, 0x216e39)
    }
    static func text(_ original: Bool) -> NSColor {
        original ? colour(0x67060c, 0xfff1f0) : colour(0x0a3622, 0xeffff3)
    }
    static let syntax: [NSColor] = [
        .textColor, .secondaryLabelColor, colour(0x0a3069, 0xa5d6ff),
        colour(0x0550ae, 0x79c0ff), colour(0xcf222e, 0xff7b72),
        colour(0x8250df, 0xd2a8ff), colour(0x116329, 0x7ee787), colour(0x953800, 0xffa657)
    ]
}

// Native boxes resolve their semantic colours when the appearance changes.
final class SurfaceBox: NSBox {
    var surfaceColour: NSColor = .controlBackgroundColor { didSet { refreshSurface() } }
    var surfaceOpacity: CGFloat = 1 { didSet { refreshSurface() } }

    init() {
        super.init(frame: .zero)
        boxType = .custom
        titlePosition = .noTitle
        borderWidth = 1
        cornerRadius = 12
        contentViewMargins = .zero
        refreshSurface()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshSurface()
    }
    private func refreshSurface() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            fillColor = (surfaceColour.usingColorSpace(.deviceRGB) ?? surfaceColour).withAlphaComponent(surfaceOpacity)
            borderColor = NSColor.separatorColor.withAlphaComponent(0.45)
        }
    }
}

final class CodeTextView: NSTextView {
    var openFile: ((URL) -> Void)?
    var unfoldBeforeEdit: (() -> Void)?
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) {
            return .copy
        }
        return super.draggingEntered(sender)
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let url = urls.first {
            openFile?(url)
            return true
        }
        return super.performDragOperation(sender)
    }
    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        unfoldBeforeEdit?()
        return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        (delegate as? EditorPane)?.refreshColours()
    }
}

// Folding changes glyph generation only. The backing string, clipboard, saving
// and Rust offsets always contain the complete document. Editing unfolds first.
final class CodeLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
    var folded: [NSRange] = []
    weak var pane: EditorPane?
    override init() { super.init(); delegate = self; allowsNonContiguousLayout = true }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        if let pane, let comparison = pane.comparison {
            let hunks = comparison.hunks
            // Paint complete visual rows, including wrapped fragments and the
            // empty space after the text. Native selection draws above this.
            enumerateLineFragments(forGlyphRange: glyphsToShow) { rect, _, _, glyphs, _ in
                let chars = self.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
                let index = lowerBound(hunks) { (pane.original ? $0.before_end : $0.after_end) <= chars.location }
                guard index < hunks.count else { return }
                let hunk = hunks[index]
                let start = pane.original ? hunk.before_start : hunk.after_start
                let end = pane.original ? hunk.before_end : hunk.after_end
                guard start < end, start < NSMaxRange(chars), end > chars.location else { return }
                DiffPalette.line(pane.original).setFill()
                NSRect(x: pane.text.visibleRect.minX, y: rect.minY + origin.y,
                       width: pane.text.visibleRect.width, height: rect.height).fill()
            }
        }
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
    }
    func layoutManager(_ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
                       characterIndexes indexes: UnsafePointer<Int>, font: NSFont,
                       forGlyphRange glyphRange: NSRange) -> Int {
        guard !folded.isEmpty else { return 0 }
        var outputGlyphs = Array(UnsafeBufferPointer(start: glyphs, count: glyphRange.length))
        var properties = Array(UnsafeBufferPointer(start: props, count: glyphRange.length))
        var character: UniChar = 0x2026
        var ellipsis: CGGlyph = 0
        CTFontGetGlyphsForCharacters(font as CTFont, &character, &ellipsis, 1)
        var fold = folded.partitioningIndex { NSMaxRange($0) > indexes[0] }
        for i in 0..<glyphRange.length {
            let character = indexes[i]
            while fold < folded.count && NSMaxRange(folded[fold]) <= character { fold += 1 }
            if fold < folded.count && NSLocationInRange(character, folded[fold]) {
                properties[i] = .null
                if character == folded[fold].location && (i == 0 || indexes[i - 1] != character) {
                    outputGlyphs[i] = ellipsis
                    properties[i] = []
                }
            }
        }
        outputGlyphs.withUnsafeBufferPointer { output in
            properties.withUnsafeBufferPointer {
                setGlyphs(output.baseAddress!, properties: $0.baseAddress!, characterIndexes: indexes, font: font, forGlyphRange: glyphRange)
            }
        }
        return glyphRange.length
    }
    func setFolds(_ ranges: [NSRange]) {
        folded = ranges
        if let storage = textStorage {
            invalidateGlyphs(forCharacterRange: NSRange(location: 0, length: storage.length), changeInLength: 0, actualCharacterRange: nil)
        }
    }
}

extension Array {
    func partitioningIndex(_ predicate: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let mid = (low + high) / 2
            if predicate(self[mid]) { high = mid } else { low = mid + 1 }
        }
        return low
    }
}

final class LineRuler: NSRulerView {
    private struct VisibleLine {
        let index: Int
        let rect: NSRect
    }
    weak var pane: EditorPane?
    private(set) var foldButtons: [Int: NSButton] = [:]
    private var controlsQueued = false
    private let numberFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)

    init(_ scroll: NSScrollView, pane: EditorPane) {
        self.pane = pane
        super.init(scrollView: scroll, orientation: .verticalRuler)
        ruleThickness = 64
        reservedThicknessForMarkers = 0
        reservedThicknessForAccessoryView = 0
        clipsToBounds = true
        clientView = pane.text
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        scheduleFoldControls()
    }
    func updateWidth(lineCount: Int) {
        let label = String(max(1, lineCount)) as NSString
        let width = max(64, ceil(label.size(withAttributes: [.font: numberFont]).width) + 40)
        if ruleThickness != width { ruleThickness = width }
    }
    private func visibleLines() -> [VisibleLine] {
        guard let pane, let comparison = pane.comparison, let container = pane.text.textContainer,
              bounds.height > 0 else { return [] }
        let layout = pane.layout
        let origin = pane.text.textContainerOrigin
        let viewport = pane.text.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphs = layout.glyphRange(forBoundingRect: viewport, in: container)
        let lines = comparison.lines(pane.original)
        guard !lines.isEmpty else { return [] }
        let chars = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        var index = max(0, lowerBound(lines) { $0 <= chars.location } - 1)
        var result: [VisibleLine] = []
        while index < lines.count && lines[index] <= NSMaxRange(chars) {
            defer { index += 1 }
            let position = lines[index]
            let foldIndex = pane.layout.folded.partitioningIndex { NSMaxRange($0) > position }
            if foldIndex < pane.layout.folded.count {
                let folded = pane.layout.folded[foldIndex]
                if position > folded.location && position < NSMaxRange(folded) {
                    index = max(index, lowerBound(lines) { $0 < NSMaxRange(folded) } - 1)
                    continue
                }
            }
            let fragment: NSRect
            if position < pane.text.textStorage!.length {
                let glyph = layout.glyphIndexForCharacter(at: position)
                fragment = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            } else { fragment = layout.extraLineFragmentRect }
            let documentRect = NSRect(x: origin.x, y: fragment.minY + origin.y,
                                      width: 1, height: fragment.height)
            let converted = convert(documentRect, from: pane.text)
            let row = NSRect(x: bounds.minX, y: converted.minY, width: bounds.width, height: converted.height)
            if row.height > 0 && row.intersects(bounds.intersection(visibleRect)) {
                result.append(VisibleLine(index: index, rect: row))
            }
        }
        return result
    }
    override func drawHashMarksAndLabels(in rect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: bounds.intersection(visibleRect)).addClip()
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        guard let pane, let comparison = pane.comparison else { return }
        let lines = comparison.lines(pane.original)
        let attributes: [NSAttributedString.Key: Any] = [.font: numberFont, .foregroundColor: NSColor.secondaryLabelColor]
        for row in visibleLines() {
            let position = lines[row.index]
            let hunks = comparison.hunks
            let change = lowerBound(hunks) { (pane.original ? $0.before_end : $0.after_end) <= position }
            if change < hunks.count {
                let hunk = hunks[change]
                let start = pane.original ? hunk.before_start : hunk.after_start
                let end = pane.original ? hunk.before_end : hunk.after_end
                let nextLine = row.index + 1 < lines.count ? lines[row.index + 1] : pane.text.textStorage!.length
                if start < nextLine && end > position {
                    var background = row.rect
                    if nextLine > position {
                        let lastGlyph = pane.layout.glyphIndexForCharacter(at: nextLine - 1)
                        let lastFragment = pane.layout.lineFragmentRect(forGlyphAt: lastGlyph, effectiveRange: nil)
                        let lastRect = convert(lastFragment.offsetBy(dx: pane.text.textContainerOrigin.x,
                                                                    dy: pane.text.textContainerOrigin.y), from: pane.text)
                        background.size.height = max(background.height, lastRect.maxY - background.minY)
                    }
                    DiffPalette.line(pane.original).setFill()
                    background.fill()
                    let marker = (pane.original ? "−" : "+") as NSString
                    marker.draw(at: NSPoint(x: 7, y: row.rect.midY - numberFont.boundingRectForFont.height / 2),
                                withAttributes: [.font: numberFont, .foregroundColor: DiffPalette.text(pane.original)])
                    (pane.original ? NSColor.systemRed : .systemGreen).setFill()
                    NSRect(x: bounds.maxX - 3, y: background.minY, width: 2, height: background.height).fill()
                }
            }
            let label = "\(row.index + 1)" as NSString
            let size = label.size(withAttributes: attributes)
            label.draw(at: NSPoint(x: bounds.maxX - 30 - size.width,
                                   y: row.rect.midY - size.height / 2), withAttributes: attributes)
        }
        NSColor.separatorColor.withAlphaComponent(0.35).setFill()
        NSRect(x: bounds.maxX - 1, y: bounds.minY, width: 1, height: bounds.height).fill()
    }
    func scheduleFoldControls() {
        guard !controlsQueued else { return }
        controlsQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.controlsQueued = false
            self.updateFoldControls()
        }
    }
    func updateFoldControls() {
        var visibleButtons: Set<Int> = []
        if let pane {
            for row in visibleLines() {
                guard let range = pane.foldRange(onLine: row.index) else { continue }
                let frame = NSRect(x: bounds.maxX - 24, y: row.rect.midY - 10, width: 20, height: 20)
                guard bounds.contains(frame) else { continue }
                let button: NSButton
                if let existing = foldButtons[row.index] { button = existing }
                else {
                    button = NSButton(image: NSImage(), target: self, action: #selector(toggleFold(_:)))
                    button.bezelStyle = .automatic
                    button.isBordered = false
                    button.imagePosition = .imageOnly
                    button.imageScaling = .scaleNone
                    button.contentTintColor = .secondaryLabelColor
                    button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .regular)
                    button.tag = row.index
                    foldButtons[row.index] = button
                    addSubview(button, positioned: .above, relativeTo: nil)
                }
                let folded = pane.isFolded(range.location)
                let title = "\(folded ? "Expand" : "Collapse") block at line \(row.index + 1)"
                button.image = NSImage(systemSymbolName: folded ? "plus.square" : "minus.square", accessibilityDescription: title)
                button.toolTip = title
                button.setAccessibilityLabel(title)
                button.frame = frame
                visibleButtons.insert(row.index)
            }
        }
        for line in Array(foldButtons.keys) where !visibleButtons.contains(line) {
            foldButtons.removeValue(forKey: line)?.removeFromSuperview()
        }
    }
    @objc private func toggleFold(_ sender: NSButton) {
        guard let pane, let folded = pane.toggleFold(onLine: sender.tag) else { return }
        pane.foldToggled?(pane, sender.tag, folded)
        updateFoldControls()
    }
}

final class EditorPane: NSView, NSTextViewDelegate {
    let original: Bool
    let text: CodeTextView
    let layout = CodeLayoutManager()
    let scroll = NSScrollView()
    let minimap = MinimapView()
    private var minimapWidth: NSLayoutConstraint!
    let title = NSTextField(labelWithString: "")
    let meta = NSTextField(labelWithString: "")
    var ruler: LineRuler!
    var comparison: Comparison?
    var changed: (() -> Void)?
    var openRequested: (() -> Void)?
    var saveRequested: (() -> Void)?
    var scrolled: ((EditorPane) -> Void)?
    var foldToggled: ((EditorPane, Int, Bool) -> Void)?
    weak var peer: EditorPane?
    var changeSelected: ((Int) -> Void)? { didSet { minimap.selectedChange = changeSelected } }
    var foldAllRequested: ((Bool) -> Void)?
    var syntaxEnabled = true
    var foldsEnabled = false
    private var lastDecorated = NSRange(location: 0, length: 0)
    private var refreshQueued = false
    private var observer: NSObjectProtocol?

    init(original: Bool) {
        self.original = original
        let storage = NSTextStorage()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(containerSize: NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        text = CodeTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 500), textContainer: container)
        super.init(frame: .zero)
        layout.pane = self
        minimap.pane = self
        minimap.setAccessibilityLabel(original ? "Original change minimap" : "Modified change minimap")
        text.delegate = self
        text.isRichText = false
        text.importsGraphics = false
        text.allowsUndo = true
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isContinuousSpellCheckingEnabled = false
        text.isGrammarCheckingEnabled = false
        text.usesFindBar = true
        text.isIncrementalSearchingEnabled = true
        text.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        text.defaultParagraphStyle = paragraph
        text.typingAttributes[.paragraphStyle] = paragraph
        text.textColor = .textColor
        text.backgroundColor = .textBackgroundColor
        text.drawsBackground = true
        text.insertionPointColor = .controlAccentColor
        text.textContainerInset = NSSize(width: 18, height: 20)
        text.minSize = NSSize(width: 0, height: 0)
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.registerForDraggedTypes([.fileURL])
        text.unfoldBeforeEdit = { [weak self] in self?.unfold() }

        scroll.documentView = text
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.clipsToBounds = true
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor
        scroll.contentView.drawsBackground = true
        scroll.contentView.backgroundColor = .textBackgroundColor
        scroll.contentView.postsBoundsChangedNotifications = true
        ruler = LineRuler(scroll, pane: self)
        scroll.verticalRulerView = ruler
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true

        title.stringValue = original ? "Original text" : "Modified text"
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.lineBreakMode = .byTruncatingMiddle
        meta.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        meta.textColor = .secondaryLabelColor
        let tint: NSColor = original ? .systemRed : .systemGreen
        let document = SurfaceBox()
        document.cornerRadius = 8
        document.borderWidth = 0
        document.surfaceColour = tint
        document.surfaceOpacity = 0.09
        let letter = NSTextField(labelWithString: original ? "A" : "B")
        letter.font = .monospacedSystemFont(ofSize: 12, weight: .semibold)
        letter.textColor = tint
        document.contentView?.addSubview(letter)
        letter.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            document.widthAnchor.constraint(equalToConstant: 30),
            document.heightAnchor.constraint(equalToConstant: 32),
            letter.centerXAnchor.constraint(equalTo: document.contentView!.centerXAnchor),
            letter.centerYAnchor.constraint(equalTo: document.contentView!.centerYAnchor)
        ])
        let role = NSTextField(labelWithString: original ? "ORIGINAL" : "MODIFIED")
        role.font = .systemFont(ofSize: 9, weight: .semibold)
        role.textColor = .secondaryLabelColor
        let labels = NSStackView(views: [role, title])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 4
        labels.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let open = headerButton("folder", label: original ? "Open original…" : "Open modified…", action: #selector(openDocument))
        let save = headerButton("square.and.arrow.down", label: original ? "Save original as…" : "Save modified as…", action: #selector(saveDocument))
        let actions = NSStackView(views: [open, save])
        actions.spacing = 2
        let header = NSView()
        let headerContent = NSStackView(views: [document, labels, NSView(), meta, actions])
        headerContent.spacing = 10
        let rule = NSBox()
        rule.boxType = .separator
        header.addSubview(rule)
        rule.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            rule.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            rule.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            rule.bottomAnchor.constraint(equalTo: header.bottomAnchor)
        ])
        header.addSubview(headerContent)
        headerContent.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)
        addSubview(scroll)
        addSubview(minimap)
        header.translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        minimap.translatesAutoresizingMaskIntoConstraints = false
        minimapWidth = minimap.widthAnchor.constraint(equalToConstant: 60)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor), header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor), header.heightAnchor.constraint(equalToConstant: 72),
            headerContent.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 18),
            headerContent.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -18),
            headerContent.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor), scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: minimap.leadingAnchor), scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            minimap.topAnchor.constraint(equalTo: header.bottomAnchor), minimap.trailingAnchor.constraint(equalTo: trailingAnchor),
            minimap.bottomAnchor.constraint(equalTo: bottomAnchor), minimapWidth
        ])
        observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification,
                                                         object: scroll.contentView, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.queueDecorations()
            self.ruler.needsDisplay = true
            self.minimap.viewportChanged()
            self.scrolled?(self)
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    private func headerButton(_ symbol: String, label: String, action: Selector) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: label)!, target: self, action: action)
        button.isBordered = false
        button.contentTintColor = .secondaryLabelColor
        button.imageScaling = .scaleProportionallyDown
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.widthAnchor.constraint(equalToConstant: 26).isActive = true
        button.heightAnchor.constraint(equalToConstant: 28).isActive = true
        return button
    }
    @objc private func openDocument() { openRequested?() }
    @objc private func saveDocument() { saveRequested?() }

    func textDidChange(_ notification: Notification) {
        invalidateComparison()
        changed?()
    }
    func invalidateComparison() {
        comparison = nil
        minimap.comparisonChanged()
        clearDecorations()
        ruler.updateFoldControls()
        ruler.needsDisplay = true
    }
    func replace(_ value: String) {
        unfold()
        let range = NSRange(location: 0, length: text.textStorage!.length)
        text.insertText(value, replacementRange: range)
        text.setSelectedRange(NSRange(location: 0, length: 0))
        // The vertical ruler occupies the clip view's leading inset.
        let clip = scroll.contentView
        clip.scroll(to: NSPoint(x: -clip.contentInsets.left, y: -clip.contentInsets.top))
        scroll.reflectScrolledClipView(clip)
    }
    func setWrap(_ enabled: Bool) {
        text.isHorizontallyResizable = !enabled
        text.autoresizingMask = enabled ? [.width] : []
        text.textContainer?.widthTracksTextView = enabled
        text.textContainer?.containerSize = NSSize(width: enabled ? max(1, text.bounds.width - 36) : CGFloat.greatestFiniteMagnitude,
                                                  height: CGFloat.greatestFiniteMagnitude)
        if enabled { text.setFrameSize(NSSize(width: scroll.contentSize.width, height: text.frame.height)) }
        scroll.hasHorizontalScroller = !enabled
        queueDecorations()
    }
    func setComparison(_ value: Comparison) {
        unfold()
        comparison = value
        minimap.comparisonChanged()
        let count = value.lines(original).count
        ruler.updateWidth(lineCount: max(value.summary.before_line_count, value.summary.after_line_count))
        meta.stringValue = "\(count.formatted()) lines"
        refreshColours()
    }
    func clearDecorations() {
        guard lastDecorated.length > 0 else { return }
        let range = NSIntersectionRange(lastDecorated, NSRange(location: 0, length: text.textStorage!.length))
        layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
        layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: range)
        lastDecorated = NSRange(location: 0, length: 0)
    }
    func queueDecorations() {
        guard !refreshQueued else { return }
        refreshQueued = true
        DispatchQueue.main.async { [weak self] in
            self?.refreshQueued = false
            self?.decorateVisibleText()
            self?.ruler.scheduleFoldControls()
            self?.minimap.viewportChanged()
        }
    }
    func refreshColours() {
        clearDecorations()
        queueDecorations()
        ruler.needsDisplay = true
    }
    func decorateVisibleText() {
        guard let comparison, let container = text.textContainer, text.textStorage!.length > 0 else { return }
        let origin = text.textContainerOrigin
        let rect = text.visibleRect.insetBy(dx: 0, dy: -100).offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphs = layout.glyphRange(forBoundingRect: rect, in: container)
        let visible = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        clearDecorations()
        lastDecorated = visible
        let syntax = comparison.syntax(original)
        if syntaxEnabled {
            let colours = DiffPalette.syntax
            var index = lowerBound(syntax) { $0.end <= visible.location }
            while index < syntax.count && syntax[index].start < NSMaxRange(visible) {
                let span = syntax[index]
                let range = NSIntersectionRange(span.range, visible)
                layout.addTemporaryAttribute(.foregroundColor, value: colours[min(Int(span.kind), colours.count - 1)], forCharacterRange: range)
                index += 1
            }
        }
        let marks = comparison.marks(original)
        var index = lowerBound(marks) { $0.end <= visible.location }
        while index < marks.count && marks[index].start < NSMaxRange(visible) {
            let range = NSIntersectionRange(marks[index].range, visible)
            layout.addTemporaryAttribute(.backgroundColor,
                                         value: DiffPalette.emphasis(original),
                                         forCharacterRange: range)
            layout.addTemporaryAttribute(.foregroundColor, value: DiffPalette.text(original), forCharacterRange: range)
            index += 1
        }
        text.needsDisplay = true
    }
    func isFolded(_ position: Int) -> Bool {
        let index = layout.folded.partitioningIndex { NSMaxRange($0) > position }
        return index < layout.folded.count && NSLocationInRange(position, layout.folded[index])
    }
    func setMinimapVisible(_ visible: Bool) {
        guard minimap.isHidden == visible else { return }
        minimap.isHidden = !visible
        minimapWidth.constant = visible ? 60 : 0
        minimap.comparisonChanged()
    }
    func visibleLineRange() -> Range<Int> {
        guard let comparison, let container = text.textContainer else { return 0..<1 }
        let lines = comparison.lines(original)
        guard !lines.isEmpty, text.textStorage!.length > 0 else { return 0..<1 }
        let origin = text.textContainerOrigin
        let rect = text.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphs = layout.glyphRange(forBoundingRect: rect, in: container)
        let chars = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let start = max(0, lowerBound(lines) { $0 <= chars.location } - 1)
        let end = min(lines.count, max(start + 1, lowerBound(lines) { $0 < NSMaxRange(chars) }))
        return start..<end
    }
    func scrollMinimap(to line: Int) {
        guard let comparison else { return }
        let lines = comparison.lines(original)
        guard !lines.isEmpty else { return }
        let position = lines[min(lines.count - 1, max(0, line))]
        if isFolded(position) { unfold() }
        text.scrollRangeToVisible(NSRange(location: position, length: 0))
        scrollToCharacter(position, horizontal: scroll.contentView.bounds.minX)
        minimap.viewportChanged()
    }
    func foldRange(onLine line: Int) -> NSRange? {
        guard let comparison else { return nil }
        let lines = comparison.lines(original)
        guard lines.indices.contains(line) else { return nil }
        let end = line + 1 < lines.count ? lines[line + 1] : text.textStorage!.length
        let folds = comparison.folds(original)
        let index = lowerBound(folds) { $0.start < lines[line] }
        return index < folds.count && folds[index].start < end ? folds[index].range : nil
    }
    @discardableResult
    func toggleFold(onLine line: Int, folded desired: Bool? = nil) -> Bool? {
        guard let range = foldRange(onLine: line) else { return nil }
        let currentlyFolded = isFolded(range.location)
        let shouldFold = desired ?? !currentlyFolded
        guard shouldFold != currentlyFolded else { return shouldFold }
        var ranges = layout.folded.filter { NSIntersectionRange($0, range).length == 0 }
        if shouldFold { ranges.append(range); ranges.sort { $0.location < $1.location } }
        foldsEnabled = !ranges.isEmpty
        layout.setFolds(ranges)
        ruler.needsDisplay = true
        queueDecorations()
        return shouldFold
    }
    func fold() {
        guard let comparison else { return }
        var ranges: [NSRange] = []
        for span in comparison.folds(original) {
            if let last = ranges.last, span.start < NSMaxRange(last) { continue }
            ranges.append(span.range)
        }
        guard !ranges.isEmpty else { return }
        foldsEnabled = true
        layout.setFolds(ranges)
        ruler.needsDisplay = true
        queueDecorations()
    }
    func unfold() {
        guard foldsEnabled else { return }
        foldsEnabled = false
        layout.setFolds([])
        ruler?.needsDisplay = true
        queueDecorations()
    }
    func jump(to position: Int, end: Int) {
        unfold()
        let length = text.textStorage!.length
        // A caret keeps navigation cheap even when a replacement spans a whole
        // large file; selecting the entire hunk would force its text layout.
        let range = NSRange(location: min(position, length), length: 0)
        text.setSelectedRange(range)
        text.scrollRangeToVisible(range)
        text.showFindIndicator(for: range)
    }
    func topCharacter() -> Int {
        guard let container = text.textContainer, text.textStorage!.length > 0 else { return 0 }
        let origin = text.textContainerOrigin
        let point = NSPoint(x: 0, y: max(0, scroll.contentView.bounds.minY - origin.y))
        return layout.characterIndex(for: point, in: container, fractionOfDistanceBetweenInsertionPoints: nil)
    }
    func scrollToCharacter(_ position: Int, fraction: CGFloat = 0, horizontal: CGFloat) {
        let length = text.textStorage!.length
        guard length > 0 else { return }
        let glyph = layout.glyphIndexForCharacter(at: min(position, length - 1))
        let rect = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let y = rect.minY + text.textContainerOrigin.y + fraction
        var target = scroll.contentView.bounds
        target.origin = NSPoint(x: horizontal, y: y)
        scroll.contentView.scroll(to: scroll.contentView.constrainBoundsRect(target).origin)
        scroll.reflectScrolledClipView(scroll.contentView)
    }
}
