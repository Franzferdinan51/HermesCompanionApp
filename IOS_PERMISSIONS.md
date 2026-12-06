# iOS Permissions Audit — HermesCompanionApp

**Date:** 2026-12-06 (stage 4 of the Hermes port)
**Status:** Info.plist updated for the Hermes app. iOS is NOT a shipped
target — Android is the release platform; this audit keeps the iOS
scaffold honest so a future iOS build does not inherit the old app's
permission story.

---

## What changed in the port

The previous version of this file audited the Muse build: BLE pairing,
Bluetooth background modes, and a Muse device on the other end. All of
that is gone. Hermes Companion pairs over **WebSocket** (Hermes Gadget
SDK, port 8765) with a pairing code approved in Hermes — there is no
Bluetooth anywhere in the app.

- Removed from `app/ios/Runner/Info.plist`: both Bluetooth usage
  descriptions, and the `bluetooth-peripheral` / `bluetooth-central`
  background modes. `audio` background mode stays (spoken replies).
- Remaining usage descriptions, all Hermes-worded: microphone
  (hold-to-talk voice), camera (show Hermes what you see), contacts
  (message people by name), calendars (scheduling help), location
  (contextual assistance), speech recognition (voice transcription).

## Permission Mapping: Android → iOS

| Android Permission | iOS Equivalent | Status | Notes |
|---|---|---|---|
| `INTERNET` / `ACCESS_NETWORK_STATE` | — | ✅ N/A | The WebSocket link needs no iOS permission |
| `FOREGROUND_SERVICE*` | `UIBackgroundModes` | ✅ Added | `audio` only; no Bluetooth modes (no BLE) |
| `POST_NOTIFICATIONS` | — | ✅ N/A | Requested at runtime, no plist key |
| `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` | — | ⚠️ No equivalent | iOS manages this automatically |
| `RECORD_AUDIO` | `NSMicrophoneUsageDescription` | ✅ Added | Hold-to-talk voice messages |
| `CAMERA` | `NSCameraUsageDescription` | ✅ Added | "Show the camera" / vision actions |
| `FLASHLIGHT` | — | ✅ N/A | Part of camera on iOS |
| `MODIFY_AUDIO_SETTINGS` | — | ✅ N/A | Handled via AVAudioSession |
| `ACCESS_COARSE/FINE_LOCATION` | `NSLocationWhenInUseUsageDescription` | ✅ Added | Contextual assistance |
| `READ_CONTACTS` | `NSContactsUsageDescription` | ✅ Added | Message by name |
| `READ_CALENDAR` | `NSCalendarsUsageDescription` | ✅ Added | Scheduling help |
| `READ_SMS` / `SEND_SMS` | — | ❌ **BLOCKED** | **iOS does not allow SMS access. Ever.** See below |
| `CALL_PHONE` | — | ✅ N/A | iOS uses `tel:` URLs, no permission needed |
| `SET_ALARM` | — | ⚠️ No equivalent | No iOS API for setting alarms |
| `VIBRATE` | — | ✅ N/A | No permission needed |
| `WAKE_LOCK` | — | ⚠️ No equivalent | Use `UIApplication.shared.isIdleTimerDisabled` |
| `ACCESS_WIFI_STATE` | — | ✅ N/A | No permission needed |
| `ACCESS_NOTIFICATION_POLICY` | — | ⚠️ No equivalent | iOS handles Do Not Disturb |
| `WRITE_SETTINGS` | — | ⚠️ No equivalent | iOS sandboxes all settings |

## Critical iOS Limitations

### 1. SMS — HARD BLOCKED ❌
**Android:** App can read SMS (`READ_SMS`) and send SMS (`SEND_SMS`).
**iOS:** Apple provides **zero** API for reading or sending SMS. This is
a platform policy, not a technical limitation. The phone bridge throws a
clear `PhoneActionException` on iOS explaining the limitation, and the
SMS permission button is hidden on iOS in Settings.

### 2. Background execution — RESTRICTED ⚠️
**Android:** A foreground service keeps the gadget WebSocket session
alive indefinitely.
**iOS:** No equivalent. The `audio` background mode helps while spoken
replies play, but iOS may suspend the app and drop the socket; the
client's reconnect backoff (1s → 60s) is the mitigation.

### 3. Battery Optimizations — NO EQUIVALENT ⚠️
**Android:** Can request exemption from Doze.
**iOS:** No API. iOS decides.

### 4. Phone Calls — DIFFERENT MODEL ✅
**Android:** `CALL_PHONE` permission, direct dial.
**iOS:** No permission needed. Use the `tel:` URL scheme, which prompts
the user — arguably better UX, since the user confirms each call.

## Future Work (only if an iOS build is ever scheduled)
- [ ] Verify the WebSocket session survives backgrounding on a physical iPhone
- [ ] Test camera/microphone permission flows
- [ ] Consider CallKit for better phone integration
- [ ] Evaluate PushKit for background wake
