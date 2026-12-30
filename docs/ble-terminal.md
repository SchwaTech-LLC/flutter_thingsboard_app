# BLE Terminal

After login and any required two-factor verification, tap the **BLE Terminal**
bubble on Home, Alarms, Devices, More, dashboards or other signed-in pages.
Drag it away from controls as needed. Tap **Scan** and choose the device.
Opening the terminal alone does not start a Bluetooth scan.

- Use the current page above the panel, or alongside it on wide screens. Drag
  the top handle to resize the bottom panel. **Expand terminal** fills the
  page area. **Dock terminal** restores the split view.
- **Minimize terminal** or system Back returns to the bubble. Its badge shows
  connection status. The app continues receiving output while minimized and
  keeps the panel size, bubble position and draft as you navigate between pages.
- **More → BLE Terminal** and direct links to `/bleTerminal` use the same
  authenticated session. Navigating away leaves the connection open. Use
  **Disconnect** to end it. Logging out closes it and discards the log.
- **Clear Log** clears the output and preserves the connection and command
  history. Find it in the panel menu or the full-page app bar.
  The menu also contains copy, export, pairing help and saved buttons.

Terminal data travels directly over BLE. Output remains scrollable with the
keyboard open. The in-memory log retains the most recent 32,768 UTF-16 code
units. Export it before changing devices, logging out or closing the app.

Open **Firmware commands** next to the command field to insert an editable
command. Tap **Send** to run it. The picker offers up to four shortcuts for the
connected model, then `devName`, `restart`, `wifiDiag` and `help`. These presets
were checked against ThingsboardESP32 commit `609b88c`. Run `help` for the
complete list supported by the installed firmware.

| Model | First commands |
| --- | --- |
| GeneratorMonitor | `sensors`, `fuel`, `oil`, `gsm status` |
| AMRmini | `discoverMeter`, `netStatus`, `telemetry -t`, `tq -s` |
| Other models | Matching diagnostics such as `devInfo` or `basketStatus`, where registered |

On AMRmini, `telemetry -t` triggers a read and sends telemetry. The app never
runs a preset on selection. A model without a known shortcut gets only the
common commands.

ANSI SGR colors from device logs are displayed, including standard/bright colors,
256-color and semicolon-form RGB foreground/background colors, bold, and reset
codes. Escape sequences can span BLE notifications. Other CSI/OSC controls are
stripped; links and terminal commands are not executed. Copy and export remain
plain text. Authentication output never enters either the text or color spans.

Tap **Add button** to save a name and one command. Saving does not send it. Tap a
saved button to send through the same validated, paced writer as typed commands;
this requires an unlocked terminal. The button row scrolls horizontally. Use
**Saved command buttons** in the menu to edit or delete a button. Known
model-specific shortcuts are hidden on incompatible devices. Disconnect to
manage every saved button. Custom and shared commands remain available.
Buttons use the app's encrypted local storage and persist across reconnects, page
reopening, logouts, and app restarts. They are local to this app installation;
uninstalling or clearing app data removes them. Passkeys are never automatically
saved or copied into this editor.

## Finding the right device

ThingsboardESP32 platform 2.0.0 (TB32-152, PR #83) sends its product name in
the primary advertisement (Complete Local Name, `0x09`) and its Wi-Fi station
MAC in the scan response (128-bit Service Data, `0x21`). A native filter on
the service list would miss these devices. The app joins fields from the same
BLE identifier within one scan, in either order. It accepts exactly six bytes
for Nordic UART UUID `6E400001-B5A3-F393-E0A9-E50E24DCCA9E` and renders each
in order as two lowercase hex digits. For example, `LightOnOff` plus
`00 11 22 33 aa 05` becomes `LightOnOff-00112233aa05`, matching `devName`.

The scanner recognizes the 23 networked products in the firmware's
`platformio.ini`. Add new product names to `_TerminalScan._products` when
introducing firmware models. Earlier devices need a recognized name and a
UART service-list entry. Their advertised names may be truncated. Results
are deduplicated by OS peripheral identifier and sorted by signal strength.
The app always uses that OS identifier for GATT, including on iOS.

Android 8 or later is needed for platform 2.0 discovery through Android's
128-bit service data parser. Android 7 can still recognize legacy advertisements.
After upgrading firmware, a changed BLE address may require forgetting the
old bond in Bluetooth settings, scanning again and pairing the device.

## Pairing and sending commands

Complete the native Android/iOS pairing dialog with the device's six-digit
passkey, including its leading zero. On Android, check the notification shade
for a pairing request. Some phones, including the Redmi Note 9 Pro, show a
second notification for PIN entry after you accept the first one. Bonded
reconnects normally skip this step.
After authenticated GATT access succeeds, the app sends the configured firmware
passkey once automatically; there is no terminal passkey field or unlock button.
Commands remain disabled until both `BLE terminal unlocked` and the subsequent
`app> ` prompt arrive through notifications. A rejection stays locked without
retrying; check firmware compatibility and disconnect. A timeout disconnects.

Set `bleTerminalPasskey` to the six-digit firmware value as a JSON string in the
ignored `config/thingsboard.local.json` file and pass it via
`--dart-define-from-file`. Keep the real value out of version control. Automatic
unlock stays locked when the value is missing or malformed. The passkey is
recoverable from the built app. ThingsBoard login and native Bluetooth
authentication are still required.

Use `help` to discover commands supported by the particular firmware build.
Nothing is executed automatically. Commands are single ASCII inputs of at most
240 characters, with one LF appended. Backspace and delete bytes are accepted;
embedded CR/LF and non-ASCII pastes are rejected. Firmware echo is displayed once,
without local command echo. Asynchronous logs are part of the same stream, with
no inferred request/response boundaries.

## Implementation

- `ble_terminal_provider.dart` owns the shared session and app lifecycle for
  the fully authenticated user. `AppRoute` hosts the shared dock inside each
  signed-in page, below dialogs and above bottom navigation. Login, MFA, the
  QR scanner, required updates and the dedicated terminal have no bubble.
- `ble_terminal_transport.dart`: Android/iOS permissions, product and UART filtering,
  GATT connection/discovery, TX subscription, authenticated RX operations, MTU.
- `ble_terminal_session.dart`: Cubit state, bounded security/unlock waits,
  disconnect cleanup, sanitized transcript and up to 30 history entries.
- `terminal_parser.dart`: incremental prompts/authentication detection, CR/LF,
  destructive backspace/delete, fragmented ANSI SGR color metadata, stripping
  other CSI/OSC escape sequences, and a transcript and metadata capped at 32,768
  UTF-16 code units.
- `terminal_writer.dart`: serialized acknowledged writes, chunks capped at
  `min(20, negotiated payload)`, 60 ms pacing, cancellation of queued chunks.
- `ble_terminal_page.dart`: scan/connect, native pairing guidance, unlock status,
  full-height terminal, command history, disconnect, clear, clipboard and export.
- `saved_terminal_commands.dart`: validated command buttons in existing encrypted
  device storage, separate from session history and authentication tokens.

TX notifications are subscribed immediately after characteristic discovery.
Security is established with an **empty write with response to authenticated RX**.
This is a GATT access check that adds no UART characters. TX snapshots are never
read into the transcript. The package's iOS read API can complete from a
notification, so a concurrent TX read is unsuitable as proof of authentication.
The expected firmware exposes RX Write and TX Read/Notify; missing capabilities
produce a recoverable error. Automatic terminal unlock does not replace or bypass
the native OS pairing dialog.

Security has a 28-second overall deadline after connection. On Android, the
terminal keeps the link open if service discovery is waiting for a bond that
the peripheral started. The authenticated GATT check allows up to four
sequential attempts for completed failures. A pending operation timeout
disconnects instead of starting overlapping retries. Unlock has a 10-second
confirmation deadline. Subscription can be retried once after authenticated
access is established. Uncertain write delivery disconnects and cancels remaining
chunks; commands are never automatically resent. Each new secured connection
gets one new automatic terminal-unlock attempt.

All authentication output is hidden, including unknown messages and fragmented
passkey echoes. Only recognized status is shown outside the transcript. The
embedded passkey is never put in history or editable controls. Raw
transport exceptions are not displayed or logged. Clipboard/export use the same
sanitized transcript.

## Restarts and link loss

If an unlocked device restarts or drops its link, the terminal automatically
reconnects to the same peripheral. Up to five foreground attempts wait 0.5,
1, 2, 4 and 8 seconds respectively, in addition to connection time. Switching
apps preserves native pairing and the existing link. Pending retries resume
in the foreground. Each new link rediscovers UART, subscribes, verifies
authenticated GATT access and unlocks again. Pairing or unlock rejection
requires user action.

The terminal keeps previously received output and command history through
automatic recovery. It cannot retrieve messages emitted while disconnected.
Interrupted writes are canceled. **No command is replayed**, even if a
`restart` or `reboot` acknowledgement is lost. Verify device state before
manually resending a command whose delivery is uncertain.

**Disconnect** cancels recovery and clears authentication and command history.
Use **Reconnect** after disconnecting or exhausting retries to retry the same
device without scanning. The log survives both a manual retry and a rescan of
the same peripheral. Use **Show log** to dismiss stopped scan results.
Connecting to a different peripheral starts a fresh transcript.

## Dependency and platforms

The existing `flutter_esp_ble_prov` dependency handles provisioning, not arbitrary
UART GATT operations, and remains in use for that feature. The terminal uses the
BSD-licensed `flutter_reactive_ble` 5.4.0 compatible with Flutter 3.29 / Dart 3.7.
Newer mobile releases require Dart 3.11. The platform interface is pinned to 5.4.0
because newer releases contain Flutter configuration unsupported by this SDK.
Official documentation checked:

- https://pub.dev/packages/flutter_reactive_ble/versions/5.4.0
- https://github.com/PhilipsHue/flutter_reactive_ble/blob/v5.4.0/README.md

Android 12+ requests Nearby devices scan/connect permissions. Android 11 and
earlier requests location permission and needs enabled location services for BLE
scan. Legacy Bluetooth permissions are capped at API 30; BLE hardware is optional.
Existing location permissions remain available for app mapping/provisioning.
iOS 13+ Bluetooth descriptions are set in both Debug and Release plists; the
existing permission-handler Bluetooth macro remains enabled. No Bluetooth
background mode was added.

## Automated checks

```sh
flutter pub get
dart run intl_utils:generate
flutter analyze lib/modules/ble_terminal test/ble_terminal_test.dart test/ble_terminal_dock_test.dart test/ble_terminal_discovery_test.dart
flutter test
flutter build apk --debug --dart-define-from-file=config/thingsboard.local.json
```

Regression tests cover fragmented authentication/prompts, invalid passkeys,
secret echo suppression, terminal control sequences, bounded display, reconnect
reset, newline framing, MTU-aware serialization, queued-write cancellation,
missed banners, scan deduplication/cancellation, security/unlock timeout,
login/MFA gating and logout redirects, persistent button creation/edit/deletion,
explicit sends, failed-save recovery, and phone layouts with the keyboard open.
New localization strings use
the existing English ARB and generated `S` accessors; other locales fall back to
English until translations are supplied.

The Flutter suite covers two-packet scan reconstruction, unrelated devices,
dashboard interaction, logout while minimized, app switching, restored RX/TX,
lost restart acknowledgements, bounded retries, same-device log retention,
peripheral-initiated pairing, manual disconnect, and clearing the active log.

## Android bench results

On a Redmi Note 9 Pro running Android 11, the dashboard scanner listed one
GeneratorMonitor and one AMRmini. Both names matched `devName`, both paired
and negotiated MTU 185, and both recovered on the first automatic attempt
after a single `restart`. Each retained earlier output, showed a new prompt
and accepted another `devName`. No second PIN entry was needed.

| Board | Tester build | Terminal during restart | Android link loss to MTU negotiation |
| --- | --- | --- | --- |
| GeneratorMonitor | 1.8.3+21 | Expanded | 4.2 s |
| AMRmini D0.5.3-P2.0.0 | 1.8.3+22 | Minimized | 1.4 s |

These are individual measurements from Android GATT callbacks. They exclude
the delay before Android detected link loss and the subsequent terminal unlock.
The dashboard remained scrollable with the panel open. Dragging, resizing,
expanding, switching to More, manual reconnect and Clear Log were also checked.
Earlier GeneratorMonitor checks covered switching to Android Settings for 5 and
30 seconds and sending `sensors` and `fuel` through the command picker.

On build 1.8.3+23 the bubble appeared on Home before opening a dashboard.
The AMRmini connection, live log and unsent `netStatus` draft survived switching
between Home, Devices, Alarms and More, then entering a dashboard. Back
minimized the panel on Devices. Switching to GeneratorMonitor cleared the draft
and replaced the meter commands with generator diagnostics. Both menus fit on
the Redmi screen and `sensors` returned readings after an explicit Send.

On build 1.8.3+24 the More page scrolled above the open dock with separate
Log Out and Check for updates buttons. During one fresh GeneratorMonitor
connection Android discarded its saved bond. After pairing again, manual
disconnect and reconnect succeeded without another PIN prompt.

For TB32-143, the same Redmi running 1.8.3+24 stayed in one app process
through three consecutive GeneratorMonitor D0.10.1-P2.0.0 restarts.
Each reconnect negotiated MTU 185, unlocked and returned a fresh `devName`
response. All four responses, including the one before the first restart,
were present in the terminal after the third cycle. The crash did not recur.

Some AMRmini diagnostic lines ended early, including part of the device label
after `devName`. The longer `help` response reached its final usage line.
The firmware mirrors diagnostic logs on a best-effort basis. Check the board's
serial output for `BLE terminal dropped output events` to investigate. The
phone cannot recover unsent fragments. Forced background link loss, low MTU
and iOS still need physical testing.

## Physical Android/iOS validation required

Run each scenario on a real Android and iOS phone with the deployed ESP32
firmware. Record OS/device/firmware version and actual negotiated MTU. Use the
supplied deployed passkey without putting it in screenshots, logs or reports.

| Scenario | Expected result |
| --- | --- |
| Logged out / incomplete MFA | No bubble or login-screen entry. Direct links redirect to login or required MFA. After full login, open from a dashboard or More. Logout while minimized closes the link and clears the log. |
| Discovery | Bring two 2.0 units of the same model, a legacy unit and an unrelated UART peripheral nearby. Verify the two IDs against `devName`, including leading zeros. The legacy device appears once and unrelated devices stay hidden. |
| Dashboard | Move the bubble, dock, resize, type with the keyboard open, rotate and expand. Change a visible dashboard control while the log is visible. Minimize and reopen from More. Verify the configuration and single BLE subscription survive. |
| Restart | Send `restart` once. Watch recovery and verify the previous output remains visible. Confirm a fresh unlock and try a read-only command. Repeat with the bubble minimized, then with the device unavailable through all retries. Use Reconnect after restoring power. |
| Saved command buttons | Add without sending, restart the app, log in and reconnect. Buttons remain saved and only send when tapped after terminal unlock. Edit/delete persists too. |
| First pairing, no bond | Native passkey dialog appears; enter the exact supplied six-digit value. Confirm authenticated RX probe succeeds before the app sends one automatic unlock. Commands wait for both confirmation markers. |
| Bonded reconnect | OS may skip pairing. One automatic unlock is sent after security succeeds; commands wait for confirmation. No old command is resent. |
| Wrong OS passkey / cancel | Pairing fails/disconnects or bounded security wait ends with recovery guidance. No terminal access. |
| Firmware passkey mismatch | Fragmented `Invalid passkey` keeps terminal locked and shows a configuration error without retrying; no digits appear in display/history/copy/export. |
| Pairing timeout | Leave native dialog unanswered. Firmware disconnects at about 30 seconds; app reports a bounded security/connection error and permits a fresh scan/connect. |
| Stale bond | Reset only the device's bond according to its documented procedure. Failed phone reconnect provides guidance to forget the phone bond and pair again. |
| Missed initial banner | Delay TX subscription or connect to an already bonded device. Authenticated empty write reaches locked state without relying on banners. Separate unlock confirmation is still required. |
| Fragmented / asynchronous output | Exercise `help` and available read-only diagnostics. Test MTU 23 (20-byte payload) and a larger negotiated MTU; verify long lines, prompts, CR/LF, edits, color/OSC codes, logs interspersed with output. Firmware's 180-byte notifications must be checked for truncation at the actual MTU. |
| Disconnect during command | Move out of range or power off ESP32 during a long command. Remaining chunks stop, automatic recovery preserves history, and reconnect requires unlock. Inspect device state before manual resend because delivery is uncertain. |
| Permissions / Bluetooth off | Deny permissions, disable Bluetooth, disable location on Android <=11, then restore each. Clear guidance and a new scan recover without loops. |
| Unsupported GATT / subscription failure | A service-advertising test peripheral with missing RX/TX/properties, or failed CCC subscription, produces a recoverable error. |
| App switch / screen lock | Pair through the native dialog while the activity pauses. With the terminal unlocked, briefly switch apps and lock/unlock the screen. Verify the link stays usable or reconnects on return, with one copy of incoming output and working commands. |
| Background link loss | Force the BLE link to drop while the app is backgrounded. Restore the peripheral, return to the terminal, and verify automatic recovery, preserved transcript/history, and no command resend. Repeat with the peripheral unavailable to verify bounded retries. Tap Disconnect during recovery and verify no reconnect on the next resume. |
| Clear Log / keyboard / export | With an active session and the keyboard open, use Clear Log. Verify previous output is absent from the display, copy and export. Send a command and verify fresh output appears. Navigate away and back, then use Disconnect to close the link. |

iOS build validation requires macOS/Xcode and CocoaPods installation for the new
plugin. Unit/widget tests do not establish native MITM/Secure Connections behavior,
bond persistence, firmware queue timing or notification integrity at low MTU.
