import Foundation

let languageNames = ["Auto detect", "Plain text", "JavaScript", "TypeScript", "JSON", "HTML", "CSS", "PHP", "Python", "SQL", "Markdown", "XML"]

// Immutable Rust-owned storage is shared with the main thread without copying
// the potentially large change index, syntax spans or line tables.
final class Comparison: @unchecked Sendable {
    let pointer: UnsafeMutableRawPointer
    let summary: DiffrSummary
    init(_ pointer: UnsafeMutableRawPointer) {
        self.pointer = pointer
        summary = diffr_summary(pointer)
    }
    deinit { diffr_free(pointer) }
    var hunks: UnsafeBufferPointer<DiffrHunk> {
        UnsafeBufferPointer(start: summary.hunks, count: summary.hunk_count)
    }
    func marks(_ original: Bool) -> UnsafeBufferPointer<DiffrSpan> {
        UnsafeBufferPointer(start: original ? summary.before_marks : summary.after_marks,
                            count: original ? summary.before_mark_count : summary.after_mark_count)
    }
    func syntax(_ original: Bool) -> UnsafeBufferPointer<DiffrSpan> {
        UnsafeBufferPointer(start: original ? summary.before_syntax : summary.after_syntax,
                            count: original ? summary.before_syntax_count : summary.after_syntax_count)
    }
    func folds(_ original: Bool) -> UnsafeBufferPointer<DiffrSpan> {
        UnsafeBufferPointer(start: original ? summary.before_folds : summary.after_folds,
                            count: original ? summary.before_fold_count : summary.after_fold_count)
    }
    func lines(_ original: Bool) -> UnsafeBufferPointer<Int> {
        UnsafeBufferPointer(start: original ? summary.before_lines : summary.after_lines,
                            count: original ? summary.before_line_count : summary.after_line_count)
    }
    func preview(_ original: Bool) -> UnsafeBufferPointer<UInt64> {
        UnsafeBufferPointer(start: original ? summary.before_preview : summary.after_preview,
                            count: original ? summary.before_line_count : summary.after_line_count)
    }
    static func calculate(_ before: String, _ after: String, flags: UInt32, detail: UInt32,
                          language: UInt32, generation: UInt64) -> Comparison? {
        let a = before.utf8CString
        let b = after.utf8CString
        return a.withUnsafeBytes { aBytes in
            b.withUnsafeBytes { bBytes in
                guard let pointer = diffr_compare(aBytes.baseAddress!.assumingMemoryBound(to: UInt8.self), a.count - 1,
                                                 bBytes.baseAddress!.assumingMemoryBound(to: UInt8.self), b.count - 1,
                                                 flags, detail, language, generation) else { return nil }
                return Comparison(pointer)
            }
        }
    }
}

func lowerBound<T>(_ values: UnsafeBufferPointer<T>, _ predicate: (T) -> Bool) -> Int {
    var low = 0
    var high = values.count
    while low < high {
        let mid = (low + high) / 2
        if predicate(values[mid]) { low = mid + 1 } else { high = mid }
    }
    return low
}

extension DiffrSpan {
    var range: NSRange { NSRange(location: start, length: end - start) }
}

