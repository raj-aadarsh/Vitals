# Dependencies

This is a native Swift/SwiftUI macOS app. It has **no external packages** (no SPM, CocoaPods, Carthage, npm, or Python). It uses only Apple's built-in frameworks plus a couple of system command-line tools that ship with macOS.

Update this file whenever a new `import` is added to the code or a new system tool is shelled out to.

---

## Build environment

| Tool | Version |
|------|---------|
| Swift | 6.4.2 |
| Xcode | 27.2 |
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
| `IOKit` | Hardware access: SMC (fan + temperature), disk I/O, GPU info, lid open/closed |
| `IOKit.ps` | Power source / battery info |
| `IOKit.hid` | Lid angle (hinge sensor), read as a HID feature report |
| `AppKit` | Knowing when the panel is shown/hidden, so all updates pause while it's closed; app names (`NSRunningApplication`) |
| `CoreMediaIO` | Camera on/off (`kCMIODevicePropertyDeviceIsRunningSomewhere`) |
| `CoreAudio` | Microphone / speaker on/off, which apps use them, output device, mute |
| `AudioToolbox` | Speaker volume (`kAudioHardwareServiceDeviceProperty_VirtualMainVolume`) |
| `CoreWLAN` | Wi-Fi on/off, signal strength, link speed |
| `CoreLocation` | Location Services on/off (the system switch only; no location is ever read) |
| `LocalAuthentication` | Touch ID ready/unavailable (`canEvaluatePolicy`, never shows a prompt) |
| `SystemConfiguration` | Bluetooth on/off (`com.apple.MobileBluetooth` key in the dynamic store) |

All of these ship with macOS — nothing to install.

## Private (undocumented) APIs

| What | Functions | Notes |
|------|-----------|-------|
| Ambient light sensor | `IOHIDEventSystemClientCreate`, `IOHIDEventSystemClientSetMatching`, `IOHIDEventSystemClientCopyServices`, `IOHIDServiceClientCopyEvent`, `IOHIDEventGetFloatValue` (IOKit) | Looked up at runtime with `dlsym`. If a future macOS removes them, the Light sensor row shows "Unavailable"; the app does not crash. |

## Privacy permissions

**None needed.** The Sensors page only reads on/off status. It never turns on the camera or mic, never reads your location, and skips the Wi-Fi network name (that would need Location permission). Bluetooth is read without `IOBluetooth`/`CoreBluetooth`, which would need a Bluetooth permission.

---

## External command-line tools invoked at runtime (via `Process`)

| Tool | Path | Used for |
|------|------|----------|
| `du` | `/usr/bin/du` | Scanning storage categories (Applications, Your Files) on launch |

These are part of macOS — no install required.

---

## External packages

**None.** If a Swift Package Manager dependency is ever added, list it here with the version pin.
