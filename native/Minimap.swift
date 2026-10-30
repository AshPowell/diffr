import AppKit

struct MinimapGeometry {
    let content: NSRect
    let lineCount: Int
    var lineHeight: CGFloat { content.height / CGFloat(lineCount) }

    init(bounds: NSRect, lineCount: Int) {
        self.lineCount = max(1, lineCount)
        content = NSRect(x: 5, y: 8, width: max(1, bounds.width - 14),
                         height: max(1, min(bounds.height - 16, CGFloat(self.lineCount) * 2)))
    }
    func line(at y: CGFloat) -> Int {
        min(lineCount - 1, max(0, Int(((y - content.minY) / lineHeight).rounded(.down))))
    }
    func rect(for range: Range<Int>, minimumHeight: CGFloat = 2) -> NSRect {
        let start = min(lineCount - 1, max(0, range.lowerBound))
        let end = min(lineCount, max(start + 1, range.upperBound))
        let height = min(content.height, max(minimumHeight, CGFloat(end - start) * lineHeight))
        return NSRect(x: content.minX, y: min(content.maxY - height, content.minY + CGFloat(start) * lineHeight),
                      width: content.width, height: height)
    }
}

extension DiffrHunk {
    func minimapLines(original: Bool, comparison: Comparison) -> Range<Int> {
        let lines = comparison.lines(original)
        let start = min(max(0, lines.count - 1), original ? before_line : after_line)
        let endOffset = original ? before_end : after_end
        let end = lowerBound(lines) { $0 < endOffset }
        return start..<max(start + 1, end)
    }
    var minimapKind: UInt8 {
        before_lines == 0 ? 1 : after_lines == 0 ? 2 : 4
    }
}

private final class MinimapJob: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    func cancel() { lock.lock(); stopped = true; lock.unlock() }
    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }; return stopped
    }
}

// Rasterisation is bounded by the minimap's pixel rows, not the document's
// line count. The Rust result supplies a 64-bit code silhouette for each line.
private enum MinimapRaster {
    static func render(comparison: Comparison, original: Bool, size: NSSize, scale: CGFloat,
                       colours: [CGColor], job: MinimapJob) -> CGImage? {
        let width = max(1, Int(ceil(size.width * scale)))
        let height = max(1, Int(ceil(min(4096, size.height) * scale)))
        guard !job.isCancelled, let context = CGContext(data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: CGFloat(width) / size.width, y: CGFloat(height) / size.height)
        context.setFillColor(colours[0])
        context.fill(NSRect(origin: .zero, size: size))
        let preview = comparison.preview(original)
        let geometry = MinimapGeometry(bounds: NSRect(origin: .zero, size: size), lineCount: preview.count)
        let rows = max(1, min(2048, min(geometry.lineCount, Int(ceil(geometry.content.height * scale)))))
        let rowHeight = geometry.content.height / CGFloat(rows)
        var kinds = [UInt8](repeating: 0, count: rows)
        for (index, hunk) in comparison.hunks.enumerated() {
            if index % 256 == 0 && job.isCancelled { return nil }
            let range = hunk.minimapLines(original: original, comparison: comparison)
            let first = min(rows - 1, range.lowerBound * rows / geometry.lineCount)
            let last = min(rows, max(first + 1, (range.upperBound * rows + geometry.lineCount - 1) / geometry.lineCount))
            for row in first..<last { kinds[row] |= hunk.minimapKind }
        }
        func fill(_ rect: NSRect, colour: CGColor) {
            context.setFillColor(colour)
            context.fill(NSRect(x: rect.minX, y: size.height - rect.maxY, width: rect.width, height: rect.height))
        }
        for row in 0..<rows {
            if row % 64 == 0 && job.isCancelled { return nil }
            let flag = kinds[row]
            let kind = flag == 1 ? 1 : flag == 2 ? 2 : flag == 0 ? 0 : 3
            let y = geometry.content.minY + CGFloat(row) * rowHeight
            if kind > 0 {
                fill(NSRect(x: geometry.content.minX, y: y, width: geometry.content.width, height: rowHeight), colour: colours[kind + 4])
                fill(NSRect(x: size.width - 5, y: y, width: 3, height: max(rowHeight, 1 / scale)), colour: colours[kind + 1])
            }
            guard !preview.isEmpty else { continue }
            let start = row * preview.count / rows
            let end = max(start + 1, (row + 1) * preview.count / rows)
            var mask: UInt64 = 0
            for sample in 0..<min(4, end - start) {
                mask |= preview[min(preview.count - 1, start + sample * (end - start) / min(4, end - start))]
            }
            var column = 0
            while column < 64 {
                if mask & (UInt64(1) << column) == 0 { column += 1; continue }
                let first = column
                repeat { column += 1 } while column < 64 && mask & (UInt64(1) << column) != 0
                let cellWidth = geometry.content.width / 64
                fill(NSRect(x: geometry.content.minX + CGFloat(first) * cellWidth, y: y,
                            width: max(0.4, CGFloat(column - first) * cellWidth - 0.25),
                            height: min(rowHeight, max(0.5, rowHeight - 0.5))),
                     colour: kind == 0 ? colours[1] : colours[kind + 1])
            }
        }
        return job.isCancelled ? nil : context.makeImage()
    }
}

final class MinimapView: NSView {
    weak var pane: EditorPane?
    var selectedChange: ((Int) -> Void)?
    var activeHunk = -1 { didSet { needsDisplay = true } }
    private var image: NSImage?
    private var job: MinimapJob?
    private var pending: DispatchWorkItem?
    private var generation = 0
    private var lastSize = NSSize.zero
    private var grabOffset: CGFloat = 0
    private var dragging = false
    private var hovering = false
    private var tracking: NSTrackingArea?
    private var accessibilityText = ""
    private static let renderer = DispatchQueue(label: "uk.co.diffr.minimap", qos: .userInitiated)
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    var geometry: MinimapGeometry {
        let count = pane.map { $0.comparison?.lines($0.original).count ?? 0 } ?? 0
        return MinimapGeometry(bounds: bounds, lineCount: count)
    }

    init() {
        super.init(frame: .zero)
        clipsToBounds = true
        toolTip = "Click a change to jump. Drag the shaded viewport to scroll."
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityCustomActions([
            NSAccessibilityCustomAction(name: "Next change", handler: { [weak self] in self?.navigateChange(1) ?? false }),
            NSAccessibilityCustomAction(name: "Previous change", handler: { [weak self] in self?.navigateChange(-1) ?? false })
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { pending?.cancel(); job?.cancel() }

    override func layout() {
        super.layout()
        if bounds.size != lastSize {
            lastSize = bounds.size
            scheduleImage()
        }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        image = nil
        scheduleImage()
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        tracking = area
        addTrackingArea(area)
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
    override func scrollWheel(with event: NSEvent) { pane?.scroll.scrollWheel(with: event) }

    func comparisonChanged() {
        image = nil
        activeHunk = -1
        scheduleImage()
        viewportChanged()
    }
    func viewportChanged() {
        needsDisplay = true
        guard let pane else { return }
        let range = pane.visibleLineRange()
        let value = "Lines \(range.lowerBound + 1) to \(range.upperBound)"
        if accessibilityText != value {
            accessibilityText = value
            setAccessibilityValue(value)
        }
    }
    private func scheduleImage() {
        generation += 1
        pending?.cancel()
        job?.cancel()
        needsDisplay = true
        guard !isHidden, bounds.width > 0, bounds.height > 0, let pane, let comparison = pane.comparison else { return }
        let current = generation
        let original = pane.original
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.generation == current else { return }
            let size = self.bounds.size
            let scale = self.window?.backingScaleFactor ?? 2
            var colours: [CGColor] = []
            self.effectiveAppearance.performAsCurrentDrawingAppearance {
                let semantic: [NSColor] = [.textBackgroundColor, NSColor.labelColor.withAlphaComponent(0.32),
                    .systemGreen, .systemRed, .systemOrange,
                    NSColor.systemGreen.withAlphaComponent(0.15), NSColor.systemRed.withAlphaComponent(0.15),
                    NSColor.systemOrange.withAlphaComponent(0.15)]
                colours = semantic.map { $0.usingColorSpace(.deviceRGB)!.cgColor }
            }
            let job = MinimapJob()
            self.job = job
            Self.renderer.async { [weak self] in
                let raster = MinimapRaster.render(comparison: comparison, original: original, size: size,
                                                 scale: scale, colours: colours, job: job)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == current, let raster else { return }
                    self.image = NSImage(cgImage: raster, size: size)
                    self.needsDisplay = true
                }
            }
        }
        pending = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04, execute: task)
    }
    var viewportRect: NSRect {
        guard let pane, pane.comparison != nil else { return .zero }
        return geometry.rect(for: pane.visibleLineRange(), minimumHeight: 12)
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        image?.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSColor.separatorColor.withAlphaComponent(0.35).setFill()
        NSRect(x: 0, y: 0, width: 1, height: bounds.height).fill()
        guard let pane, let comparison = pane.comparison else { return }
        if comparison.hunks.indices.contains(activeHunk) {
            let hunk = comparison.hunks[activeHunk]
            let rect = geometry.rect(for: hunk.minimapLines(original: pane.original, comparison: comparison))
            NSColor.controlAccentColor.withAlphaComponent(0.65).setStroke()
            NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0)).stroke()
        }
        let slider = NSBezierPath(roundedRect: viewportRect.insetBy(dx: -1, dy: 0), xRadius: 2, yRadius: 2)
        NSColor.controlAccentColor.withAlphaComponent(hovering || dragging ? 0.15 : 0.07).setFill()
        slider.fill()
        NSColor.controlAccentColor.withAlphaComponent(hovering || dragging ? 0.65 : 0.35).setStroke()
        slider.stroke()
    }
    func hunk(at y: CGFloat) -> Int? {
        guard let pane, let comparison = pane.comparison, !comparison.hunks.isEmpty else { return nil }
        let line = geometry.line(at: y)
        let candidate = lowerBound(comparison.hunks) { (pane.original ? $0.before_line : $0.after_line) <= line } - 1
        var nearest: (Int, CGFloat)?
        for index in max(0, candidate - 1)...min(comparison.hunks.count - 1, candidate + 2) {
            let rect = geometry.rect(for: comparison.hunks[index].minimapLines(original: pane.original, comparison: comparison))
            let distance = max(0, max(rect.minY - y, y - rect.maxY))
            if distance <= 3 && (nearest == nil || distance < nearest!.1) { nearest = (index, distance) }
        }
        return nearest?.0
    }
    func beginNavigation(at point: NSPoint) {
        guard let pane, pane.comparison != nil else { return }
        window?.makeFirstResponder(self)
        dragging = true
        if let index = hunk(at: point.y), let comparison = pane.comparison {
            if let selectedChange { selectedChange(index) }
            else { pane.scrollMinimap(to: comparison.hunks[index].minimapLines(original: pane.original, comparison: comparison).lowerBound) }
            grabOffset = viewportRect.height / 2
        } else if viewportRect.contains(point) {
            grabOffset = point.y - viewportRect.minY
        } else {
            grabOffset = viewportRect.height / 2
            dragNavigation(to: point)
        }
        needsDisplay = true
    }
    func dragNavigation(to point: NSPoint) {
        guard dragging else { return }
        pane?.scrollMinimap(to: geometry.line(at: point.y - grabOffset))
        viewportChanged()
    }
    func endNavigation() { dragging = false; needsDisplay = true }
    override func mouseDown(with event: NSEvent) { beginNavigation(at: convert(event.locationInWindow, from: nil)) }
    override func mouseDragged(with event: NSEvent) { dragNavigation(to: convert(event.locationInWindow, from: nil)) }
    override func mouseUp(with event: NSEvent) { endNavigation() }
    @discardableResult
    private func navigateChange(_ direction: Int) -> Bool {
        guard let pane, let comparison = pane.comparison, !comparison.hunks.isEmpty else { return false }
        let line = pane.visibleLineRange().lowerBound
        let count = comparison.hunks.count
        let boundary = lowerBound(comparison.hunks) {
            let start = pane.original ? $0.before_line : $0.after_line
            return direction > 0 ? start <= line : start < line
        }
        let index = direction > 0 ? boundary % count : (boundary - 1 + count) % count
        if let selectedChange { selectedChange(index) }
        else { pane.scrollMinimap(to: comparison.hunks[index].minimapLines(original: pane.original, comparison: comparison).lowerBound) }
        return true
    }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 125: navigateChange(1)
        case 126: navigateChange(-1)
        case 115: pane?.scrollMinimap(to: 0)
        case 119: pane?.scrollMinimap(to: geometry.lineCount - 1)
        default: super.keyDown(with: event)
        }
    }
}
