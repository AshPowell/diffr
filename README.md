# Diffr

Diffr is an editable, side-by-side text and code comparison tool for macOS. It works offline.

## Native macOS app

The app uses AppKit (`NSTextView`, native menus, toolbars, file panels and system appearance) with a dependency-free Rust engine linked directly into the executable.

The macOS interface uses a translucent window, the system's glass sidebar and toolbar, a collapsible changes list, and native split view controllers. The sidebar groups similarity and colour-coded change totals in one summary card, with numbered change types and native list selection below. A rounded, inset workspace frames the two editors; each header has an A/B marker, a filename, line count and direct open/save actions. Comparison detail sits in a segmented toolbar control; language, normalisation and editor settings are in the Options popover. Materials, colours and controls follow the system appearance and accessibility settings.

Click the Appearance button to switch between Light and Dark. Its menu, also available under View → Appearance, offers System, Light and Dark. The app remembers the choice and applies it to its windows, menus, editors and minimaps.

The editors and line-number gutters use opaque system text backgrounds for readability. Small plus/minus buttons beside foldable lines collapse or expand blocks. Folding is also available from the Comparison menu: ⌥⌘L toggles the block on the current line, and ⌥⌘[ / ⌥⌘] fold or unfold all blocks.

Diffs use GitHub-style red and green backgrounds across changed lines and their gutters, with stronger backgrounds and contrasting text over the exact changed characters or words. Wrapped lines retain their background across every visual row. Diff and syntax colours adapt to Light and Dark appearance.

Each editor has a code minimap with green additions, red removals, amber modifications and a shaded viewport. Click a change to jump to it, drag the viewport to scroll, or use the arrow keys while the minimap has focus to move between changes. The minimap follows linked scrolling and can be hidden in Options. Rust generates compact line silhouettes, and the native app caches a bounded background raster so scrolling only updates the viewport overlay.

Right-click an editor for diff tools: select or copy the clicked change, apply it to the other side or restore the other version, navigate changes, and collapse or expand code. Change replacements support Undo. Standard cut, copy, paste and find commands remain available; text-formatting menus are omitted.

Build with the installed Rust toolchain and Apple's Command Line Tools:

```sh
bash scripts/build-native.sh
open build/native/Diffr.app
```

The build produces `build/native/Diffr.app` and `build/native/Diffr.zip`. It builds for the current Mac's architecture, requires macOS 26, and uses an ad hoc signature for local use. The supplied Homebrew Rust standard library targets macOS 26; the bundle's minimum version matches that requirement. Distribution to other Macs requires your own Developer ID signing and notarisation.

Features:

- Editable original and modified panes, native undo/redo, search and line numbers.
- Character, word and line comparison; ignore case, whitespace or blank lines.
- Syntax colours, automatic or explicit language selection, wrapping and linked scrolling.
- Code folding with an ellipsis, change navigation, and a reusable table of changes.
- Open and save UTF-8 or UTF-16 files, or drop a file into either editor.
- Sample, swap and clear actions; comparison settings persist between launches.

Comparisons and syntax scanning run on a background queue after a 120 ms editing pause. New edits cancel stale work, and stale results cannot replace the current comparison. The line comparison uses patience anchors with exact LCS for small repeated regions; character and word details refine individual changed regions. Work and matrix memory have fixed budgets. Complex regions receive broader, valid replacement highlights, indicated in the status bar.

The change table reuses its rows, and the editors apply syntax and difference colours only around the viewport. Rust owns immutable result buffers; AppKit reads them directly through a small C interface using UTF-16 offsets. Folding changes glyph display without changing the backing document; typing or jumping to a change unfolds it. Syntax colours and structural folds use a lightweight lexer, and auto detection is heuristic. Similarity estimates the proportion of changed UTF-16 text, rather than semantic similarity.

## Project layout

- `native/`: AppKit interface, Swift sources, C bridge and app metadata.
- `native/Resources/`: macOS app icon (`Diffr.icns`) and master image (`Diffr.png`).
- `engine/`: dependency-free Rust comparison engine and Cargo manifest.
- `scripts/build-native.sh`: native build, local signing and ZIP packaging.
- `build/`: generated native app, ZIP and compiler caches; ignored by version control.
