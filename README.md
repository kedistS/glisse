# Glissé Local

Slide one finger up or down the left edge of your Mac's trackpad to adjust
brightness, or use the right edge for volume. Start directly at the edge.
The app lives in the menu bar and processes gestures on your Mac.

Glissé Local keeps the Glissé controls and blocks direct network access for
the app process. Every app and command-line launch applies this restriction
before starting. If the policy fails to load, the program exits.

## Quick start

Open Terminal in the downloaded project folder and run

```sh
make run
```

Glissé builds locally, installs in `~/Applications` on a new Mac and opens
in the menu bar. If you need Swift 6 and Make, install Apple's Command Line
Tools with `xcode-select --install` first.

Look for the sliders icon. Click **Done** in the first-launch guide to
start with brightness and volume, or set up optional features there.
The app holds the pointer while you slide. The edge light reaches the bottom at
0% and the top at 100%. Open **Settings → Effects** for colors and previews.
Launch at Login is off by default.

| Component | Local edition |
| --- | --- |
| Bundle | `Glissé Local.app` |
| Process and executable | `GlisseLocal` |
| Bundle identifier and preferences | `local.glisse.Trackpad` |

The local edition starts with fresh preferences. It does not import earlier
versions' settings or permissions.

---

## Contents

- [What it does](#what-it-does)
- [Requirements](#requirements)
- [Building](#building)
- [Installing](#installing)
- [Permissions](#permissions)
- [Terminal modes](#terminal-modes)
- [Top edge playback](#top-edge-playback)
- [Bottom edge playback](#bottom-edge-playback)
- [Settings](#settings)
- [Architecture](#architecture)
- [Private APIs](#private-apis)
- [Local network policy](#local-network-policy)
- [External monitors](#external-monitors)
- [Known limitations](#known-limitations)
- [Troubleshooting](#troubleshooting)
- [Project layout](#project-layout)
- [License](#license)

---

## What it does

| Feature | Default | Notes |
| --- | --- | --- |
| Left edge → brightness | on | Real backlight, not a gamma trick or an overlay |
| Right edge → volume | on | Follows the current output device |
| Side taps | on | Tap halfway up either edge to toggle mute or brightness. |
| Relative control | slides | Vertical motion adjusts the current value. |
| Top edge playback | on | Swipe for the previous or next item. Tap the center for Picture in Picture when available. |
| Bottom edge playback | on | Swipe to jump 10 seconds, then hold to skip faster. Tap once to play or pause. |
| Edge effects | Glow | Choose Glow, Ripple, Sparks or Off, with independent brightness and volume colors. |
| Haptic feedback | on, Medium | Ticks on value progress, not per input frame. Off / Light / Medium / Strong. Driven through `MTActuator`, because the public API is silent for a background app. |
| Pause while typing | off | Available when keyboard monitoring is already authorized |
| Fine control | off | Same gesture, much smaller change |
| Swap sides | off | Left ↔ right |
| Bottom quarter only | off | Gestures may only *start* in the lower quarter of the edge |
| Hold pointer | automatic | Begins on an eligible edge touch and ends on lift or rejection |
| Three-finger tap = middle click | off | Deliberate tap only; three-finger swipes are left to macOS |
| Modifier requirement | none | Hold or toggle Control / Option / Command / Shift / Fn |
| Launch at login | off | Enable from the menu using `SMAppService` |

### Side taps

Tap once in the middle third of either side edge and lift your finger.

- **Right edge (volume)** toggles mute while preserving the output volume.
- **Left edge (brightness)** goes to 100% from a lower level. Tap again
  to dim to 6.25%, one step above black. The next tap returns to full.

The shortcuts follow **Swap sides** and the assigned controls. They respect
the modifier and typing settings. **Only start in the bottom quarter**
disables middle taps. Sliding through the middle still adjusts the level
normally, including the full range down to zero.

### Side slider activation

A slide starts when the finger meets all six conditions below.

1. **begins** inside the edge strip (default: outer 8% of the width),
2. satisfies the modifier requirement at that moment,
3. is not inside the typing-suppression window,
4. then moves vertically by at least ~1.1% of the trackpad height,
5. without wandering sideways by more than ~4.5% first,
6. is the only finger on the device.

A touch that starts in the middle and travels to the edge can **never** activate
the slider, for its whole life. That single rule removes most false positives, and
it is covered by unit tests.

---

## Requirements

- macOS 13 Ventura or later. Developed and verified on **macOS 27.0 (26A5416b)**.
- Apple Silicon or Intel Mac with a Force Touch trackpad or a Magic Trackpad.
  Haptics are silently skipped on hardware without an actuator.
- To build: Swift 6 toolchain. **Xcode is not required** — the Command Line Tools
  are enough (`xcode-select --install`). A full Xcode is only needed to run the
  unit tests, because `XCTest` does not ship with the Command Line Tools.

---

## Building

In the repository root, choose the build you want.

```bash
make            # debug build  -> build/Glissé Local.app
make release    # optimised    -> dist/Glissé Local.app
```

`make` compiles the SwiftPM package and assembles a real `.app` bundle
(`LSUIElement`, `Info.plist`, icon, local code signature). Launch at Login requires the bundle.

Other targets:

```bash
make run        # install or update the release build and open it
make check      # local policy and simulated gesture checks (no Xcode needed)
make verify     # check the bundle in dist/ after `make release`
make test       # unit + fuzz tests (needs Xcode for XCTest)
make probe      # capability report
make diagnose   # live trackpad coordinates
make icon       # regenerate Resources/AppIcon.icns from code
make dmg        # dist/Glissé Local.dmg (run `make release` first)
make clean
```

### If Xcode is installed but not selected

`swift build` works with the Command Line Tools, but `swift test` needs `XCTest`.
The `Makefile` picks up `/Applications/Xcode.app` or `/Applications/Xcode-beta.app`
automatically. To do it by hand:

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

### Opening in Xcode

```bash
open Package.swift
```

There is no `.xcodeproj`. Xcode opens SwiftPM packages directly, and a generated
project file would be one more thing to keep in sync.

### Signing

Release builds reuse the **Glisse Local Signing** identity in your login
Keychain when available. Without that identity, builds use a temporary
signature that can invalidate PiP access when the code changes. Changing
signing identities can require you to approve the new app once. To select
a different identity, run `make release CODESIGN_IDENTITY="Your signing identity"`.

To create a local identity explicitly, run `make signing-identity` once.
This adds a self-signed certificate and a non-exportable private key
to your login Keychain without changing trust settings. Only use that
identity for builds you trust. Debug builds use temporary signatures.

---

## Installing

Use `make run` again to update. It checks the new signature and starts
the executable before replacing the current app. If the new app fails to
launch, the installer restores the previous copy. Your preferences stay
in place. An unchanged, verified build can reopen without signing again.

The installer reuses a running Glissé Local installation or looks for one
in your Applications folders and registered apps. An old build from this
checkout's `build/` or `dist/` moves to Trash after the installed copy
starts. You can run `make clean` without removing a normal installation.
For a separate bundle to distribute, use `make release`.

People installing a finished app do not need the signing key or build tools.
Keep the signing identity and bundle identifier consistent across releases.
A local self-signed build can be blocked on another Mac. For normal
distribution outside the Mac App Store, use [Developer ID signing and
notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).
Signing an app never grants it the recipient’s privacy permissions.

To uninstall, turn off Launch at Login, quit the app and remove the bundle.
Revoke optional permissions in System Settings. To discard the settings
as well, use `defaults delete local.glisse.Trackpad`.

---

## Permissions

When you open the app for the first time, the Permissions guide explains
each optional feature. Choose **Set Up** beside a feature or click **Done**
to skip setup. Closing the window also dismisses it. Glissé remembers
that it showed the guide for your Mac account. Relaunching, updating,
resetting gesture settings or declining access does not reopen it.
To review access later, select **Permissions…** from the Glissé menu.

Volume, brightness, haptics, pointer hold, the colored lights and basic
playback gestures work without granting access on the default touch source.
Glissé never collects a password. macOS may require separate confirmations
for different changes. **Show App in Finder** locates the running copy.

| Optional feature | How to set it up |
| --- | --- |
| Picture in Picture | In **Privacy & Security → System & App Protection Override** on macOS 27.3 or later, add Glissé Local with **+**. Click **Choose Apps** and select the players you trust. [Choose At Any Time for each player](https://support.apple.com/en-us/149699) to avoid repeated requests. Older systems use **Accessibility**. |
| Pause while typing and toggle modifiers | In [Input Monitoring](https://support.apple.com/guide/mac-help/mchl4cedafb6/mac), add and enable Glissé Local. Enable the feature in **Settings → Gestures**. Holding a modifier works without monitoring. The optional AppKit touch source also needs permission to listen for input. |
| Three-finger middle click | Sending mouse clicks may require control of your entire Mac. Review **System & App Protection Override** or **Accessibility** before allowing this, then enable the gesture in **Settings → Gestures**. This broader access is unnecessary for PiP alone. |
| Launch at login | Click **Enable** in the guide or use the menu toggle. If macOS asks for approval, open **General → Login Items**. Glissé leaves pending or declined requests alone. |

Return to the guide to refresh its status or click **Refresh**. Settings
and permission checks stay local. No permissions transfer between users.

When enabled, the keyboard listener uses timing and modifier state. It does
not extract typed characters. Diagnostics can include key counts and device
and touch information. Its Copy button and selected-text copy use
the [current-device clipboard option](https://developer.apple.com/documentation/appkit/nspasteboard/contentsoptions/currenthostonly).

---

## Terminal modes

The following examples use the separate bundle produced by `make release`.

```bash
cd "dist/Glissé Local.app/Contents/MacOS"
./GlisseLocal --probe        # local devices, displays and audio
./GlisseLocal --selftest     # changes real volume/brightness, then restores them
./GlisseLocal --diagnose     # live normalised touch coordinates
./GlisseLocal --haptictest   # fire every actuation pattern in turn, labelled
./GlisseLocal --login-item status  # also accepts enable or disable
```

`--diagnose` is the one to use if a gesture feels wrong. It prints, per contact,
the device, touch id, phase, normalised x/y, vertical travel and pressure, plus
which edge strip the finger is in and any resulting delta. After 10 seconds it
prints the resolved `MTTouch` byte layout and the verdict of the vertical-axis
check.

---

### Top edge playback

Use one finger in the top 9.5% of the trackpad.

| Gesture | Request | Lavender light |
| --- | --- | --- |
| Swipe left anywhere | Previous item | Top left |
| Tap the middle third once | Enter Picture in Picture | Top center |
| Swipe right anywhere | Next item | Top right |

A swipe changes one item, even if you keep holding. Lift before swiping
again. The active media player decides what previous and next mean. The
commands can also change songs if an audio player owns the media session.
Vertical slides at the corners still control brightness and volume.

Start a video and tap the top center. Glissé checks the front window’s
toolbar first for a visible, enabled Picture-in-Picture button. This can
include a Safari extension you already use. Keep its icon visible in the
toolbar. Glissé uses the existing button with its current permissions.
It never installs an extension or changes the page zoom.

When the button is available, Glissé presses it once and skips the other
controls. Open **Diagnostics…** immediately after tapping to check whether
the playback line says **Picture in Picture: toolbar button**. This records
a successful press. The player or extension handles the video transition.

Without a matching toolbar button, Glissé checks the player controls,
video actions and menus as before. Hover over the video if the controls
are hidden. Glissé does not search web documents or send keyboard shortcuts.

- **Check Glissé access in Settings** means macOS does not recognize a
  grant for this build. On macOS 27.3 or later, open **System Settings →
  Privacy & Security → System & App Protection Override**. If an old
  Glissé entry is still listed after a signing change, select it and
  click **−**. Click **+**, select the current **Glissé Local.app**, then
  [choose individual apps](https://support.apple.com/en-us/149699) and
  select **At Any Time** for the video apps you want Glissé to control.
  On older systems use **Privacy & Security → Accessibility**.
- **Allow Glissé for this app** means that Glissé has limited access.
  Use the info button beside **Glissé Local** to review the allowed apps.
  Glissé checks again when you tap and never requests extra access.
- **No PiP control found** means Glissé could not use a control. Try
  revealing the player controls first. Custom or unlabeled buttons and
  controls that the app does not expose through accessibility can still
  require a manual click.

Turn **Top Edge Playback** on or off in the menu bar. In **Settings → General**,
use either edge’s **Preview** to see the effects without controlling playback.
Use **Settings → Effects** to customize the top and bottom colors separately.

### Bottom edge playback

Start a video in your browser or player. Use one finger anywhere along the
bottom 9.5% of the trackpad. The whole strip accepts every gesture.

| Gesture | Request to the active player | Pink effect on screen |
| --- | --- | --- |
| Swipe left | Back 10 seconds | Bottom left |
| Tap once | Play or pause | Bottom center |
| Swipe right | Forward 10 seconds | Bottom right |

For a single jump, swipe and lift. For a bigger jump, swipe and leave your
finger resting on the strip. After 0.6 seconds, Glissé repeats the same
10-second skip faster and faster, up to five times a second. **Lift to stop.**
Holding without swiping does nothing. The pink badge totals the jumps
accepted by macOS. The actual distance can be shorter near the start or
end of a video.

If the player reports a command failure on the initial jump, Glissé tries
once more after 0.15 seconds. **Couldn’t skip** means this swipe has stopped.
Resume the video in its player and start a fresh swipe. A timeout, a failed
repeat or a play/pause tap never triggers an automatic retry.

You can feel a tick with each jump. Use **Settings → Feedback → Test Haptics**
to try the selected strength. At either corner, a vertical slide still
adjusts the side control. Glissé holds the pointer in place during the gesture.
If macOS Tap to Click is enabled, macOS can also interpret taps as clicks.

Use **Bottom Edge Playback** in the menu bar or **Settings → General** to
turn this on or off. Set **Edge Effects → Off** to hide visual feedback.

Glissé sends commands to the current macOS media session, which can also
be audio. Players decide which commands they support. A live stream or a
player without seeking may ignore the interval. A bottom swipe never
switches items. Glissé does not send keystrokes or read media titles.
Open **Diagnostics…** to see the last request. Acceptance by macOS does
not guarantee that a player acted on it.

### Edge effects

Use **Edge Effects** in the menu bar to choose **Glow**, **Ripple**, **Sparks**
or **Off**. Use **Settings → Effects** to customize all four colors and
the intensity. The top and bottom previews each show three positions
without sending playback commands. **Reset Effects** restores amber for
brightness, cyan for volume, lavender for the top and pink for the bottom
with Glow at 75%.

Each side light follows the level along the full height of the screen. Its center
sits at the bottom for 0%, halfway up for 50% and at the top for 100%.
The effect ignores clicks and fades after adjustments. Reduce Motion uses
a simple glow at the current level.

The pointer stays in place from the first eligible touch. Lifting, moving
sideways before activation or adding a second finger releases it. A watchdog
also releases it if touch frames stop arriving.

### Settings

The menu bar contains common switches. Settings has six tabs
(**General**, **Gestures**, **Feedback**, **Effects**, **Displays**, **Advanced**).
**Diagnostics…** opens a live text dump — touch source, resolved private-struct
layout, gesture numbers, audio device, display backends and edge lighting. That
window refreshes twice a second while open and stops the moment it closes.

Everything lives in `UserDefaults` under one key (`settings.v1`) as JSON, read
and written in exactly one place (`SettingsStore`). Settings written by an older
build are merged over the current defaults key by key, so adding a preference
never wipes the others.

---

## Architecture

```
                  ┌─────────────────────┐
                  │ Raw trackpad device │
                  └──────────┬──────────┘
                             │  MultitouchSupport (private)   ← primary
                             │  NSTouch via CGEventTap        ← fallback
                             ▼
                     TrackpadManager            picks + recovers a source
                             │  TrackpadFrame (Sendable value type)
                             ▼
                    EdgeGestureEngine           pure state machine, no I/O
                             │  IDLE → CANDIDATE → ACTIVE → ENDING → IDLE
                             │  EdgeAction.volume / .brightness (relative delta)
              ┌──────────────┴───────────────┐
              ▼                              ▼
      CoreAudioVolumeController      BrightnessController
              │                              │
              ▼                    ┌─────────┴──────────┐
          Core Audio               ▼                    ▼
       ('vmvc' → 'volm'    DisplayServices          DDC/CI VCP 0x10
        → per-channel)     (built-in panel)      (external, coalesced)
              │                              │
              └──────────────┬───────────────┘
                             ▼
                     resulting value
                             │
                   ┌─────────┴────────┐
                   ▼                  ▼
             Edge effect            Haptics
             (main thread)       (detent-gated)
```

Supporting services:

```
KeyboardMonitor ──▶ TypingSuppressionService ──▶ gesture eligibility
ModifierMonitor ──▶ gesture eligibility (hold mode reads NSEvent.modifierFlags
                    directly, so it needs no permission)
AppLifecycleObserver ──▶ TrackpadManager · DisplayManager · volume cache · cursor
TerminationGuard ──▶ clean shutdown on SIGTERM/SIGINT/SIGHUP
SettingsStore ──▶ menu bar · gesture engine · every service
```

### Threading

```
touch source thread (~125 Hz)
      │   hand off an immutable frame, nothing else
      ▼
serial gesture queue (.userInteractive)
      │   engine step → value arithmetic → hardware write
      ├──▶ DisplayServices / Core Audio   fast, synchronous
      ├──▶ DDC coalescer queue            slow, never blocks the gesture
      ├──▶ Edge lighting (rendered on demand at up to 60 Hz)
      └──▶ haptics (only when a detent changes)
```

Backpressure is handled by **dropping** frames, not queueing them: at most three
may be in flight. A stale finger position is worth less than low latency, and an
unbounded queue would turn one slow write into growing lag.

Two design notes that deviate from an obvious reading of the spec, with reasons:

- **`DisplayManager` is a lock-protected class, not an actor.** The gesture path
  needs a display's capabilities *synchronously* while deciding where to send a
  delta. Awaiting an actor there would add a hop and jitter to the one code path
  that has to stay under ~16 ms. The expensive part (probing DDC, ~100 ms per
  monitor) runs on a utility queue and only on reconfiguration.
- **Swift language mode 5, not 6.** The Swift 6.4 compiler is used, but strict
  data-race checking is not enabled. The raw `MultitouchSupport` and
  `CGEventTap` callbacks cross non-`Sendable` C
  boundaries. Isolation is instead enforced narrowly and explicitly — the pure
  gesture core is `Sendable` end to end and unit tested, everything touching
  AppKit is `@MainActor`, and the raw callback paths only touch value types plus
  one lock.

---

## Private APIs

Every private symbol is resolved with `dlopen`/`dlsym` at runtime, never linked.
A symbol that disappears in a future macOS release degrades that one feature to
"unavailable"; it cannot cause a launch-time `dyld` abort. All of it lives in
`Sources/GlissePrivate/`, behind protocols, so the rest of the app is unaware.

| Framework | Symbols | Why there is no alternative |
| --- | --- | --- |
| `MediaRemote` | `MRMediaRemoteSendCommandToApp` | Sends previous, next, play/pause and 10-second skip commands to the current session. Playback controls may be unavailable on future macOS versions. |
| `MultitouchSupport` | `MTDeviceCreateList`, `MTRegisterContactFrameCallbackWithRefcon`, `MTUnregisterContactFrameCallback`, `MTDeviceStart/Stop`, `MTDeviceIsBuiltIn`, `MTDeviceGetDeviceID/FamilyID/GUID`, `MTDeviceGetSensorSurfaceDimensions`, `MTDeviceGetSensorDimensions`, `MTDeviceIsAlive/IsRunning/IsOpaqueSurface` | macOS exposes trackpad contacts publicly only via `NSTouch`, which is delivered to the *focused* app. A background utility has no public way to see raw contacts. |
| `MultitouchSupport` (actuator) | `MTActuatorCreateFromDeviceID`, `MTActuatorOpen/Close/IsOpen`, `MTActuatorActuate` | `NSHapticFeedbackManager.defaultPerformer` produces nothing from an `LSUIElement` accessory app that is never the active application — measured, not assumed. Its own documentation scopes it to "user actions in your app". No public alternative exists, and it is also the only source of more than one feedback firmness. |
| `DisplayServices` | `DisplayServicesGetBrightness`, `DisplayServicesSetBrightness`, `DisplayServicesCanChangeBrightness`, `DisplayServicesGet/SetLinearBrightness` | No public API sets the built-in backlight. `IODisplaySetFloatParameter` worked on Intel; the Apple Silicon backlight is not an `IODisplay` parameter. |
| `CoreDisplay` | `CoreDisplay_Display_Get/SetUserBrightness` | Fallback only, and only after being cross-checked against `DisplayServices` (see below). |
| `IOKit` (undeclared) | `IOAVServiceCreateWithService`, `IOAVServiceReadI2C`, `IOAVServiceWriteI2C` | The only way to reach a monitor's I2C channel on Apple Silicon. macOS has no external-brightness API at all. |

### The `MTTouch` problem, and how it is handled

`MTTouch`'s layout is not published and has changed size across releases. Swift
never sees it. The Objective-C bridge parses it into `ESRawTouch` — a struct we
own — through a byte layout that is **validated at runtime**, not assumed:

- The canonical layout (stride 96, timestamp at +8, path index +16, state +20,
  normalised position +32) is the starting point.
- Every frame is scored: state must be 1–8, path index 0–128, normalised x/y
  within −0.15…1.15, size finite and sane, per-contact timestamp within 2 s of
  the frame timestamp.
- A frame with **two or more** contacts that parses cleanly is real
  corroboration, because a wrong stride would misalign contact 2 onward. Three
  such frames promote the layout from *assumed* to *validated*.
- Repeated failures trigger a bounded re-derivation: the timestamp offset is
  located by matching the known frame timestamp, then stride × position-offset
  candidates are scored.
- If that also fails, the bridge reports layout failure and `TrackpadManager`
  switches to the public `NSTouch` source. Gestures keep working.
- `x`/`y` are clamped to 0…1 before anything downstream sees them.

On macOS 27.0 / M2 Pro this reports `validated, stride=96` after a few seconds of
normal use. The `--diagnose` output includes a hex dump of the last frame so the
layout can be re-derived by hand if a future release ever breaks the validator.

### Measured behaviour that contradicts the obvious implementation

Three things were verified on hardware and changed the design:

1. **`MTDeviceIsAlive` returns `false` before `MTDeviceStart`.** Using it as an
   enumeration filter discards every device, and the app silently falls back to
   the public touch source. It is not used as a filter.
2. **`CoreDisplay_Display_GetUserBrightness` returns a constant `1.0`** on this
   machine regardless of the real backlight, and `SetUserBrightness` has no
   observable effect. So CoreDisplay is a *fallback only*, gated behind a probe
   that cross-checks it against `DisplayServices` and rejects it if they disagree
   by more than 0.10.
3. **`MTDeviceGetGUID` does not return a real UUID** — it returns the device ID
   in the first byte and zeros for the rest. Session keys use `MTDeviceGetDeviceID`
   instead, which is stable across sleep and replug.

`DisplayServicesBrightnessChanged` and `DisplayServicesGetBrightnessRange` do not
exist on macOS 27.0. They are looked up optionally and skipped; the only visible
consequence is that the Control Centre brightness slider may lag behind until it
is reopened.

---

## Local network policy

[GlisseMain.swift](Sources/GlisseKit/App/GlisseMain.swift) calls
[GLRequireLocalExecution](Sources/GlissePrivate/GLNetworkPolicy.c) before
choosing a mode. The policy applies to this process, including launches at
login. It leaves the system firewall and other apps unchanged. On failure,
the process exits with status 78.

Apple documents [Accessibility restrictions in App Sandbox](https://developer.apple.com/documentation/security/protecting-user-data-with-app-sandbox).
Glissé Local uses a network-specific process policy. The underlying
`sandbox_init` interface is deprecated. A future macOS release could
prevent the app from starting. This policy limits direct networking only.
It does not isolate file access or control other apps, system services,
folder syncing or device backups.

Run `make check-network` to test the same policy against IPv4 and IPv6
loopback addresses. The checks require permission errors for TCP and UDP
binding and outbound operations. They contact no external host. Run
`make check-features` for simulated gesture and settings checks. Neither
check changes volume, brightness or system input.

---

## External monitors

External brightness uses DDC/CI, writing VCP feature `0x10`. On Apple Silicon
this goes through `IOAVService`; on Intel through `IOI2CSendRequest`.

Three protections, because monitors are the least reliable thing here:

1. **Capability probe once per display, cached.** A monitor that never answers a
   VCP `0x10` read is marked unsupported and left alone forever.
2. **The native maximum is read from the monitor.** Assuming 100 is the classic
   DDC bug — panels use 20, 100, 255 and other values. Writing 100 to a 20-max
   monitor either clips or is rejected.
3. **A circuit breaker.** Three consecutive failures suspend that display for
   2 s, then 5, 15, 30, 60 s. One success resets it. A dead monitor is never
   hammered at trackpad-frame frequency, and a monitor that recovers after a dock
   reconnect is retried within a minute.

Writes are coalesced with an 18 ms trailing edge on a serial queue, so a sweep
produces at most ~55 writes per second and always lands on the final value. The
gesture thread never waits on I2C.

> **This path is implemented but not verified on hardware.** No external display
> was available. The framing follows the DDC/CI spec and the reply parser scans
> for the `Get VCP Feature Reply` body rather than assuming a fixed offset, but
> treat external-monitor brightness as untested until you try it. `--probe`
> reports which transport resolved and how each display was matched to its I2C
> channel (`edid`, `serial` or `index` — `index` is a positional guess and is
> labelled as such).

---

## Known limitations

- **`NSHapticFeedbackManager` is silent for this app.** It produces nothing from a
  background accessory app, so haptics go through `MTActuator`. The public API
  remains as a fallback for hardware where the actuator cannot be opened, but on a
  MacBook it will not be the code path in use.
- **The Light/Medium/Strong actuation mapping is unconfirmed by feel.** The driver
  returns success for all eight patterns and firmness is not measurable from
  software. `--haptictest` exists to calibrate it.
- **External-monitor brightness is unverified.** See above.
- **Magic Trackpad is unverified.** Only the built-in trackpad was available.
  Device enumeration, per-device gesture sessions and hot-plug handling are all
  implemented and the code paths are exercised, but no second physical device was
  tested.
- **Intel Macs are unverified.** The Intel code paths (`IODisplay` brightness,
  `IOI2CSendRequest` DDC) are implemented and compile, but this was built and run
  only on Apple Silicon.
- **Sleep/wake recovery is verified indirectly.** `--selftest` performs five full
  teardown-and-re-register cycles of the `MultitouchSupport` callbacks — which is
  the exact action that recovery performs, and the step that historically breaks —
  plus a stop/start rebuild, audio cache invalidation and display re-enumeration.
  All pass. An actual lid-close cycle has not been performed; see
  `docs/QA-CHECKLIST.md`.
- **Toggle-mode modifiers fire on any press of that key**, including when it is
  being used as part of a shortcut. Hold mode has no such ambiguity, which is why
  it is the recommended choice.
- **Fn in toggle mode** is unreliable on some third-party keyboards, which never
  report `maskSecondaryFn`. It is offered but not the default.
- **Only one finger may drive a slider.** A resting thumb ends the gesture. This
  is deliberate — it is the cheapest defence against false activation — but if you
  habitually rest a thumb near the edge you may find gestures cut short.
- **The Control Centre brightness slider can lag** until reopened, because
  `DisplayServicesBrightnessChanged` no longer exists on macOS 27.
- **Volume follows the system output device**, so if that device has no volume
  control (some HDMI sinks, some aggregate devices) the right edge does nothing.
  The menu says which device is active and whether it is controllable.
- **`--diagnose` and `--probe` print a line from Apple's own framework**
  (`*** Recognized (0x6d) family***`). That is `MultitouchSupport` writing to
  stdout, not Glissé.

---

## Troubleshooting

**Glissé Local exits immediately.**
Run `make verify` after `make release`. An exit status of 78 means the
network policy could not be applied. Use a normal macOS Terminal session
to run `make check-network`. A process already running under another sandbox
may be unable to apply this restriction.

**Sliding works but the lights are missing.**
Choose **Edge Effects → Glow** and try **Settings → Effects → Preview**.
Raise the intensity if the light is hard to see against your desktop.

**Nothing happens when I slide.**
Open **Diagnostics…**. Check, in order: `active source` is not `none`;
`devices` is at least 1; `MTTouch layout` is `validated` or `assumed`, not
`FAILED`; `frames processed` climbs while you touch the trackpad. Then look at
`last reject` — it names the reason the most recent contact was refused
(`not an edge`, `typing suppression`, `multi-touch`, `horizontal motion`,
`outside bottom region`, `modifier not satisfied`).

**It triggers when I did not mean it.**
Narrow **Settings → Advanced → Edge width** (default 8%), raise **Vertical
intent**, or turn on **Bottom quarter only**.

**It does not trigger when I do mean it.**
Widen the edge, or lower **Vertical intent**. If you are a fast typist, reduce
**Typing pause**.

**Sliding up decreases the value.**
Open **Diagnostics…** and read the *Vertical axis verification* verdict, then turn
on **Settings → Advanced → Invert vertical direction**. This should not happen —
the app verifies the axis automatically by correlating touch movement against
pointer movement, and reports `matchesContract` on tested hardware — but the
switch is there. The verdict needs roughly 10–30 seconds of ordinary pointer use
before it settles; until then it reads `undetermined`, which is not a problem.

**The pointer is stuck.**
Lift all fingers from the trackpad. The hold ends when the gesture ends or
the watchdog detects a stopped stream of touch frames. Quitting Glissé also
releases the pointer.

**Launch at Login will not stick.**
Keep the app in a stable location and enable Launch at Login explicitly. Check the state
with `--login-item status`. If it says *Needs approval*, enable Glissé in
**System Settings → General → Login Items**.

**Two middle clicks from one tap.**
Should not happen; there are two independent guards (a 300 ms re-arm in the
recogniser and a 200 ms floor in the synthesiser). Please note the exact gesture
if it does.

---

## Project layout

```text
glisse/
├── Package.swift                 SwiftPM manifest (macOS 13+)
├── Makefile                      build, bundle, sign, dmg, icon
├── README.md
├── Checks/                       network policy and simulated feature tests
├── Resources/
│   ├── Info.plist                LSUIElement, bundle id, usage strings
│   └── AppIcon.icns              generated from LogoArtwork.swift
├── Scripts/
│   ├── run.swift                 installs, verifies and opens the local app
│   ├── build.sh                  filters SwiftPM's very verbose failures
│   ├── make-icon.sh              wraps `GlisseLocal --export-icon` + iconutil
│   └── make-signing-identity.sh  optional stable local signing identity
├── docs/
│   └── QA-CHECKLIST.md           manual hardware test sheet
│
├── Sources/GlissePrivate/        ALL unsafe / private code lives here
│   ├── include/
│   │   ├── GLMultitouchTypes.h   stable GLRawTouch, layout descriptor
│   │   ├── GLMultitouchBridge.h  raw trackpad contacts
│   │   ├── GLHapticActuator.h    MTActuator; works from a background app
│   │   ├── GLBrightnessBridge.h  DisplayServices + CoreDisplay + IODisplay
│   │   └── GLDDCBridge.h         IOAVService / IOI2C transport
│   ├── GLNetworkPolicy.c         blocks direct networking on startup
│   ├── GLMultitouchBridge.m      dlsym, layout validation, frame conversion
│   ├── GLHapticActuator.m
│   ├── GLBrightnessBridge.m
│   └── GLDDCBridge.m
│
├── Sources/GlisseKit/
│   ├── App/
│   │   ├── GlisseMain.swift           entry + terminal diagnostic modes
│   │   ├── AppDelegate.swift
│   │   ├── AppCoordinator.swift       owns every service; startup order
│   │   ├── GestureCoordinator.swift   frames → hardware
│   │   ├── AppLifecycleObserver.swift sleep/wake/lock/display/session
│   │   └── TerminationGuard.swift     signal-safe shutdown
│   ├── MenuBar/
│   │   ├── StatusItemController.swift
│   │   ├── MenuBuilder.swift
│   │   ├── MenuState.swift
│   │   └── AboutWindowController.swift
│   ├── Trackpad/
│   │   ├── TrackpadTouch.swift        canonical models + coordinate contract
│   │   ├── TouchSource.swift          protocol over both sources
│   │   ├── TrackpadManager.swift      source selection + recovery
│   │   ├── AppKitTouchSource.swift    public NSTouch fallback
│   │   ├── AxisOrientationVerifier.swift  confirms +y is up, from real data
│   │   ├── Private/
│   │   │   └── MultitouchSupportTouchSource.swift
│   │   └── Gesture/
│   │       ├── EdgeGestureEngine.swift        pure state machine
│   │       ├── GestureSession.swift
│   │       ├── GestureConfiguration.swift
│   │       ├── AdjustmentMath.swift           relative delta, mute, DDC scaling
│   │       ├── PlaybackGestureRecognizer.swift
│   │       ├── ThreeFingerTapRecognizer.swift
│   │       └── TypingSuppressionService.swift
│   ├── Audio/
│   │   ├── VolumeControlling.swift
│   │   ├── CoreAudioVolumeController.swift
│   │   └── AudioDeviceObserver.swift
│   ├── Brightness/
│   │   ├── DisplayTarget.swift
│   │   ├── BrightnessController.swift
│   │   ├── DisplayManager.swift
│   │   ├── BuiltIn/DisplayServicesBrightnessBackend.swift
│   │   └── DDC/DDCBrightnessBackend.swift
│   ├── HUD/
│   │   ├── PlaybackFeedback.swift
│   │   ├── EdgeEffectController.swift  temporary click-through light
│   │   └── EdgeEffectRenderer.swift    Core Graphics drawing
│   ├── Feedback/HapticFeedbackService.swift
│   ├── Input/
│   │   ├── KeyboardMonitor.swift
│   │   ├── ModifierMonitor.swift
│   │   ├── OptionalInputAccess.swift   read-only capability checks
│   │   ├── PlaybackController.swift
│   │   ├── PictureInPicture.swift
│   │   ├── CursorController.swift
│   │   └── MiddleClickSynthesizer.swift
│   ├── Login/LoginItemManager.swift
│   ├── Preferences/
│   │   ├── AppSettings.swift
│   │   ├── SettingsStore.swift
│   │   ├── SettingsView.swift
│   │   ├── EdgeEffectSettings.swift
│   │   ├── EffectsSettingsView.swift
│   │   └── DiagnosticsWindowController.swift
│   └── Utilities/
│       ├── Branding.swift             the display name, in one place
│       ├── LogoArtwork.swift          mark + wordmark, drawn in code
│       ├── Clamp.swift
│       ├── Throttler.swift            Throttler, Coalescer, MonotonicClock
│       └── Logger.swift               OSLog categories
│
├── Sources/Glisse/main.swift
└── Tests/GlisseTests/                 149 tests
    ├── GestureTestSupport.swift
    ├── EdgeGestureEngineTests.swift   the gesture matrix
    ├── ThreeFingerTapTests.swift
    ├── GestureSessionTests.swift      + typing suppression, throttler
    ├── MappingTests.swift             volume, mute, DDC and haptics
    ├── SettingsStoreTests.swift
    └── GestureFuzzTests.swift
```

---

## Dependencies

None. Apple frameworks only: AppKit, SwiftUI (settings window only), CoreGraphics,
CoreAudio, AudioToolbox, IOKit, ApplicationServices, ServiceManagement, OSLog.

The app has no remote package dependencies, telemetry, accounts or updater.
The network test harness is a separate executable.

## License

MIT. See [LICENSE](LICENSE).

Glissé Local is based on Glissé by Helga. The original MIT copyright notice
is included with the source and the built app.
