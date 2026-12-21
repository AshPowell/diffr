<p align="center">
  <img src="native/Resources/Diffr.png" width="112" alt="">
</p>

<h1 align="center">Diffr</h1>

<p align="center">
  Compare text and code side by side on your Mac.<br>
  Edit either version and bring across the changes you want to keep.
</p>

<p align="center">
  <strong><a href="https://github.com/AshPowell/diffr/releases">Download for macOS</a></strong>
  &nbsp; · &nbsp; <a href="#installation">Installation</a>
  &nbsp; · &nbsp; <a href="#keyboard-shortcuts">Keyboard shortcuts</a>
</p>

<p align="center">macOS 26 or later &nbsp; · &nbsp; Apple silicon and Intel &nbsp; · &nbsp; Works offline</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/diffr-dark.png">
  <img src="docs/screenshots/diffr-light.png" width="100%" alt="Diffr comparing two versions of search.js, with changes listed in the sidebar and highlighted in both editors.">
</picture>

## Compare two versions

Drop a file into each editor or paste in two snippets. Diffr updates the comparison as you type. Your text stays on your Mac.

- **Spot small edits.** Switch between Characters, Words and Lines to see exactly what changed. Ignore case, whitespace or blank lines when formatting gets in the way.
- **Review long files.** Jump to a change from the sidebar or either minimap. Linked scrolling keeps the two versions together, and folding lets you hide blocks you’ve already read.
- **Keep the parts you want.** Right-click a highlight to copy a change across, restore deleted text or undo an addition. You can undo edits and save each side separately.

Diffr reads UTF-8 and UTF-16 text files. It highlights JavaScript, TypeScript, JSON, HTML, CSS, PHP, Python, SQL, Markdown and XML. Choose a language in **View → Comparison Options** to override automatic detection.

## Installation

1. Open [GitHub Releases](https://github.com/AshPowell/diffr/releases) and download the **Diffr universal ZIP** under **Assets**.
2. Unzip it, drag **Diffr.app** into **Applications** and open it.
3. Try the built-in comparison. Pick a change in the sidebar, right-click a highlight and copy it to the other side. Press **⌘Z** to undo.

> [!IMPORTANT]
> The app is ad hoc signed and hasn’t been notarised by Apple. If macOS can’t verify the developer, only proceed if you trust the download. After trying to open Diffr, go to **System Settings → Privacy & Security** and choose **Open Anyway** for Diffr. See [Apple’s guidance on opening downloaded apps](https://support.apple.com/en-us/102445).

## Keyboard shortcuts

| Action | Shortcut |
| --- | --- |
| Open original / modified | ⌘O / ⇧⌘O |
| Save original / modified as | ⌘S / ⇧⌘S |
| Previous / next change | ⌃⌥↑ / ⌃⌥↓ |
| Swap sides | ⌃⌘S |
| Find in the active editor | ⌘F |
| Toggle the current fold | ⌥⌘L |
| Fold / unfold all blocks | ⌥⌘[ / ⌥⌘] |
| Comparison options | ⌘, |

## Build from source

Install [Rust](https://www.rust-lang.org/tools/install) and Apple’s Command Line Tools. From the repository root, run

```sh
bash scripts/build-native.sh
open build/native/Diffr.app
```

The script builds for your Mac’s processor and also creates `build/native/Diffr.zip`. The [Swift and AppKit interface](native/) links directly to the [Rust comparison engine](engine/).

<details>
<summary>How the comparison works</summary>

Diffr compares lines first, then refines each changed region by word or character. It runs in the background after a 120 ms pause in typing. A new edit cancels the previous comparison.

The similarity score estimates how much text the two sides share using UTF-16 offsets. It measures text, so two functions that behave identically can still score differently. For unusually complex changes, Diffr limits the work it does and flags broader highlights in the status bar.

</details>

## Licence

Diffr is available under the [MIT Licence](LICENSE).
