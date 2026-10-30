//! A dependency-free engine. All public offsets are UTF-16 code units, matching
//! AppKit's NSRange. Rust owns the result buffers across the C boundary.
use std::borrow::Cow;
use std::collections::HashMap;
use std::ffi::c_void;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Instant;

static GENERATION: AtomicU64 = AtomicU64::new(0);
const MAX_MATRIX: usize = 500_000;
const TOTAL_CELLS: usize = 8_000_000;

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct Span {
    pub start: usize,
    pub end: usize,
    pub kind: u32,
}

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct Hunk {
    pub before_start: usize,
    pub before_end: usize,
    pub after_start: usize,
    pub after_end: usize,
    pub before_line: usize,
    pub after_line: usize,
    pub before_lines: usize,
    pub after_lines: usize,
}

#[repr(C)]
pub struct Summary {
    hunks: *const Hunk,
    hunk_count: usize,
    before_marks: *const Span,
    after_marks: *const Span,
    before_mark_count: usize,
    after_mark_count: usize,
    before_syntax: *const Span,
    after_syntax: *const Span,
    before_syntax_count: usize,
    after_syntax_count: usize,
    before_folds: *const Span,
    after_folds: *const Span,
    before_fold_count: usize,
    after_fold_count: usize,
    before_lines: *const usize,
    after_lines: *const usize,
    before_line_count: usize,
    after_line_count: usize,
    before_preview: *const u64,
    after_preview: *const u64,
    modified: usize,
    added: usize,
    removed: usize,
    similarity: usize,
    elapsed_ms: f64,
    language: u32,
    coarse: u32,
}

#[derive(Default)]
struct ResultData {
    hunks: Vec<Hunk>,
    before_marks: Vec<Span>,
    after_marks: Vec<Span>,
    before_syntax: Vec<Span>,
    after_syntax: Vec<Span>,
    before_folds: Vec<Span>,
    after_folds: Vec<Span>,
    before_lines: Vec<usize>,
    after_lines: Vec<usize>,
    before_preview: Vec<u64>,
    after_preview: Vec<u64>,
    modified: usize,
    added: usize,
    removed: usize,
    similarity: usize,
    elapsed_ms: f64,
    language: u32,
    coarse: bool,
}

struct Token<'a> {
    key: Cow<'a, str>,
    start: usize,
    end: usize,
    line: usize,
}
struct LineData<'a> {
    tokens: Vec<Token<'a>>,
    starts: Vec<usize>,
    previews: Vec<u64>,
}
#[derive(Clone, Copy)]
struct Region {
    a: usize,
    z: usize,
    b: usize,
    y: usize,
}
struct Work {
    generation: u64,
    cells: usize,
    visits: usize,
    coarse: bool,
}
impl Work {
    fn cancelled(&self) -> bool {
        GENERATION.load(Ordering::Relaxed) != self.generation
    }
}

#[no_mangle]
pub extern "C" fn diffr_new_generation() -> u64 {
    GENERATION.fetch_add(1, Ordering::Relaxed).wrapping_add(1)
}

/// # Safety
/// Inputs must point to readable UTF-8 buffers of their stated lengths.
#[no_mangle]
pub unsafe extern "C" fn diffr_compare(
    before: *const u8,
    before_len: usize,
    after: *const u8,
    after_len: usize,
    flags: u32,
    detail: u32,
    language: u32,
    generation: u64,
) -> *mut c_void {
    if before.is_null() || after.is_null() {
        return std::ptr::null_mut();
    }
    // No unwinding may cross the ABI. Cancellation and invalid UTF-8 also return null.
    std::panic::catch_unwind(|| {
        let before = std::str::from_utf8(std::slice::from_raw_parts(before, before_len)).ok()?;
        let after = std::str::from_utf8(std::slice::from_raw_parts(after, after_len)).ok()?;
        calculate(before, after, flags, detail, language, generation)
    })
    .ok()
    .flatten()
    .map_or(std::ptr::null_mut(), |result| {
        Box::into_raw(Box::new(result)).cast()
    })
}

/// # Safety
/// `result` must be a live, non-null pointer returned by diffr_compare.
#[no_mangle]
pub unsafe extern "C" fn diffr_summary(result: *const c_void) -> Summary {
    let r = &*result.cast::<ResultData>();
    Summary {
        hunks: r.hunks.as_ptr(),
        hunk_count: r.hunks.len(),
        before_marks: r.before_marks.as_ptr(),
        after_marks: r.after_marks.as_ptr(),
        before_mark_count: r.before_marks.len(),
        after_mark_count: r.after_marks.len(),
        before_syntax: r.before_syntax.as_ptr(),
        after_syntax: r.after_syntax.as_ptr(),
        before_syntax_count: r.before_syntax.len(),
        after_syntax_count: r.after_syntax.len(),
        before_folds: r.before_folds.as_ptr(),
        after_folds: r.after_folds.as_ptr(),
        before_fold_count: r.before_folds.len(),
        after_fold_count: r.after_folds.len(),
        before_lines: r.before_lines.as_ptr(),
        after_lines: r.after_lines.as_ptr(),
        before_line_count: r.before_lines.len(),
        after_line_count: r.after_lines.len(),
        before_preview: r.before_preview.as_ptr(),
        after_preview: r.after_preview.as_ptr(),
        modified: r.modified,
        added: r.added,
        removed: r.removed,
        similarity: r.similarity,
        elapsed_ms: r.elapsed_ms,
        language: r.language,
        coarse: u32::from(r.coarse),
    }
}

/// # Safety
/// Free each result exactly once. No borrowed result pointers may be used afterwards.
#[no_mangle]
pub unsafe extern "C" fn diffr_free(result: *mut c_void) {
    if !result.is_null() {
        drop(Box::from_raw(result.cast::<ResultData>()));
    }
}

fn normalise(value: &str, flags: u32) -> Cow<'_, str> {
    if flags & 3 == 0 {
        return Cow::Borrowed(value);
    }
    let value: Cow<'_, str> = if flags & 2 != 0 {
        Cow::Owned(value.chars().filter(|c| !c.is_whitespace()).collect())
    } else {
        Cow::Borrowed(value)
    };
    if flags & 1 != 0 {
        Cow::Owned(value.to_lowercase())
    } else {
        value
    }
}

fn lines<'a>(text: &'a str, flags: u32, work: &Work) -> Option<LineData<'a>> {
    let mut tokens = Vec::new();
    let mut starts = if text.is_empty() { Vec::new() } else { vec![0] };
    let mut previews = Vec::new();
    let mut offset = 0;
    for (line, value) in text.split_inclusive('\n').enumerate() {
        if line % 4096 == 0 && work.cancelled() {
            return None;
        }
        let end = offset + value.encode_utf16().count();
        previews.push(preview_mask(value));
        let key = normalise(value, flags);
        if !(flags & 4 != 0 && value.trim().is_empty()) && !(flags & 2 != 0 && key.is_empty()) {
            tokens.push(Token {
                key,
                start: offset,
                end,
                line,
            });
        }
        offset = end;
        if value.ends_with('\n') {
            starts.push(offset);
        }
    }
    if text.ends_with('\n') {
        previews.push(0);
    }
    Some(LineData {
        tokens,
        starts,
        previews,
    })
}

// One source column per bit, capped at 64 columns. The minimap can render a
// code silhouette without copying source text or asking AppKit to lay it out.
fn preview_mask(line: &str) -> u64 {
    let mut mask = 0;
    let mut column = 0;
    for character in line.chars() {
        if column >= 64 {
            break;
        }
        if character == '\t' {
            column = (column + 4) & !3;
        } else {
            if !character.is_whitespace() {
                for unit in 0..character.len_utf16().min(64 - column) {
                    mask |= 1u64 << (column + unit);
                }
            }
            column += character.len_utf16();
        }
    }
    mask
}

fn boundary(tokens: &[Token<'_>], index: usize) -> usize {
    tokens
        .get(index)
        .map_or_else(|| tokens.last().map_or(0, |t| t.end), |t| t.start)
}
fn extent(tokens: &[Token<'_>], start: usize, end: usize) -> (usize, usize) {
    let from = boundary(tokens, start);
    (
        from,
        if end > start {
            tokens[end - 1].end
        } else {
            from
        },
    )
}
fn line_at(tokens: &[Token<'_>], index: usize) -> usize {
    tokens
        .get(index)
        .map_or_else(|| tokens.last().map_or(0, |t| t.line + 1), |t| t.line)
}

// Patience anchors provide O(n log n) alignment on large code files. Small
// repeated regions use exact LCS. Work and matrix memory have fixed budgets;
// an unresolved region remains a valid (broader) replacement when exhausted.
fn regions(a: &[Token<'_>], b: &[Token<'_>], work: &mut Work) -> Option<Vec<Region>> {
    let mut output = Vec::new();
    let mut pending = vec![Region {
        a: 0,
        z: a.len(),
        b: 0,
        y: b.len(),
    }];
    while let Some(mut r) = pending.pop() {
        if work.cancelled() {
            return None;
        }
        while r.a < r.z && r.b < r.y && a[r.a].key == b[r.b].key {
            r.a += 1;
            r.b += 1;
        }
        while r.a < r.z && r.b < r.y && a[r.z - 1].key == b[r.y - 1].key {
            r.z -= 1;
            r.y -= 1;
        }
        if r.a == r.z && r.b == r.y {
            continue;
        }
        if r.a == r.z || r.b == r.y {
            output.push(r);
            continue;
        }
        let visits = (r.z - r.a).saturating_add((r.y - r.b).saturating_mul(2));
        if visits > work.visits {
            work.coarse = true;
            output.push(r);
            continue;
        }
        work.visits -= visits;
        let mut counts: HashMap<&str, (usize, usize, usize)> = HashMap::new();
        for (i, t) in a.iter().enumerate().take(r.z).skip(r.a) {
            let count = counts.entry(&t.key).or_insert((0, 0, 0));
            count.0 += 1;
            count.2 = i;
        }
        let mut candidates = Vec::new();
        for t in b.iter().take(r.y).skip(r.b) {
            if let Some(count) = counts.get_mut(t.key.as_ref()) {
                count.1 += 1;
            }
        }
        for (j, t) in b.iter().enumerate().take(r.y).skip(r.b) {
            if let Some(&(1, 1, i)) = counts.get(t.key.as_ref()) {
                candidates.push((i, j));
            }
        }
        candidates.sort_unstable();
        let mut tails: Vec<usize> = Vec::new();
        let mut previous = vec![None; candidates.len()];
        for (i, &(_, j)) in candidates.iter().enumerate() {
            let p = tails.partition_point(|&k| candidates[k].1 < j);
            if p > 0 {
                previous[i] = Some(tails[p - 1]);
            }
            if p == tails.len() {
                tails.push(i);
            } else {
                tails[p] = i;
            }
        }
        let mut anchors = Vec::new();
        let mut cursor = tails.last().copied();
        while let Some(i) = cursor {
            anchors.push(candidates[i]);
            cursor = previous[i];
        }
        anchors.reverse();
        if anchors.is_empty() {
            let cells = (r.z - r.a + 1).saturating_mul(r.y - r.b + 1);
            if cells <= MAX_MATRIX && cells <= work.cells {
                work.cells -= cells;
                exact_region(a, b, r, work, &mut output)?;
            } else {
                work.coarse = true;
                output.push(r);
            }
            continue;
        }
        let mut children = Vec::new();
        let (mut i, mut j) = (r.a, r.b);
        for (x, y) in anchors {
            children.push(Region {
                a: i,
                z: x,
                b: j,
                y,
            });
            i = x + 1;
            j = y + 1;
        }
        children.push(Region {
            a: i,
            z: r.z,
            b: j,
            y: r.y,
        });
        pending.extend(children.into_iter().rev());
    }
    Some(output)
}

fn exact_region(
    a: &[Token<'_>],
    b: &[Token<'_>],
    r: Region,
    work: &Work,
    out: &mut Vec<Region>,
) -> Option<()> {
    let (n, m) = (r.z - r.a, r.y - r.b);
    let width = m + 1;
    let mut matrix = vec![0u32; (n + 1) * width];
    for i in (0..n).rev() {
        if work.cancelled() {
            return None;
        }
        for j in (0..m).rev() {
            matrix[i * width + j] = if a[r.a + i].key == b[r.b + j].key {
                matrix[(i + 1) * width + j + 1] + 1
            } else {
                matrix[(i + 1) * width + j].max(matrix[i * width + j + 1])
            };
        }
    }
    let (mut i, mut j) = (0, 0);
    let mut change: Option<Region> = None;
    while i < n || j < m {
        if i < n && j < m && a[r.a + i].key == b[r.b + j].key {
            if let Some(mut c) = change.take() {
                c.z = r.a + i;
                c.y = r.b + j;
                out.push(c);
            }
            i += 1;
            j += 1;
        } else {
            change.get_or_insert(Region {
                a: r.a + i,
                z: 0,
                b: r.b + j,
                y: 0,
            });
            if i < n && (j == m || matrix[(i + 1) * width + j] >= matrix[i * width + j + 1]) {
                i += 1;
            } else {
                j += 1;
            }
        }
    }
    if let Some(mut c) = change {
        c.z = r.z;
        c.y = r.y;
        out.push(c);
    }
    Some(())
}

fn fine_tokens(text: &str, base: usize, flags: u32, detail: u32) -> Vec<Token<'_>> {
    let mut out = Vec::new();
    let (mut byte, mut offset) = (0, base);
    for line in text.split_inclusive('\n') {
        if flags & 4 != 0 && line.trim().is_empty() {
            byte += line.len();
            offset += line.encode_utf16().count();
            continue;
        }
        let mut iter = line.char_indices().peekable();
        while let Some((start, c)) = iter.next() {
            let mut end = start + c.len_utf8();
            let mut length = c.len_utf16();
            if detail == 1 {
                let class = |c: char| {
                    if c.is_whitespace() {
                        0
                    } else if c.is_alphanumeric() || c == '_' || c == '$' {
                        1
                    } else {
                        2
                    }
                };
                while let Some(&(i, next)) = iter.peek() {
                    if class(next) != class(c) {
                        break;
                    }
                    iter.next();
                    end = i + next.len_utf8();
                    length += next.len_utf16();
                }
            }
            let key = normalise(&text[byte + start..byte + end], flags);
            if !key.is_empty() {
                out.push(Token {
                    key,
                    start: offset,
                    end: offset + length,
                    line: 0,
                });
            }
            offset += length;
        }
        byte += line.len();
    }
    out
}

fn calculate(
    before: &str,
    after: &str,
    flags: u32,
    detail: u32,
    language: u32,
    generation: u64,
) -> Option<ResultData> {
    let started = Instant::now();
    let mut work = Work {
        generation,
        cells: TOTAL_CELLS,
        visits: 8_000_000,
        coarse: false,
    };
    let LineData {
        tokens: a,
        starts: before_lines,
        previews: before_preview,
    } = lines(before, flags, &work)?;
    let LineData {
        tokens: b,
        starts: after_lines,
        previews: after_preview,
    } = lines(after, flags, &work)?;
    let changes = regions(&a, &b, &mut work)?;
    let mut result = ResultData {
        before_lines,
        after_lines,
        before_preview,
        after_preview,
        ..ResultData::default()
    };
    // Byte positions allow inline work to borrow the original UTF-8 strings.
    let byte_lines = |s: &str| {
        let mut v = vec![0];
        v.extend(
            s.bytes()
                .enumerate()
                .filter(|(_, b)| *b == b'\n')
                .map(|(i, _)| i + 1),
        );
        v
    };
    let ba = byte_lines(before);
    let bb = byte_lines(after);
    let mut changed = 0;
    for r in changes {
        if work.cancelled() {
            return None;
        }
        let (start_a, end_a) = extent(&a, r.a, r.z);
        let (start_b, end_b) = extent(&b, r.b, r.y);
        let (na, nb) = (r.z - r.a, r.y - r.b);
        result.modified += na.min(nb);
        result.added += nb.saturating_sub(na);
        result.removed += na.saturating_sub(nb);
        result.hunks.push(Hunk {
            before_start: start_a,
            before_end: end_a,
            after_start: start_b,
            after_end: end_b,
            before_line: line_at(&a, r.a),
            after_line: line_at(&b, r.b),
            before_lines: na,
            after_lines: nb,
        });
        if detail < 2 && end_a - start_a + end_b - start_b <= 120_000 {
            let slice =
                |s: &str, starts: &[usize], tokens: &[Token<'_>], from: usize, to: usize| {
                    let x = starts
                        .get(line_at(tokens, from))
                        .copied()
                        .unwrap_or(s.len());
                    let y = if to > from {
                        starts
                            .get(tokens[to - 1].line + 1)
                            .copied()
                            .unwrap_or(s.len())
                    } else {
                        x
                    };
                    (x, y)
                };
            let (x, y) = slice(before, &ba, &a, r.a, r.z);
            let (u, v) = slice(after, &bb, &b, r.b, r.y);
            let ta = fine_tokens(&before[x..y], start_a, flags, detail);
            let tb = fine_tokens(&after[u..v], start_b, flags, detail);
            for c in regions(&ta, &tb, &mut work)? {
                let (x, y) = extent(&ta, c.a, c.z);
                let (u, v) = extent(&tb, c.b, c.y);
                if x < y {
                    result.before_marks.push(Span {
                        start: x,
                        end: y,
                        kind: 0,
                    });
                }
                if u < v {
                    result.after_marks.push(Span {
                        start: u,
                        end: v,
                        kind: 0,
                    });
                }
                changed += (y - x).max(v - u);
            }
        } else {
            if detail < 2 {
                work.coarse = true;
            }
            if start_a < end_a {
                result.before_marks.push(Span {
                    start: start_a,
                    end: end_a,
                    kind: 0,
                });
            }
            if start_b < end_b {
                result.after_marks.push(Span {
                    start: start_b,
                    end: end_b,
                    kind: 0,
                });
            }
            changed += (end_a - start_a).max(end_b - start_b);
        }
    }
    let total = before
        .encode_utf16()
        .count()
        .max(after.encode_utf16().count());
    result.similarity = 100
        - (changed.min(total) * 100 + total / 2)
            .checked_div(total)
            .unwrap_or(0);
    result.language = if language == 0 {
        detect(if after.is_empty() { before } else { after })
    } else {
        language
    };
    (result.before_syntax, result.before_folds) = scan(before, result.language, &work)?;
    (result.after_syntax, result.after_folds) = scan(after, result.language, &work)?;
    result.coarse = work.coarse;
    result.elapsed_ms = started.elapsed().as_secs_f64() * 1000.0;
    Some(result)
}

// Language IDs match the native popup. Detection uses a bounded sample;
// explicit language selection always wins over this heuristic.
fn detect(text: &str) -> u32 {
    let sample: String = text.chars().take(12_000).collect();
    let s = sample.trim_start();
    if s.contains("<?php") || s.contains("$this->") {
        7
    } else if s.contains("interface ") || s.contains(": string") || s.contains(": number") {
        3
    } else if s.contains("const ")
        || s.contains("function ")
        || s.contains("import ") && s.contains("from ")
    {
        2
    } else if s.starts_with("<!DOCTYPE html")
        || s.contains("<html")
        || s.contains("<div")
        || s.contains("<section")
    {
        5
    } else if s.starts_with("<?xml") || s.starts_with('<') {
        11
    } else if s.starts_with('{') || s.starts_with('[') {
        4
    } else if s.contains("def ") || s.contains("import ") || s.contains("print(") {
        8
    } else if s.to_ascii_uppercase().contains("SELECT ")
        || s.to_ascii_uppercase().contains("CREATE TABLE")
    {
        9
    } else if s.contains('{') && s.contains(':') && s.contains(';') {
        6
    } else if s.starts_with('#') || s.contains("\n## ") || s.contains("``` ") {
        10
    } else {
        1
    }
}

// A lightweight lexer supplies syntax colours and fold ranges without a parser
// tree. Strings/comments shield their brackets from structural folding.
fn scan(text: &str, language: u32, work: &Work) -> Option<(Vec<Span>, Vec<Span>)> {
    let mut syntax = Vec::new();
    let mut folds = Vec::new();
    if language == 1 {
        return Some((syntax, folds));
    }
    let mut chars = text.char_indices().peekable();
    let mut offset = 0;
    let mut line = 0;
    let mut stack: Vec<(char, usize, usize)> = Vec::new();
    let mut tags: Vec<(&str, usize, usize)> = Vec::new();
    while let Some((byte, c)) = chars.next() {
        if byte % 4096 == 0 && work.cancelled() {
            return None;
        }
        let start = offset;
        offset += c.len_utf16();
        if c == '\n' {
            line += 1;
            continue;
        }
        let next = chars.peek().map(|(_, c)| *c);
        let line_comment = c == '/' && next == Some('/') && language != 4
            || c == '#' && (language == 8 || language == 7)
            || c == '-' && next == Some('-') && language == 9;
        let block_comment = c == '/' && next == Some('*') && language != 8;
        if c == '<' && text[byte..].starts_with("<!--") {
            let mut previous = ('\0', '\0');
            for (_, x) in chars.by_ref() {
                offset += x.len_utf16();
                if x == '\n' {
                    line += 1;
                }
                if previous == ('-', '-') && x == '>' {
                    break;
                }
                previous = (previous.1, x);
            }
            syntax.push(Span {
                start,
                end: offset,
                kind: 1,
            });
        } else if c == '<'
            && matches!(language, 2 | 3 | 5 | 11)
            && next.is_some_and(|x| x.is_ascii_alphabetic() || x == '/')
        {
            let closing = next == Some('/');
            if closing {
                chars.next();
                offset += 1;
            }
            let name_start = byte + if closing { 2 } else { 1 };
            let colour_start = offset;
            let mut name_end = name_start;
            while let Some(&(i, x)) = chars.peek() {
                if !x.is_alphanumeric() && !matches!(x, '-' | ':' | '_' | '.') {
                    break;
                }
                chars.next();
                offset += x.len_utf16();
                name_end = i + x.len_utf8();
            }
            if name_end > name_start {
                let name = &text[name_start..name_end];
                syntax.push(Span {
                    start: colour_start,
                    end: offset,
                    kind: 6,
                });
                // Search only to the end of this tag, respecting quoted '>'.
                let mut quote = None;
                let mut tag_end = None;
                for (i, x) in text[name_end..].char_indices() {
                    if let Some(q) = quote {
                        if x == q {
                            quote = None;
                        }
                    } else if x == '\'' || x == '"' {
                        quote = Some(x);
                    } else if x == '>' {
                        tag_end = Some(name_end + i + 1);
                        break;
                    } else if x == '<' {
                        break;
                    }
                }
                if closing {
                    if let Some(index) = tags.iter().rposition(|&(tag, _, _)| tag == name) {
                        let (_, begin, start_line) = tags[index];
                        tags.truncate(index);
                        if line > start_line + 1 {
                            folds.push(Span {
                                start: begin,
                                end: start,
                                kind: 0,
                            });
                        }
                    }
                } else if let Some(end) = tag_end {
                    let tag = &text[byte..end];
                    if !tag.ends_with("/>")
                        && !matches!(
                            name,
                            "area"
                                | "base"
                                | "br"
                                | "col"
                                | "embed"
                                | "hr"
                                | "img"
                                | "input"
                                | "link"
                                | "meta"
                                | "param"
                                | "source"
                                | "track"
                                | "wbr"
                        )
                    {
                        tags.push((name, start + tag.encode_utf16().count(), line));
                    }
                }
            }
        } else if language == 10 && c == '#' && (byte == 0 || text.as_bytes()[byte - 1] == b'\n') {
            for (_, x) in chars.by_ref() {
                if x == '\n' {
                    line += 1;
                    offset += 1;
                    break;
                }
                offset += x.len_utf16();
            }
            syntax.push(Span {
                start,
                end: offset,
                kind: 6,
            });
        } else if line_comment || block_comment {
            let start_line = line;
            let mut prev = c;
            for (_, x) in chars.by_ref() {
                if x == '\n' {
                    line += 1;
                }
                offset += x.len_utf16();
                if !block_comment && x == '\n' || block_comment && prev == '*' && x == '/' {
                    break;
                }
                prev = x;
            }
            syntax.push(Span {
                start,
                end: offset,
                kind: 1,
            });
            if line > start_line + 1 {
                folds.push(Span {
                    start,
                    end: offset,
                    kind: 0,
                });
            }
        } else if c == '"' || c == '\'' || c == '`' {
            let mut escaped = false;
            for (_, x) in chars.by_ref() {
                offset += x.len_utf16();
                if x == '\n' {
                    line += 1;
                }
                if !escaped && x == c {
                    break;
                }
                escaped = !escaped && x == '\\';
            }
            syntax.push(Span {
                start,
                end: offset,
                kind: 2,
            });
        } else if c.is_ascii_digit() {
            while let Some(&(_, x)) = chars.peek() {
                if !x.is_ascii_alphanumeric() && x != '.' && x != '_' {
                    break;
                }
                chars.next();
                offset += x.len_utf16();
            }
            syntax.push(Span {
                start,
                end: offset,
                kind: 3,
            });
        } else if c.is_alphabetic() || c == '_' || c == '$' {
            let mut end = byte + c.len_utf8();
            while let Some(&(i, x)) = chars.peek() {
                if !x.is_alphanumeric() && x != '_' && x != '$' {
                    break;
                }
                chars.next();
                end = i + x.len_utf8();
                offset += x.len_utf16();
            }
            let word = &text[byte..end];
            let keyword = matches!(
                word,
                "import"
                    | "from"
                    | "export"
                    | "function"
                    | "return"
                    | "const"
                    | "let"
                    | "var"
                    | "class"
                    | "interface"
                    | "type"
                    | "public"
                    | "private"
                    | "protected"
                    | "static"
                    | "new"
                    | "if"
                    | "else"
                    | "for"
                    | "while"
                    | "switch"
                    | "case"
                    | "break"
                    | "continue"
                    | "try"
                    | "catch"
                    | "throw"
                    | "throws"
                    | "async"
                    | "await"
                    | "yield"
                    | "def"
                    | "in"
                    | "as"
                    | "with"
                    | "lambda"
                    | "pass"
                    | "extends"
                    | "implements"
                    | "namespace"
                    | "use"
                    | "fn"
                    | "mut"
                    | "struct"
                    | "enum"
                    | "impl"
                    | "self"
                    | "Self"
                    | "true"
                    | "false"
                    | "null"
                    | "None"
                    | "True"
                    | "False"
                    | "undefined"
                    | "SELECT"
                    | "FROM"
                    | "WHERE"
                    | "JOIN"
                    | "AND"
                    | "OR"
                    | "ORDER"
                    | "BY"
                    | "INSERT"
                    | "UPDATE"
                    | "DELETE"
                    | "CREATE"
                    | "TABLE"
                    | "LIMIT"
            );
            let kind = if keyword {
                4
            } else if next_non_space(&text[end..]) == Some('(') {
                5
            } else if language == 6 && next_non_space(&text[end..]) == Some(':') {
                7
            } else {
                0
            };
            if kind != 0 {
                syntax.push(Span {
                    start,
                    end: offset,
                    kind,
                });
            }
        } else if "{[(".contains(c) {
            stack.push((c, offset, line));
        } else if "}])".contains(c) {
            if let Some(&(open, begin, start_line)) = stack.last() {
                if matches!((open, c), ('{', '}') | ('[', ']') | ('(', ')')) {
                    stack.pop();
                    if line > start_line + 1 {
                        folds.push(Span {
                            start: begin,
                            end: start,
                            kind: 0,
                        });
                    }
                }
            }
        }
    }
    if language == 8 {
        let mut indent_stack: Vec<(usize, usize)> = Vec::new();
        let mut position: usize = 0;
        for value in text.split_inclusive('\n') {
            if !value.trim().is_empty() {
                let indent = value
                    .chars()
                    .take_while(|c| *c == ' ' || *c == '\t')
                    .map(|c| if c == '\t' { 4 } else { 1 })
                    .sum();
                while indent_stack.last().is_some_and(|&(i, _)| indent <= i) {
                    let (_, start) = indent_stack.pop().unwrap();
                    let end = position.saturating_sub(1);
                    if end > start {
                        folds.push(Span {
                            start,
                            end,
                            kind: 0,
                        });
                    }
                }
                if value.trim_end().ends_with(':') {
                    indent_stack.push((
                        indent,
                        position + value.trim_end_matches(['\r', '\n']).encode_utf16().count(),
                    ));
                }
            }
            position += value.encode_utf16().count();
        }
        for (_, start) in indent_stack {
            if position > start {
                folds.push(Span {
                    start,
                    end: position,
                    kind: 0,
                });
            }
        }
    }
    folds.sort_unstable_by_key(|s| (s.start, std::cmp::Reverse(s.end)));
    Some((syntax, folds))
}
fn next_non_space(text: &str) -> Option<char> {
    text.chars().find(|c| !c.is_whitespace())
}
