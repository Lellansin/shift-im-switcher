# ShiftIMSwitcher

A lightweight, **non-blocking** macOS background utility written in pure Swift that lets you tap `Shift` to perform a **real system input-source switch** between a CJK input method (default: Doubao IME / 豆包输入法) and native macOS `ABC`.

## Why?

Many third-party Chinese IMEs on macOS implement "tap `Shift` to switch Chinese/English" by staying inside their own IMK process (`enMode`) while installing **synchronous, blocking `kCGHIDEventTap` (`options=0`)** hooks and repeatedly querying host applications over InputMethodKit IPC on every English keystroke. Under rapid mixed typing (e.g., typing a Pinyin prefix, tapping `Shift`, and immediately pressing `-` or symbols in Electron editors), this can stall keyboard delivery for seconds.

**ShiftIMSwitcher** preserves your exact `Shift` muscle memory while avoiding the IME's English mode altogether:

- **Zero keystroke blocking**: Uses a passive `.listenOnly` (`options=1`) `CGEventTap` on `.cgSessionEventTap`—it can never block or delay `WindowServer` event delivery.
- **True OS-level switch**: Calls `TISSelectInputSource` to toggle directly between your CJK IME and native `com.apple.keylayout.ABC`.
- **Mid-composition commit**: When tapping `Shift` while the IME candidate bar is open on screen (detected via `CGWindowListCopyWindowInfo` with `.optionOnScreenOnly`, zero Accessibility tree scraping), it posts a tagged synthetic `Return` to commit the raw ASCII buffer first, then switches to `ABC` after 25 ms.
- **Combo-safe**: `Shift + Key`, `Shift + Click`, `Shift + Scroll`, multi-modifier chords, and long-held `Shift` (> 350 ms) never trigger a switch.
- **Tiny footprint**: Single-file Swift binary, no external dependencies, ~0.0% idle CPU, runs invisibly as an `LSUIElement` LaunchAgent.

## Quick Start

### 1. Prerequisites

- macOS 14+ with Xcode Command Line Tools (`swiftc`)
- Native **ABC** (`com.apple.keylayout.ABC`) enabled in **System Settings → Keyboard → Input Sources**
- **Disable** your CJK IME's built-in "Shift to switch Chinese/English" setting so it doesn't fight with ShiftIMSwitcher

### 2. Install

```bash
git clone https://github.com/Lellansin/shift-im-switcher.git
cd shift-im-switcher
bash scripts/install.sh
```

On first launch, macOS will prompt for **Accessibility** permission:

- Open **System Settings → Privacy & Security → Accessibility**
- Enable **ShiftIMSwitcher** (from `~/Applications/ShiftIMSwitcher.app`)
- No restart required—the daemon checks every 1.5 s and attaches its `.listenOnly` event tap automatically.

### 3. Customize for Other IMEs (Optional)

First list your enabled input source IDs:

```bash
~/Applications/ShiftIMSwitcher.app/Contents/MacOS/ShiftIMSwitcher --list-sources
```

Then install with custom environment variables (example for Squirrel/Rime or Sogou):

```bash
CHINESE_ID="im.rime.inputmethod.Squirrel.Hans" \
CANDIDATE_OWNER="Squirrel,鼠须管" \
bash scripts/install.sh
```

Available options:

| Env Var / CLI Flag | Default | Description |
| --- | --- | --- |
| `ENGLISH_ID` / `--english` | `com.apple.keylayout.ABC` | Native English layout ID |
| `CHINESE_ID` / `--chinese` | `com.bytedance.inputmethod.doubaoime.pinyin` | CJK input method ID |
| `CANDIDATE_OWNER` / `--candidate-owner` | `豆包输入法,DoubaoIme` | Window owner name(s) used to detect an open candidate bar |
| `MAX_TAP_MS` / `--max-tap-ms` | `350` | Maximum solo `Shift` press duration (ms) |
| `COMMIT_DELAY_MS` / `--commit-delay-ms` | `25` | Delay between committing raw composition and switching to `ABC` (ms) |

### 4. Logs & Uninstall

Check runtime logs:

```bash
tail -f ~/.local/state/shift-im-switcher.log
```

Uninstall cleanly:

```bash
bash scripts/uninstall.sh
```

## License

[MIT](./LICENSE)
