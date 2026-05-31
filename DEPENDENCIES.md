# Dependencies

This is a native Swift/SwiftUI macOS app. It has **no external packages** (no SPM, CocoaPods, Carthage, npm, or Python). It uses only Apple's built-in frameworks plus a couple of system command-line tools that ship with macOS.

Update this file whenever a new `import` is added to the code or a new system tool is shelled out to.

---

## Build environment

| Tool | Version |
|------|---------|
| Swift | 6.3.2 |
| Xcode | 26.5 |
| Swift language mode | 5.0 |
| macOS deployment target | 26.5 |

## Project build settings worth remembering

- **`ENABLE_APP_SANDBOX = NO`** — required. The app reads the SMC via IOKit, and the sandbox blocks that access. Do **not** turn the sandbox back on or fan/temperature will stop working.

---

## Apple frameworks used (`import` statements in code)

| Framework | Why it's used |
|-----------|----------------|
| `SwiftUI` | All UI (the menu bar window, detail views, charts) |
| `Foundation` | Strings, dates, file system, Process, basic types |
| `Combine` | `@Published` / `ObservableObject` reactivity |
| `CoreGraphics` | Display refresh rate (`CGDisplayCopyDisplayMode`) |
| `Darwin` | Low-level POSIX calls: `statfs`, `sysctl`, `host_statistics`, `host_processor_info` (CPU/RAM stats) |
| `IOKit` | Hardware access: SMC (fan + temperature), disk I/O, GPU info |
| `IOKit.ps` | Power source / battery info |

All of these ship with macOS — nothing to install.

---

## External command-line tools invoked at runtime (via `Process`)

| Tool | Path | Used for |
|------|------|----------|
| `du` | `/usr/bin/du` | Scanning storage categories (Applications, Your Files) on launch |

These are part of macOS — no install required.

---

## External packages

**None.** If a Swift Package Manager dependency is ever added, list it here with the version pin.
