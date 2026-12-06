# Hermes Companion App

Your phone, as a Hermes gadget. This is a clone of the [Muse Companion App](https://github.com/Franzferdinan51/MuseCompanionApp) rebuilt to talk to **Hermes** instead of Muse: the Muse link layer is being replaced with a client for the [Hermes Gadget SDK](https://github.com/Adolanium/hermes-gadget-sdk), so the app pairs with a Hermes gateway and becomes a chat endpoint for your Hermes — character on screen, hold-to-talk voice, spoken replies, and device actions the agent can run on the phone.

> **Status: port in progress.** The rebrand is done (Hermes name, look and character — see below). The backend port — a Dart Hermes gadget client in place of the Muse BLE/Noise link — is the active work, landing in stages: client core, app rewiring, gadget features (actions, approvals, voice, face), a full sweep, then a live-verified build. Until the rewiring lands, the code still contains the Muse protocol stack; it is being removed, not kept.

## The Hermes look

The Muse companion's glossy bubble UI, recolored: **deep indigo primary, gold accent**, same rounded gloss surfaces and layout. The character on stage is **Hermes' own avatar** — the face ships with your Hermes profile — over an indigo-and-gold bubble backdrop in the same style as the original's blue one.

## How it connects

The Hermes Gadget SDK adds a *gadget platform* to the Hermes gateway:

- The phone connects over **WebSocket (port 8765)** to the gateway, on a tailnet or LAN address, e.g. `ws://<your-gateway-host>:8765`.
- New devices pair with a **Hermes pairing code**: the app shows a code, you approve it in Hermes (`hermes pairing approve` or the dashboard's gadget page). No Muse account, no SDK token, no BLE.
- Each paired device is a **chat** in Hermes. You talk to the agent; replies come back as text and, on devices that speak, as audio through Hermes's own STT/TTS.
- A paired device can **answer the agent's command approvals** for its own chat (allow once or deny), receive **cards** on its screen, and advertise **device actions** (LEDs, relays, vibrate, notify, battery, camera stills) that the agent can call as tools.
- Devices that draw faces get the answering profile's face from the gateway.

Server side: install the gadget plugin from the Hermes plugin catalog (`gadget`, by Adolanium — community project, not affiliated with Nous Research) and keep the gateway running. Hermes >= 0.21.6.

## What carries over from the Muse companion

- **The character stage** — full-color character rendering with idle / listening / thinking / speaking poses, captions underneath, tap to pet, hold to talk.
- **Chat, dashboard, diagnostics, settings** screens.
- **Voice** — hold-to-record voice turns, streamed reply captions, spoken replies with volume and voice controls.
- **Phone-side capabilities** — the companion's phone command implementations (open apps, alarms, notifications, camera, and the rest) are the pool the gadget's advertised device actions are drawn from as the port lands.

## What changes vs the Muse version

| Muse Companion | Hermes Companion |
|---|---|
| Pairs with the Muse app over BLE | Pairs with a Hermes gateway over WebSocket |
| Noise_XX session, pairing transcript v5 | Hermes pairing code, approved in Hermes |
| Muse device API (`muse_api.dart`) | Hermes gadget protocol (JSON over WS :8765) |
| Muse is the agent | Hermes is the agent — the phone is its gadget |
| Facebook-blue theme, Juno the duck | Indigo/gold theme, Hermes' own avatar |

The Dart protocol port follows the working Kotlin implementation in [HermesDesktopBuddy](https://github.com/Franzferdinan51/HermesDesktopBuddy) (`GadgetProtocol.kt`, `GadgetConnection.kt`), which speaks this same SDK protocol.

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

Pairing (once the gadget client lands):

1. In the app, open Pair and enter your Hermes gateway address.
2. The app shows a pairing code.
3. Approve it in Hermes (`hermes pairing approve <code>`, or the dashboard gadget page).
4. The app connects and holds its session in a foreground service.

## Project layout

```text
app/
  lib/
    main.dart            # wiring: identity, service, executor, UI
    src/gadget/          # link layer — Muse stack being replaced by the Hermes gadget client
    app/                 # storage, presentation, captions, avatar motion and life
    ui/                  # companion, pixel stage, theme, dashboard, settings, pairing, chat, diagnostics
  android/app/src/main/kotlin/com/duckets/hermescompanion/
                         # Android bridges
  test/                  # protocol + widget tests carried from the companion
```

Package: `hermes_companion` · Android applicationId: `com.duckets.hermescompanion`

## Related projects

- [MuseCompanionApp](https://github.com/Franzferdinan51/MuseCompanionApp) — the original this is cloned from.
- [HermesDesktopBuddy](https://github.com/Franzferdinan51/HermesDesktopBuddy) — the earlier Kotlin Hermes gadget client; protocol reference for this port.
- [hermes-gadget-sdk](https://github.com/Adolanium/hermes-gadget-sdk) — the SDK and gateway plugin this app connects through. Docs: [connect a device](https://adolanium.github.io/hermes-gadget-sdk/docs/connect-hermes.html).

## License

Apache License 2.0 — see `LICENSE`. The cloned scaffold derives from the Muse Companion App; the Hermes Gadget SDK is Adolanium's, and Hermes is Nous Research's.
