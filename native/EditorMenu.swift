import AppKit

private final class EditorMenuAction: NSObject {
    let handler: () -> Void
    init(_ handler: @escaping () -> Void) { self.handler = handler }
    @objc func invoke(_ sender: NSMenuItem) { handler() }
}

private extension NSMenu {
    @discardableResult
    func addTool(_ title: String, symbol: String? = nil, enabled: Bool = true,
                 handler: @escaping () -> Void) -> NSMenuItem {
        let action = EditorMenuAction(handler)
        let item = NSMenuItem(title: title, action: #selector(EditorMenuAction.invoke(_:)), keyEquivalent: "")
        item.target = action
        item.representedObject = action
        item.isEnabled = enabled
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        addItem(item)
        return item
    }
}

extension DiffrHunk {
    func textRange(original: Bool) -> NSRange {
        let start = original ? before_start : after_start
        return NSRange(location: start, length: (original ? before_end : after_end) - start)
    }
}

extension EditorPane {
    func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
        diffContextMenu(at: charIndex)
    }

    func change(at position: Int, in comparison: Comparison) -> Int? {
        let lines = comparison.lines(original)
        let line = max(0, lowerBound(lines) { $0 <= position } - 1)
        let candidate = lowerBound(comparison.hunks) { $0.textRange(original: original).location <= position } - 1
        guard candidate >= 0 else { return nil }
        let range = comparison.hunks[candidate].textRange(original: original)
        if range.length == 0 {
            let anchor = original ? comparison.hunks[candidate].before_line : comparison.hunks[candidate].after_line
            return line == min(anchor, max(0, lines.count - 1)) ? candidate : nil
        }
        return NSLocationInRange(position, range) || (position == NSMaxRange(range) && position == text.textStorage!.length)
            ? candidate : nil
    }

    private func foldLine(at position: Int, in comparison: Comparison) -> Int? {
        let lines = comparison.lines(original)
        let line = max(0, lowerBound(lines) { $0 <= position } - 1)
        if foldRange(onLine: line) != nil { return line }
        let folds = comparison.folds(original)
        let index = lowerBound(folds) { $0.start <= position } - 1
        guard index >= 0 else { return nil }
        for index in stride(from: index, through: 0, by: -1) where position < folds[index].end {
            let startLine = max(0, lowerBound(lines) { $0 <= folds[index].start } - 1)
            if foldRange(onLine: startLine) != nil { return startLine }
        }
        return nil
    }

    func diffContextMenu(at position: Int) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let snapshot = comparison
        let index = snapshot.flatMap { change(at: position, in: $0) }
        let sourceRange = index.flatMap { snapshot?.hunks[$0].textRange(original: original) }
        let canApply = snapshot != nil && peer?.comparison === snapshot && index != nil

        menu.addTool("Select Change", symbol: "selection.pin.in.out", enabled: index != nil) { [weak self] in
            guard let self, let snapshot, self.comparison === snapshot, let index else { return }
            self.changeSelected?(index)
            self.unfold()
            let range = snapshot.hunks[index].textRange(original: self.original)
            self.text.setSelectedRange(range)
            self.text.scrollRangeToVisible(NSRange(location: range.location, length: 0))
            self.window?.makeFirstResponder(self.text)
        }
        menu.addTool("Copy Changed Text", symbol: "doc.on.doc", enabled: (sourceRange?.length ?? 0) > 0) { [weak self] in
            guard let self, let snapshot, self.comparison === snapshot, let index else { return }
            self.copyChangedText(at: index, in: snapshot, to: .general)
        }
        for donorOriginal in [original, !original] {
            var title = donorOriginal ? (original ? "Copy Change to Modified" : "Revert Change to Original")
                : (original ? "Use Modified for This Change" : "Copy Change to Original")
            if let snapshot, let index {
                let hunk = snapshot.hunks[index]
                if hunk.before_start == hunk.before_end {
                    title = donorOriginal ? "Remove Added Text from Modified" : "Copy Added Text to Original"
                } else if hunk.after_start == hunk.after_end {
                    title = donorOriginal ? "Restore Deleted Text in Modified" : "Apply Deletion to Original"
                }
            }
            menu.addTool(title, symbol: donorOriginal ? "arrow.right" : "arrow.left", enabled: canApply) { [weak self] in
                guard let self, let snapshot, let index else { return }
                self.applyChange(at: index, in: snapshot, fromOriginal: donorOriginal)
            }
        }
        menu.addItem(.separator())
        for direction in [-1, 1] {
            let title = direction > 0 ? "Next Change" : "Previous Change"
            menu.addTool(title, symbol: direction > 0 ? "arrow.down" : "arrow.up", enabled: !(snapshot?.hunks.isEmpty ?? true)) { [weak self] in
                guard let self, let snapshot, self.comparison === snapshot, !snapshot.hunks.isEmpty else { return }
                let boundary = lowerBound(snapshot.hunks) {
                    let start = $0.textRange(original: self.original).location
                    return direction > 0 ? start <= position : start < position
                }
                let count = snapshot.hunks.count
                let target = index.map { ($0 + direction + count) % count }
                    ?? (direction > 0 ? boundary % count : (boundary - 1 + count) % count)
                self.changeSelected?(target)
            }
        }
        menu.addItem(.separator())
        let foldLine = snapshot.flatMap { self.foldLine(at: position, in: $0) }
        let folded = foldLine.flatMap { foldRange(onLine: $0) }.map { isFolded($0.location) } ?? false
        menu.addTool(folded ? "Expand Block" : "Collapse Block", symbol: folded ? "plus.square" : "minus.square", enabled: foldLine != nil) { [weak self] in
            guard let self, let snapshot, self.comparison === snapshot, let foldLine,
                  let state = self.toggleFold(onLine: foldLine, folded: !folded) else { return }
            self.foldToggled?(self, foldLine, state)
        }
        menu.addTool("Collapse All Blocks", enabled: !(snapshot?.folds(original).isEmpty ?? true)) { [weak self] in
            self?.foldAllRequested?(true)
        }
        menu.addTool("Expand All Blocks", enabled: foldsEnabled || peer?.foldsEnabled == true) { [weak self] in
            self?.foldAllRequested?(false)
        }
        menu.addItem(.separator())
        menu.addTool(text.undoManager?.undoMenuItemTitle ?? "Undo", enabled: text.undoManager?.canUndo == true) { [weak self] in self?.text.undoManager?.undo() }
        menu.addTool(text.undoManager?.redoMenuItemTitle ?? "Redo", enabled: text.undoManager?.canRedo == true) { [weak self] in self?.text.undoManager?.redo() }
        menu.addItem(.separator())
        let standard: [(String, Selector)] = [("Cut", #selector(NSText.cut(_:))), ("Copy", #selector(NSText.copy(_:))),
                                            ("Paste", #selector(NSText.paste(_:))), ("Select All", #selector(NSText.selectAll(_:)))]
        for (title, action) in standard {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = text
            item.isEnabled = text.validateMenuItem(item)
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let find = NSMenuItem(title: "Find…", action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: "")
        find.target = text
        find.tag = NSTextFinder.Action.showFindInterface.rawValue
        menu.addItem(find)
        return menu
    }

    @discardableResult
    func copyChangedText(at index: Int, in snapshot: Comparison, to pasteboard: NSPasteboard) -> Bool {
        guard comparison === snapshot, snapshot.hunks.indices.contains(index) else { return false }
        let range = snapshot.hunks[index].textRange(original: original)
        guard range.length > 0, NSMaxRange(range) <= text.textStorage!.length else { return false }
        let value = (text.string as NSString).substring(with: range)
        pasteboard.clearContents()
        return pasteboard.setString(value, forType: .string)
    }

    @discardableResult
    func applyChange(at index: Int, in snapshot: Comparison, fromOriginal: Bool) -> Bool {
        guard comparison === snapshot, let peer, peer.comparison === snapshot,
              snapshot.hunks.indices.contains(index) else { return false }
        let donor = original == fromOriginal ? self : peer
        let receiver = original == fromOriginal ? peer : self
        let hunk = snapshot.hunks[index]
        let source = hunk.textRange(original: donor.original)
        let destination = hunk.textRange(original: receiver.original)
        guard NSMaxRange(source) <= donor.text.textStorage!.length,
              NSMaxRange(destination) <= receiver.text.textStorage!.length else { return false }
        let value = (donor.text.string as NSString).substring(with: source)
        receiver.window?.makeFirstResponder(receiver.text)
        receiver.text.breakUndoCoalescing()
        let replaced = receiver.text.performValidatedReplacement(in: destination, with: NSAttributedString(string: value))
        if replaced {
            let selection = NSRange(location: destination.location, length: (value as NSString).length)
            receiver.text.setSelectedRange(selection)
            receiver.text.scrollRangeToVisible(NSRange(location: selection.location, length: 0))
            receiver.text.undoManager?.setActionName(fromOriginal ? "Use Original Change" : "Use Modified Change")
        }
        receiver.text.breakUndoCoalescing()
        return replaced
    }
}
