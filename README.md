# Hermes Companion App

Your phone, as a Hermes gadget. Hermes Companion pairs your phone with a **Hermes** gateway through the [Hermes Gadget SDK](https://github.com/Adolanium/hermes-gadget-sdk) and turns it into a living endpoint for your agent: the Hermes character on screen, hold-to-talk voice, spoken replies, cards, on-device approvals, and device actions the agent can run on the phone.

> **Status: shipped and live-verified (v0.2.1, 2026-12-06).** v0.2.1 adds Hermes **profile switching**: the picker (chat + companion screens) offers every served profile (gateway config `profiles: all`), with profile thumbnails and fallback tiles; switching is confirmed by the gateway, the current profile shows on both screens, the chat survives the switch, and the last profile is restored on reconnect. Live-verified on the Moto G against the real gateway (full 15-profile roster, switches logged server-side, a default-profile chat round-trip answered after switching back). The app is fully Hermes: identity, look and character, a native Dart client for the Gadget SDK, the app rewired onto it, and the gadget feature set landed — device actions, approvals, voice both ways, profile face. The old Muse link stack (BLE, Noise, the Muse device API) is deleted, not dormant. The release build is installed on the Moto G and verified against the real gateway: pairing approved, chat round-trip answered in-app, and a gateway-invoked `device.health` action executed on the phone with its result reported back.

## The look

A glossy bubble UI in **deep indigo and gold**: rounded glass surfaces, a bubble backdrop, and the **Hermes character** on stage — the answering profile's own face, delivered by the gateway. On a fresh install the stage starts with the bundled Hermes avatar.

## How it connects

The Hermes Gadget SDK adds a *gadget platform* to the Hermes gateway:

- The phone connects over **WebSocket (port 8765)** to the gateway, on a tailnet or LAN address, e.g. `ws://<your-gateway-host>:8765`.
- New devices pair with a **Hermes pairing code**: the app shows a code, you approve it in Hermes (`hermes pairing approve` or the dashboard's gadget page).
- Each paired device is a **chat** in Hermes. You talk to the agent; replies come back as text and, on devices that speak, as audio through Hermes's own STT/TTS.
- A paired device can **answer the agent's command approvals** for its own chat (allow once or deny), receive **cards** on its screen, and advertise **device actions** (vibrate, notify, battery, camera stills, and more) that the agent can call as tools.
- Devices that draw faces get the answering profile's face from the gateway.

Server side: install the gadget plugin from the Hermes plugin catalog (`gadget`, by Adolanium — community project, not affiliated with Nous Research) and keep the gateway running. Hermes >= 0.21.6.

## Features

- **The character stage** — full-color character rendering with idle / listening / thinking / speaking poses, captions underneath, tap to pet, hold to talk.
- **Chat, dashboard, diagnostics, settings** screens.
- **Voice** — hold-to-record voice turns, streamed reply captions, spoken replies with volume and voice controls.
- **Phone-side capabilities** — a deep pool of on-phone commands (open apps, alarms, notifications, camera, USB devices, and the rest) that the gadget advertises to Hermes as device actions.
- **Session in a foreground service** — the connection holds while the app is backgrounded.

## Getting started

Prerequisites: [Flutter](https://docs.flutter.dev/get-started/install) (stable), an Android SDK, and a Hermes install with the gadget plugin enabled and its gateway running.

```bash
cd app
flutter pub get
flutter analyze
flutter test
flutter build apk --release
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

Pairing:

1. In the app, open Pair and enter your Hermes gateway address.
2. The app shows a pairing code.
3. Approve it in Hermes (`hermes pairing approve <code>`, or the dashboard gadget page).
4. The app connects and holds its session in a foreground service.

## Project layout

```text
app/
  lib/
    main.dart            # wiring: identity, service, executor, UI
    src/gadget/          # the Gadget SDK client and the phone command executor
    app/                 # storage, presentation, captions, avatar motion and life
    ui/                  # companion, pixel stage, theme, dashboard, settings, pairing, chat, diagnostics
  android/app/src/main/kotlin/com/duckets/hermescompanion/
                         # Android bridges
  test/                  # protocol + widget tests
```

Package: `hermes_companion` · Android applicationId: `com.duckets.hermescompanion`

## Related projects

- [HermesDesktopBuddy](https://github.com/Franzferdinan51/HermesDesktopBuddy) — the earlier Kotlin Hermes gadget client; protocol reference for this one.
- [hermes-gadget-sdk](https://github.com/Adolanium/hermes-gadget-sdk) — the SDK and gateway plugin this app connects through. Docs: [connect a device](https://adolanium.github.io/hermes-gadget-sdk/docs/connect-hermes.html).

## License

Apache License 2.0 — see `LICENSE`. Hermes is Nous Research's; the Hermes Gadget SDK is Adolanium's. This app was forked from the Muse Companion App (Apache 2.0).
