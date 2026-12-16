# Hermes Companion — Complete Feature Inventory (PORTING.md)

Inventory of the Flutter app as of version **0.2.1+3**, compiled by reading every
source file: `app/lib/main.dart`, `app/lib/app/*.dart`, `app/lib/src/gadget/**`,
`app/lib/ui/*.dart`, the Kotlin bridges in
`app/android/app/src/main/kotlin/com/duckets/hermescompanion/`,
`app/android/app/src/main/AndroidManifest.xml`, `app/pubspec.yaml`, `app/assets/`,
and `README.md`. This document is the porting reference: anything a reimplementation
must reproduce is listed here.

> Secrets note: **no hardcoded credential or token exists in the source.**
> All secrets (device key, OpenRouter API key, Home Assistant token, MQTT password)
> are user-entered at runtime and kept only in `flutter_secure_storage` (see §9).
> Hardcoded *addresses* do exist and are listed as defaults in §3/§12 (gateway host,
> local-TTS base URL) — they are endpoints, not credentials.

---

## 1. App identity

| Field | Value |
|---|---|
| Package (pubspec `name`) | `hermes_companion` |
| Android `applicationId` / namespace | `com.duckets.hermescompanion` |
| App label | Hermes Companion |
| Version | `0.2.1+3` (pubspec `version`; `main.dart` `_appVersion = '0.2.1'`; versionCode/versionName come from Flutter) |
| `minSdk` | **24** (comment: `model_viewer_plus` 3D WebView needs API 24+) |
| `compileSdk` / `targetSdk` | `flutter.compileSdkVersion` / `flutter.targetSdkVersion` (not pinned in the repo) |
| Java/Kotlin target | 17 (core-library desugaring enabled for `flutter_local_notifications`) |
| Release signing | debug signing config (explicit TODO in `build.gradle.kts`) |
| Dart SDK | `^3.11.1` |
| Fork origin | Forked from the Muse Companion App (Apache 2.0); old Muse link stack (BLE, Noise, Muse device API) is deleted, not dormant |
| Server requirement | Hermes ≥ 0.21.6 with the community `gadget` plugin (Hermes Gadget SDK, by Adolanium) |
| Extra Android dependency | `com.github.mik3y:usb-serial-for-android:3.7.0` via JitPack; desugar_jdk_libs 2.1.4; `flutter_inappwebview` overridden to 6.2.0-beta.3 |

Key pubspec dependencies by role: `http`, `flutter_secure_storage`, `shared_preferences`,
`path_provider`, `permission_handler` 11.4.0, `tflite_flutter`, `battery_plus`,
`crypto`, `device_info_plus`, `connectivity_plus`, `wakelock_plus`, `package_info_plus`,
`flutter_foreground_task`, `model_viewer_plus`, `sensors_plus`, `flutter_3d_controller`,
`video_player`, `audioplayers`, `webview_flutter`, `url_launcher`, `markdown`,
`flutter_markdown_plus`, `flutter_local_notifications`, `receive_sharing_intent` 1.8.1
(pinned — 1.9.0 breaks the build), `flutter_math_fork` (KaTeX), `flutter_svg`,
`google_mlkit_text_recognition`, `google_mlkit_barcode_scanning`, `mqtt_client`.

Assets bundled (pubspec `flutter.assets`): `assets/brand/hermes-logo.png`,
`assets/brand/hermes-bg-glossy.png`, `assets/avatar/hermes.png`,
`assets/js/mermaid.min.js` (~3.2 MB, offline Mermaid), and the three wake-word
TFLite models in `assets/wake_word/` (~3.6 MB total). Also on disk but **not**
declared in pubspec assets: `assets/icon.png`, `assets/icon_source_v4.png`.

Look: glossy "bubble" UI in deep indigo + gold (`hermes_theme.dart`: `HermesPage`,
`HermesBubble`, `HermesLogo`, backdrop `hermes-bg-glossy.png`), edge-to-edge
immersive-sticky system UI (MainActivity also hides system bars natively).

---

## 2. Screens

Navigation: `HomeTabs` — six tabs in an `IndexedStack` (state preserved), reached
via a slide-in drawer (`_NavDrawer`, Hermes logo + label rows) **and** a floating
vertical side-dock of circular icon buttons on the right edge. No bottom bar.
Settings (tab 5) behaves as a detail page: back returns to the previous tab and the
drawer drag gesture is disabled there. All other screens are pushed routes/modals.

### 2.1 Tabs (6)

1. **Home / Companion** (`companion_screen.dart`, tab 0, default) — the character
   stage. Header: agent/profile name, menu button, battery indicator, profile chip.
   Body: `PixelStage` portrait inside a fixed round stage (portrait and landscape
   layouts), state word, captions/status lines below, connection-status bar at the
   bottom, choice-card overlay when a card is active. Interactions: short tap =
   pet the character (bounce/happy reaction, does **not** dismiss the image);
   tap while speaking = barge-in/stop speaking; hold = hold-to-talk voice note;
   "Wake"/"Sleep" (pose) controls; buttons to Dashboard, Pairing, and the profile
   picker. Honours `keepScreenOn` via `wakelock_plus`.
2. **Chat** (`chat_screen.dart`, 2,077 lines) — full conversation UI (see §7).
   App-bar actions: profile picker, Canvas list, Live mode, "say it again"
   (re-speak last reply), search, overflow menu (pin/unpin, archive/unarchive,
   clear history). Composer: text field, slash autocomplete, mic (hold-to-talk
   with live waveform), camera, send; quick-reply chips; offline banner;
   archived placeholder; day dividers; typing dots; agent status line.
3. **Device** (`device_screen.dart`) — this phone: battery (level/charging),
   model, OS/app version (`version+build`), plus Hermes link state (connection,
   invokes seen, agent name, detail) and a Refresh button. Notes that gadget-side
   health is "served on demand through the Hermes link (`device.health`)".
4. **Activity** (`activity_screen.dart`) — newest-first chronological log
   (in-memory `ActivityLog`, 200 entries, kinds: chat / invoke / voice / photo /
   system) with kind icons, success/failure colouring, relative timestamps, and a
   Clear log action.
5. **Media** (`media_screen.dart`) — gallery derived from chat history: Photos
   grid (thumbnail tiles, tap to resend to chat) and Voice notes list (play/pause
   via `audioplayers`, resend to chat).
6. **Settings** (`settings_screen.dart`, 1,834 lines) — see §9 for every option.
   Also contains entry cards that push Dashboard, Diagnostics, Agent memory and
   Pairing, plus the Unpair action.

### 2.2 Pushed / modal screens (7 + 2 overlays)

7. **Pairing** (`pairing_screen.dart`) — wizard, §3.5. Reached from Companion and
   from Settings → Hermes link.
8. **Dashboard** (`dashboard_screen.dart`) — reTerminal-style status page: agent
   name, 180×180 `PixelStage` preview, current caption bubble; rows for Link,
   Detail, Battery, Pose, Speech volume; a **USB storage** card (live device/
   volume counts via `usb.list_devices`/`usb.list_volumes`); a **Command channel**
   card (invokes seen, results sent, last command, last result, plus plain-language
   timeout diagnosis); last 12 lines of the link log. **It is a native Flutter
   screen — not a WebView, and it loads no URL** (see §14).
9. **Diagnostics** (`diagnostics_screen.dart`) — read-only: Link card (state,
   detail, agent, registered yes/no), Device card (device name, device ID),
   Gateway address, Hermes state, app version; the full link log (monospace);
   a Copy button that assembles a bug-report dump (app/link/agent/registered/
   gateway/device + log) that explicitly never includes credentials.
10. **Memory** (`memory_screen.dart`, from Settings) — on-device agent memory
    (`agent_memory.dart`): every stored fact with source and relative time,
    expandable write history (old → new diffs per write), swipe-to-forget one
    entry (with confirmation), trash = forget everything (with confirmation).
    Header states the facts are stored only on this phone, never synced/sent.
    Storage: `<documents>/agent_memory.json` (atomic tmp+rename); limits are
    constants in the file; `promptContext()` exists but has no caller (§15).
11. **Canvas list** (`canvas_screen.dart` `CanvasListScreen`, from Chat) — list of
    canvas documents (title, type, revision, relative updated time), New document
    dialog (title + type: markdown/html/code/text/svg), rename, delete (confirm).
12. **Canvas document** (`canvas_screen.dart` `CanvasScreen`) — viewer/editor per
    type (§12.4): markdown view, code view (copy button), sandboxed HTML view
    (WebView) with a per-document network opt-in toggle ("Offline (tap to allow
    network)" / "Network access on (tap to block)", with a trust warning dialog),
    SVG view, edit → save-as-new-revision, and a **Version history** sheet/screen
    with per-version diff view and restore. Store: `<documents>/canvas/<id>.json`,
    ~40 versions/doc, atomic writes, async mutex (`canvas_store.dart`).
13. **Live** (`live_screen.dart`, from the Chat composer's Live button) —
    fullscreen hands-free conversation (§5.4): animated phase orb, "You" transcript
    panel (what Hermes heard), streaming reply text, elapsed time + turn count,
    prominent STOP, Pause/Resume, close.
14. **Profile picker** (`profile_picker.dart`) — modal bottom sheet (§3.6).
15. **Approval prompt** (`approval_prompt.dart`) — modal dialog overlay wrapping
    the whole app (`ApprovalPromptListener` is the `MaterialApp` home wrapper);
    §8. Settings also has a "Test approval popup" debug action that exercises it.

Non-screen stage widgets: `pixel_stage.dart` (the stage itself, §6),
`avatar_3d_stage.dart` and `avatar_video_stage.dart` (drop-in alternative stages,
**not wired in anywhere** — §6.3), `hermes_theme.dart`, `scope.dart` (`AppScope`
inherited widget carrying service/presentation/settings/chat/phone),
`slash_autocomplete.dart` (§7), `markdown_builders.dart` (§7).

---

## 3. Connection & protocol

Protocol: **Hermes Gadget Protocol v1** (`src/gadget/hermes/`), a native Dart
reimplementation of the Gadget SDK client (mirrors the gateway's `protocol.py` and
the Kotlin HermesDesktopBuddy client).

### 3.1 Transport & endpoint

- WebSocket (plain `ws://`, `dart:io WebSocket`), subprotocol `hermes-gadget.v1`,
  path **`/gadget`** (the hub 404s any other path).
- Default endpoint: host `100.68.208.113` (the Mac Studio tailnet address,
  `hermesGadgetDefaultHost`), port **8765** → `ws://100.68.208.113:8765/gadget`.
  Host/port are user-editable in Pairing and persisted (`hermes_gateway_host`,
  `hermes_gateway_port`); README describes it as "on a tailnet or LAN address".
- Text frames are JSON objects routed on `type`. Binary frames carry media (§3.4).
- The link loop runs in the main isolate, kept alive in the background by a
  foreground service (§10.2).

### 3.2 Handshake / auth (`hermes_protocol.dart`, `hermes_client.dart`)

```
device → hello     {type, proto:1, device_id, name, board:"android", firmware,
                    caps, actions, sensors, profile?, token?, thumbs?, face?}
server → challenge {nonce, enrolled}
device → auth      {key: <base64 device key>}   if enrolled == false (enrollment)
        or auth    {mac: <base64 HMAC>}         if enrolled == true
server → welcome   {session, paired, heartbeat_s, profile?, profiles?,
                    language?, face?}
```

- Device key: 32 random bytes (`Random.secure()`), generated once on-device,
  persisted base64 in secure storage under key `hermes_gadget_device_key`.
  It crosses the network exactly once, at enrollment.
- `device_id = "hg-" + hex(sha256(key))[0:16]` (gateway enforces `^hg-[0-9a-f]{16}$`).
- `mac = base64(HMAC-SHA256(key, "hermes-gadget/v1|<device_id>|<nonce>"))`.
- A stored value that doesn't decode to a valid 32-byte key is replaced (new
  identity, must re-pair). Losing the key = new device; server-side reset is
  `hermes gadget forget <id>`.
- `hello` may also carry an optional gateway access `token` (hello field, when
  configured — no UI/store for it exists in the app layer; the client parameter
  defaults to null), the requested `profile`, the profile-thumbnail hashes the
  device already holds (`thumbs`, so the gateway only re-sends changed ones),
  and the current face hash.
- Handshake `error` frames are terminal for the attempt (`code` e.g.
  `auth_failed`, `bad_token`, `busy`, `protocol`).

### 3.3 Advertised capabilities (`hermesGadgetCaps` in `service.dart`)

```json
mic:     {rate:16000, format:"pcm16"}
speaker: {rate:24000, format:"pcm16", formats:["pcm16"], buffer_ms:4000}
inputs:  ["talk","cancel"],  talk_mode: "hold"
display: {charset:"unicode"}
card:    {v:1, items:12, qr:512}
choice:  {v:1, options:4, title_cols:64, title_lines:4}
faces:   {v:2, px:192, frames:false, thumbs:64}
profiles: true
```

`hello.sensors` is a one-shot sensor snapshot (§12.3); `state` messages re-report it.

### 3.4 Message types

**Server → device** — parsed by `parseHermesMessage` into the sealed
`HermesMessage` hierarchy; unknown types are kept as `HermesUnknownMessage`,
never dropped. **33 modelled types:**

| Type | Payload / meaning |
|---|---|
| `challenge` | `nonce`, `enrolled` — answer with `auth` |
| `welcome` | `session`, `paired`, `heartbeat_s` (default 20), `profile`, `profiles[]`, `language`, `face` (hash) |
| `pairing` | `code`, `command` (the host command to approve it) |
| `paired` / `unpaired` | pairing state flipped server-side; `unpaired` may carry `reason` |
| `ping` | `ts` — answer `pong` with same `ts` |
| `turn.start` | `turn` |
| `transcript` | `text` — what the gateway heard (STT of an audio turn) |
| `status` | `text` — working-state phrase ("thinking", tool names…) |
| `reply.delta` | `turn`, `text` — one streaming chunk |
| `reply` | `turn`, `text`, `interim` |
| `turn.end` | `turn`, `outcome` (e.g. `success`, `cancelled`) |
| `notice` | `text`, `ttl_s?` — transient user notice |
| `prompt` | `id`, `title`, `text`, `ttl_s?` — approval question → `prompt.reply` |
| `prompt.close` | `id` — prompt withdrawn |
| `choice` | `id`, `title`, `options[]`, `ttl_s?` — multiple choice → `choice.reply` |
| `choice.close` | `id` — choice withdrawn unanswered |
| `display` | `title?`, `body?`, `ttl_s?`, `id?`, `items[]`, `progress?`, `qr?` — display card |
| `action` | `id`, `name`, `args{}` — run an advertised device action → `action.result` |
| `profiles` | `profiles[]` — roster changed/arrived after welcome |
| `profile` | `profile?`, `error?` — active profile changed, or a switch was refused |
| `audio.start` / `audio.end` / `audio.abort` | stream markers: `stream`, `rate?`, `turn?` (spoken-reply audio) |
| `image.start` / `image.end` | stream markers: `stream`, `width?`, `height?` |
| `face.start` / `face.end` | colour face stream markers: `stream`, `width?`, `height?`, `profile?`, `hash?` |
| `face.thumb` / `face.thumb.start` / `face.thumb.end` | profile-thumbnail stream markers / clear |
| `face` | `profile?`, `hash?`, `bits?` — 1-bit face (base64); null bits = no face, show mascot |
| `error` | `code`, `message` |

**Device → server** — built by the `build*` functions in `hermes_messages.dart`.
**15 wire types (16 builders):**

| Type | Fields / use |
|---|---|
| `hello` | §3.2 — first frame on every connection |
| `auth` | `{key}` at enrollment, `{mac}` afterwards |
| `text` | `{id, text, interpret?}` — user chat message; ids are `t<n>` |
| `audio.start` | `{id, stream, rate, format:"pcm16", mode:"hold", interpret?}` — opens an audio uplink; ids `a<n>`, stream = seq & 0x3F |
| `audio.end` | `{id, stream, duration_ms}` — close uplink for transcription |
| `audio.cancel` | `{id, stream, reason}` — abandon uplink |
| `ping` | `{ts}` — client heartbeat |
| `pong` | `{ts}` — answer to server `ping` |
| `cancel` | cancel the in-flight turn |
| `session.new` | start a fresh agent session |
| `prompt.reply` | `{id, answer: "yes"\|"no"}` |
| `choice.reply` | `{id, index}` |
| `action.result` | `{id, ok, result?, error?}` — executor payload is sent as-is (not enveloped) |
| `state` | `{sensors}` — sensor/state snapshot report |
| `profile.select` | `{profile}` — request a profile switch |

Chat-shaped subset exposed to the UI as `HermesChatEvent`:
`HermesTurnStarted`, `HermesTranscript`, `HermesStatusUpdate`, `HermesReplyDelta`,
`HermesReply`, `HermesTurnEnded`, `HermesNotice`.

**Legacy/compat shapes** (`invoke.dart`, `chat_events.dart`): `parseInvoke` also
accepts older invoke shapes on the same socket (`link.invoke`, `device.invoke`,
`invoke`, or the command name itself as `method`), skipping control methods
`link.register`, `link.heartbeat`, `link.result`, `link.ping`. `chat_events.dart`
also contains an NDJSON decoder for a `POST /chat/stream` + `/chat/subscribe`
shape (`buildChatRequest` with `output_modality:"text"` and base64 file `items`,
`avatarUrlFromIdentity` for `GET /identity`) — retained helper code; the live
path is the WebSocket gadget client via `GadgetService`.

### 3.5 Binary channels (`hermes_protocol.dart`)

Frame = 4-byte header (u8 channel, u8 stream, u16 LE seq) + payload.

| Channel | Value | Use |
|---|---|---|
| audio | `0x01` | PCM16 voice both ways (uplink chunks ≤ 8 KiB, per-stream seq; downlink spoken replies) |
| image | `0x02` | image streams |
| firmware | `0x03` | declared in the protocol constants; no app-layer use |
| face | `0x04` | colour profile faces + thumbnails as raw LE RGB565 (converted to PNG by `rgb565ToPng` in `hermes_media.dart`) |

Downlink handling (`service.dart`): `audio.start`+frames+`audio.end` are
accumulated per stream and emitted as a ready-to-play WAV (`wavBytesForPcm`);
face streams become PNG `GatewayFace`s; `face.thumb` streams become picker
thumbnails. Uplink: hold-to-talk WAV from the bridge is stripped to PCM16
(`pcmFromWav`) and chunked by the client.

### 3.6 Heartbeat, reconnect, pairing, profiles

- **Heartbeat:** client sends `ping` every `heartbeat_s / 2` (welcome value,
  clamped ≥ 5 s, default 20 s); a 250 ms watchdog timer drops the socket when
  inbound traffic has been silent for **3× heartbeat**, triggering reconnect.
  Server `ping` is answered with `pong`.
- **Reconnect:** exponential backoff 1 s doubling to a 60 s cap; reset to 1 s
  after a session that reached `welcome`. `reconnectNow()`/`wake()` drops the
  socket for an immediate reconnect. Connection states: client
  `disconnected/connecting/handshaking/pairing/connected`; service-level
  `unpaired/connecting/connected/waiting/stopped`.
- **Pairing flow:** connect → handshake → if `welcome.paired == false`, the
  gateway issues a `pairing` frame; the Pairing screen shows the **code big**
  plus the host command from the frame; the user approves on the Hermes host
  (`hermes pairing approve <code>`, `hermes gadget pair`, or the dashboard
  gadget page); a `paired` push (or the next welcome) flips the app to paired
  with no reconnect. Wizard steps: 0 enter gateway → 1 connecting → 2 show
  code/waiting → 3 paired (with device name + `hg-…` id shown). Unpair
  (Settings) deletes the device credential from secure storage and drops the
  connection.
- **Profile switching:** enabled by `caps.profiles`. Roster arrives in `welcome`
  and `profiles` pushes (`{id, name}` entries; malformed rows dropped, missing
  name falls back to id). The picker (from Companion and Chat) lists every
  served profile with its gateway face thumbnail (64 px) or a fallback initial
  tile; selecting sends `profile.select`; the gateway's `profile` confirmation
  (or `error`) resolves it — chat history is **not** cleared by a switch.
  The chosen profile is persisted (`hermes_last_profile`) and re-requested in
  `hello` on reconnect; thumbnails are hash-negotiated via `hello.thumbs`.
  The answering profile's colour face (192 px still) becomes the stage
  character; a profile with no face restores the bundled Hermes avatar.

---

## 4. Device actions catalogue

Source: `companionCommandSpecs()` in `src/gadget/commands.dart` (2,060 lines),
executed by `CompanionExecutor.run`. Specs are converted to the `hello` `actions`
list by `hermes_actions.dart` (name + description + JSON-Schema params built from
each spec's `required`/`optional` maps).

**Totals: 87 advertised spec entries** (below), **plus** `camera.capture`
appended a second time by `hermesActionCatalogue()` (it is already one of the
87 — the catalogue therefore advertises the name twice), **plus 3 un-advertised
aliases** accepted by `GadgetService` (§4.10). No advertised action is a stub:
every one dispatches to a real handler; failures are returned as
`{ok:false, error}` results (unsupported sub-actions and gated-off capabilities
return explicit errors — see notes). Params are `req:` (required) / `opt:`.

### 4.1 Display & companion

| Action | Params | Does |
|---|---|---|
| `display.draw_url` | req `url`; opt `row` (ignored, Pocket compat) | Download an http(s) JPEG/PNG/WebP/GIF (baseline JPEG), cover-crop a square, draw as the stage character with idle/listening/thinking/speaking/boot/shutdown animation; cached on device, survives restart. Timeout 60 s. |
| `display.show_animation` | — | Clear the character image, restore neutral placeholder + agent name; caption kept. |
| `companion.set_status` | req `text` (≤ 4,000 chars) | Set the caption under the character (full Unicode/emoji). |
| `pocket.set_status` | req `text` | Compatibility alias of `companion.set_status` (Muse Pocket name). |
| `companion.set_display` | opt `theme` (`light`/`dark`/`system`), `keep_screen_on` (bool), `speak_replies` (bool) | Apply display prefs together; persisted. (Speech volume/voice are *not* settable here.) |
| `display.show_card` | req `title`; opt `text`, `image_url`, `buttons_json`, `ttl_s` | Show an interactive choice card on the stage (one at a time; new replaces old). |
| `display.card_status` | — | Report current card + the user's last button choice. |
| `display.clear_card` | — | Dismiss the current card. |
| `device.health` | — | Battery % + charging (battery_plus), device model, OS version, app version. |

### 4.2 USB storage (gated by Settings "USB storage (OTG)", default on)

| Action | Params | Does |
|---|---|---|
| `usb.list_devices` | — | OTG devices: name, vendor/product id, class, `has_permission`. |
| `usb.request_permission` | req `device` | Show the system USB permission dialog for that device. |
| `usb.list_volumes` | — | Mounted removable volumes: path, label, total/free space. |
| `usb.list_files` | req `path` | List a volume directory (≤ 500 entries, folders first); refuses paths outside mounted removable volumes. |
| `usb.read_file` | req `path` | Read a volume file, base64, capped at 10 MB; same path refusal. |

### 4.3 USB serial (gated by Settings "USB serial", default on)

All take the `session` id returned by `usb.serial_open`.

| Action | Params | Does |
|---|---|---|
| `usb.serial_list` | — | List serial ports/devices. |
| `usb.serial_open` | req `device`; opt `baud_rate` (default 115200), `port` (default 0) | Open a port (8N1 defaults), return session id. Needs USB permission first. |
| `usb.serial_write` | req `session`, `data`; opt `encoding` (`utf8`/`base64`) | Write bytes. |
| `usb.serial_write_line` | req `session`, `data`; opt `encoding` | Write a line. |
| `usb.serial_read` | req `session`; opt `timeout_ms` | Read available bytes. |
| `usb.serial_read_lines` | req `session`; opt `max_lines`, `timeout_ms` | Read complete lines. |
| `usb.serial_drain` | req `session` | Drain/wait for output. |
| `usb.serial_set_baud` | req `session`, `baud_rate` | Change baud rate. |
| `usb.serial_set_dtr_rts` | req `session`; opt `dtr` (bool), `rts` (bool) | Set modem lines. |
| `usb.serial_port_info` | req `session` | Port settings/driver info. |
| `usb.serial_purge` | req `session`; opt `direction` (`rx`/`tx`/`both`) | Purge buffers. |
| `usb.serial_close` | req `session` | Close the session. |

### 4.4 Workspace files (sandboxed `<documents>/workspace/`)

Absolute paths, `..`, hidden segments and symlinks are refused; every path is
canonical-checked against the root; writes are atomic (temp + rename).

| Action | Params | Does |
|---|---|---|
| `file.list` | opt `path` | List workspace entries. |
| `file.read` | req `path`; opt `encoding` | Read a file (text, or base64 for binary). |
| `file.write` | req `path`, `content`; opt `append` (bool), `encoding` (`text`/`base64`) | Write text or base64-decoded binary, 5 MB cap, creates parent folders. |
| `file.delete` | req `path` | Delete a file or empty folder; reports whether anything was removed. |

### 4.5 Scenes (offline routines, persisted `<documents>/scenes.json`)

| Action | Params | Does |
|---|---|---|
| `scene.save` | req `id` (1–32 chars `[a-z0-9_-]`); opt `title`, `steps_json` | Save a routine of 1–10 `{command, params}` steps; a scene may not contain `scene.*` steps. |
| `scene.list` | — | id, title, step count per scene. |
| `scene.run` | req `id` | Run steps in order through normal dispatch, stopping at the first failure; per-step results returned. Runs fully offline. |
| `scene.delete` | req `id` | Delete a scene. |

### 4.6 Sensors, media, vision, voice

| Action | Params | Does |
|---|---|---|
| `sensors.read` | — | One-shot snapshot: accelerometer, gyroscope, magnetometer (first event per stream, 2 s timeout each; missing hardware reports `available:false`/null, never fails), plus `taken_at`. Via `sensors_plus`. |
| `media.enqueue` | req `url` (http(s) only); opt `title`, `mime`, `next` (bool) | Queue an audio track (50-track cap); `next` inserts after the current track. |
| `media.queue` | — | Player state, current index, track list. |
| `media.play` | opt `index` | Play the queue (audio only — video has no agent-visible surface). |
| `media.control` | req `action` (`pause`/`resume`/`stop`/`next`/`previous`) | Control playback; auto-advances on track completion (audioplayers backend). |
| `media.clear` | — | Empty the queue. |
| `camera.capture` | opt `facing` (`back`/`front`) | Gateway-special action: one photo returned as raw LE RGB565, `{format:"rgb565le", width, height, image_b64}`, ≤ 640×512, for the gateway to save as PNG for the agent. (The Dart `PhoneActions` default implementation throws "not supported"; the Android bridge overrides it with a real Camera2 capture + conversion.) |
| `vision.capture` | opt `prompt`, `facing` | Take a JPEG photo (settings camera if `facing` omitted) and post it into the Hermes chat so the model sees it. |
| `vision.analyze` | req `path` (workspace image); opt `mode` (`text`/`barcode`/`both`, default both) | On-device ML Kit OCR (Latin script) and/or barcode scan (all formats) of a workspace image; only extracted text/code values are returned — the image never leaves the phone. |
| `voice.listen` | opt `seconds`, `prompt` | Record a WAV for `seconds` (bridge clamps 1–20 s) and post it into the chat as a voice note. |
| `voice.stop` | — | Stop any in-progress speech immediately. |

### 4.7 Home integrations (opt-in, §12.2)

| Action | Params | Does |
|---|---|---|
| `home.status` | — | Whether Home Assistant / MQTT are enabled + configured (no secrets returned). |
| `home.states` | opt `entity_id` | HA `GET /api/states` (capped at 200) or one entity's state. |
| `home.call` | req `domain`, `service`; opt `entity_id`, `data_json` | HA `POST /api/services/<domain>/<service>` (names validated `^[a-z0-9_]+$`). |
| `mqtt.status` | — | MQTT enabled/configured, host, port, username-set, topic prefix. |
| `mqtt.publish` | req `topic`, `message` | Publish to the configured broker; topics outside the configured prefix (default `hermes/`) are refused. A fresh broker connection is made per publish. |

### 4.8 Phone actions (`phone.*` — all dispatched through the Kotlin bridge `run`)

| Action | Params | Does |
|---|---|---|
| `phone.open_url` | req `url` | Open an http(s) URL in the browser. |
| `phone.launch_app` | req `name` | Launch an installed app by label/package (fuzzy scoring in `ScreenControl.resolveLaunch`). |
| `phone.list_apps` | opt `query` | List launchable apps. |
| `phone.clipboard` | req `action` (`get`/`set`); opt `text` | Read/write the clipboard. |
| `phone.flashlight` | req `on` (bool) | Torch on/off. |
| `phone.volume` | req `level` (0–100); opt `stream` (`music` default/`ring`/`alarm`/`notification`/`voice`) | Set a volume stream %. |
| `phone.brightness` | req `level` (0–100); opt `mode` (`manual`/`auto`) | Set brightness or enable auto; needs the modify-settings grant, otherwise opens the settings page and says so. |
| `phone.location` | — | Current location (coarse/fine permission). |
| `phone.notify` | req `title`, `text` | Post a local notification. |
| `phone.alarm` | req `hour`, `minute`; opt `message` | Set an alarm via `SET_ALARM` intent. |
| `phone.timer` | req `seconds`; opt `message` | Start a timer via `SET_TIMER` intent. |
| `phone.dial` | req `number` | Open the dialer with the number filled in (never places the call). |
| `phone.call` | req `number` | Place a call directly — **gated**: refused unless Settings "Allow Hermes to place calls" is on. |
| `phone.sms` | req `number`, `text`; opt `send` (bool) | Open the SMS composer; with `send:true` **and** Settings "Allow Hermes to send texts" on, sends directly via SmsManager. |
| `phone.messages` | — | Latest SMS inbox entries (sender, body, time); needs SMS permission. |
| `phone.notifications` | — | Currently posted notifications `{package, title, text, when}` (last 30) from the notification-listener service; reports `enabled:false` until the user grants notification access. |
| `phone.contacts` | req `query` | Search contacts by name/number. |
| `phone.events` | — | Upcoming calendar events. |
| `phone.share` | req `text` | Open the Android share sheet with the text. |
| `phone.speak` | req `text` | Speak via the TTS path (§5.3) — **refused while "Speak replies" is off** (doomloop fix). |
| `phone.media` | req `action` (`play`/`pause`/`play_pause`/`next`/`previous`/`stop`) | System media-transport keys. |
| `phone.capabilities` | — | What the phone side can do: granted permissions, notification-access, screen-control and USB toggle states. |
| `phone.ringer` | opt `action`, `mode` (`normal`/`vibrate`/`silent`) | Get/set ringer mode. |
| `phone.vibrate` | opt `ms` | Vibrate. |
| `phone.dnd` | opt `action`, `mode` (`off`/`priority`/`alarms`/`silent`…) | Get/set Do-Not-Disturb (needs notification-policy access). |
| `phone.rotation` | opt `action`, `mode` (`auto`/`portrait`/`landscape`/`locked`) | Get/set rotation lock/orientation (write-settings). |
| `phone.radio` | req `kind` (`wifi`/`bluetooth`/`nfc`/`airplane`/`mobile`); opt `action` | Report a radio's state; toggling opens the relevant settings page where Android forbids direct control. |
| `phone.settings` | req `page` (`display`/`sound`/`apps`/`battery`/`location`/`notifications`/`wireless`/`date`/`accessibility`/`storage`/`about`/`dnd`/`airplane`/`data`/`security`/`wifi`/`nfc`/`app`…); opt `package` | Open a system Settings page. |
| `phone.device` | — | Device snapshot (model, OS, battery, storage, radios…). |
| `phone.screen` | opt `action` | Screen on/off/wake state actions. |
| `phone.screenshot` | opt `prompt` | Accessibility-service screenshot (JPEG), posted into the chat; requires Screen control on. |
| `phone.ui` | opt `query` | Dump the visible UI tree (accessibility nodes: labels, bounds, actions), optionally filtered. |
| `phone.tap` | opt `text`, `x`, `y`, `x_percent`, `y_percent` (0–100, override pixels), `long` (bool) | Tap a visible label or a point; `long` holds. Requires Screen control. |
| `phone.swipe` | opt `x`,`y`,`x2`,`y2`, `x_percent`,`y_percent`,`x2_percent`,`y2_percent`, `duration` (80–2000 ms, default 300) | Swipe gesture. Requires Screen control. |
| `phone.type` | req `text`; opt `target` | Type text into the focused (or targeted) field via accessibility. |
| `phone.press` | req `key` (`back`/`home`/`overview`/`notifications`/`quick_settings`/`lock`/`power`…) | Global navigation/power key via accessibility. |
| `phone.screen_control` | opt `action` | Report/open Screen control (accessibility) state and its system settings page. |

### 4.9 Executor gating summary

- `phone.call` — Settings `allowCalls` (default off) or refused.
- `phone.sms` direct send — Settings `allowSendSms` (default off); otherwise composer only.
- All `usb.*` storage actions — Settings `usbStorageEnabled` (default **on**).
- All `usb.serial_*` — Settings `usbSerialEnabled` (default **on**).
- `phone.speak` — refused while `speakReplies` is off.
- `home.*`/`mqtt.*` — refused unless enabled + configured in Settings.
- Unknown commands return `{ok:false, error:"unsupported command: …"}` at each
  dispatch layer (executor groups and the Kotlin `dispatch` alike).

### 4.10 Aliases accepted but not advertised

`buddy.vibrate` → `phone.vibrate`; `buddy.notify` → `phone.notify`
(args remapped `body`→`text`, default title "Hermes"); `buddy.battery` →
`device.health` (result additionally gains `battery_pct`). These are the Kotlin
HermesDesktopBuddy spellings, translated in `GadgetService._runAction`.

---

## 5. Voice

### 5.1 Wake word (`app/wake_word.dart`, beta)

- Engine: **openWakeWord**, fully on-device, three TFLite interpreters chained:
  `melspectrogram.tflite` (16 kHz PCM → mel frames) → `embedding_model.tflite`
  (76-frame windows → 96-dim embeddings) → `hey_jarvis_v0.1.tflite` (last 16
  embeddings → score). ~12 inference passes/sec, no cloud/account.
- The bundled keyword is **"Hey Jarvis"** — a stand-in; the UI labels it honestly
  as "Hey Jarvis (Hey Hermes model pending)" because no pre-trained "Hey Hermes"
  openWakeWord model exists. Settings: enable toggle (default off), sensitivity
  slider (0.0–1.0 stored; the slider maps 0–100 % to a 0.8–0.2 score threshold,
  50 % = the 0.5 default).
- Audio arrives from native over an EventChannel (see §11 — the Dart side
  constructs the channel as `dev.hermescompanion.hermes_companion/wake_word_audio`
  while the Kotlin side registers `dev.hermescompanion/phone/wake_word_audio`;
  the strings differ between the sources as written).
- Only runs while the companion screen is active; pauses when the app is
  backgrounded, the screen sleeps, or a voice note is recording (single mic).
  Detection starts a voice turn.

### 5.2 Hold-to-talk & recording

- Hold the character (Companion) or the mic button (Chat) → native
  `startRecording` (AudioRecord, 16 kHz mono PCM16); release → `stopRecording`
  returns WAV bytes; live RMS amplitude (`recordingAmplitude`) drives the
  composer waveform / listen ring on the stage bezel (fills over the hold).
- The WAV's PCM is uploaded as a gadget audio utterance (`audio.start` + binary
  audio-channel frames + `audio.end`); **Hermes does the STT** and answers with a
  normal turn whose `transcript` message is what it heard. One-shot
  `recordWav(seconds)` (1–20 s) backs `voice.listen`.
- Barge-in: tapping the avatar / the stop button while speaking stops TTS;
  starting a new hold interrupts speech. `PhoneBridge.speaking` is the single
  source of truth for the speaking pose across every speech path.

### 5.3 Speech out (TTS) — three providers, Settings-selected

1. **Android TTS (default)** — native `TextToSpeech` in `PhoneBridge.kt`:
   voice catalogue (`listVoices`: name, language, region, quality label, network
   flag, same-language flag), automatic best-voice selection (quality + locale
   match + online bump), Google TTS (`com.google.android.tts`) detection,
   "Get clearer voices" opens TTS settings. Utterance completion is awaited.
2. **OpenRouter cloud TTS** (`openrouter_tts.dart`) — `POST
   https://openrouter.ai/api/v1/audio/speech` (OpenAI-shaped
   `{model, input, voice, response_format:"mp3"}`), MP3 played via
   `audioplayers`. Default model `fish-audio/s2.1-pro-free:free` (user-editable;
   a Fish Audio "Drama 3" preset existed as `fish-audio/drama-3`). Requires the
   user-saved API key (secure storage); without a key it falls back to Android TTS.
3. **Local Mac TTS server** — models `drama-3` (Drama 3) and `qwen3-tts`
   (Qwen3-TTS) are treated as local: same speech API shape against the
   configurable local base URL (default `http://192.168.1.96:8799`), no API key.

Master killswitch: "Speak replies" off makes `PhoneBridge.speak` a no-op for
**every** path (chat replies, `phone.speak`, `speak_text`, previews, say-it-again).
Spoken replies set the media volume to the Settings speech volume first.
Gateway-spoken replies (audio streams from Hermes, 24 kHz PCM16) play through a
separate `audioplayers` path and suppress local TTS for that turn (`has_audio`).

**What gets spoken:** `captions.dart` — replies are cleaned of markdown and
truncated to a short spoken form; the full text stays in chat. Captions under
the character are likewise a cleaned ≤ 4-line form of the reply.

### 5.4 Live mode (`live_mode.dart` + `live_screen.dart`)

Hands-free loop: listen (2 s pause sends) → Hermes transcribes → reply streams →
app speaks it → mic re-opens. Mic is muted while thinking/speaking; phases
`off/starting/listening/finalizing/thinking/speaking/paused/ended`; 5-minute
idle auto-end; STOP and Pause/Resume on the Live screen. Live mode intercepts
replies (`deliverReply`) so the normal chat TTS path does not double-speak.

### 5.5 Captions

`captions.dart` helpers turn replies/activity codes into the stage caption;
server `status` messages drive the chat agent-status line and stage pose
(a locally running phone tool's label, e.g. "Taking a photo…", wins over the
server's generic status while it runs). The last caption is persisted
(`hermes_last_status`) and restored on launch.

---

## 6. Avatar / stage

### 6.1 Pixel stage (`pixel_stage.dart`, `pixel_avatar.dart`, `avatar_motion.dart`, `avatar_life.dart`)

- The stage renders the **image Hermes sent** (JPEG/PNG/animated GIF/animated
  WebP, or a GLB via the 3D path in the stage's `ModelViewer` branch) — never a
  built-in pixel character. Longest edge kept: 640 px. Animated images play
  frame-by-frame with their own durations.
- Motion model ported from the firmware gadgets (`muse_pixel.c`): poses
  `idle, listening, thinking, speaking, error, boot, off` with per-pose bob
  frequencies, lean, scale pulse, listen/thinking rings and a speaking meter.
- Life layer (`avatar_life.dart`): breathing, blink clock, wandering gaze
  (exponential easing), sparkles, sound-wave arcs, per-pose colour schemes
  (glow ramp + accent), boot/error/off/happy beats, arm cues, eye/mouth states
  for the placeholder face. State word above the portrait: READY / LISTENING /
  THINKING / SPEAKING / ERROR / BOOT / OFF.
- The character image is cached on disk (app-support dir; `display.draw_url`
  downloads are also cached, 20 MiB cap) and restored before the bundled avatar
  on launch; `display.draw_url` art survives restarts.
- **Pet interaction:** a short tap on the portrait increments the pet generation
  → happy reaction (bounce + sparkles); it does not dismiss the image, does not
  fire while in error, and hold-to-talk owns long presses.

### 6.2 Scenes

"Scenes" has two meanings in this codebase, both ported: (a) **offline routines**
— the `scene.*` device actions of §4.5 (`scenes.dart`); (b) the per-pose colour
schemes above are the firmware's scene palettes. There is no user-facing scene
editor UI; scenes are created/run by the agent.

### 6.3 Alternative stages — present but NOT wired in (see §15)

- `avatar_3d_stage.dart` — `flutter_3d_controller` GLB stage, same constructor
  contract as `PixelStage`; pose→clip map (idle/listening/boot/off→`idle`,
  thinking→`walk`, error→`dead`, speaking→ beak-flap alternating `idle`/`attack`);
  expects `assets/avatar/duck.glb` and falls back to the video stage / pixel
  stage when the model or the 3D WebView platform is unavailable.
- `avatar_video_stage.dart` — `video_player` stage looping four clips
  (`juno_idle.mp4`, `juno_orb.mp4`, `juno_typing.mp4`, `juno_talking.mp4`)
  mapped from poses (listening→orb, thinking→typing, speaking→talking,
  error/boot/off→orb), pausing in the background, falling back to `PixelStage`.
- Neither widget is referenced by any screen, and neither `duck.glb` nor the
  `juno_*.mp4` files exist in `assets/` or in pubspec's asset list.

---

## 7. Chat features (`chat.dart`, `chat_store.dart`, `chat_screen.dart`, `markdown_builders.dart`)

- **History:** in-memory `ChatHistory` fed by gadget chat events; persisted
  text-only to SharedPreferences (`chat_history_v1`, last 200 messages;
  attachment bytes are session-only, placeholders remain). Pin/archive flags in
  a separate meta key so clearing history doesn't reset them. Clear-history and
  per-message delete both confirm first. Long-press a bubble: retry (failed) /
  delete. Failed sends are marked "tap to retry" **and** queued in the outbox.
- **Outbox** (`outbox.dart`): failed sends (text + attachment metadata) persist
  to SharedPreferences (`chat_outbox_v1`, cap 25, oldest dropped), flushed FIFO
  through the normal send path when the link returns; composer shows
  "queued (offline)" states.
- **Composer:** text, hold-to-talk voice notes (waveform while recording),
  camera photo button (JPEG attachment, "What do you see?"), pending-attachment
  tray, quick replies, agent status line with pulsing dot, activity banner,
  offline banner (connectivity_plus), search-in-chat filter.
- **Slash autocomplete** (`slash_autocomplete.dart`): typing a leading `/`
  opens a filter-as-you-type popup (prefix match, dismisses on whitespace/
  backspace past `/`). Only three commands exist: `/photo` (take + send a
  photo), `/voice` (explains how to record a voice note), `/speak` (read the
  last assistant reply aloud).
- **Share intake** (`share_intake.dart` + manifest SEND filters): "Share to
  Hermes" from any app — shared text is prefilled into the composer, shared
  images join the pending-attachment tray; **nothing is ever auto-sent**. Cold
  start via `getInitialMedia`, warm via the intent stream (`receive_sharing_intent`).
  One chat-screen share label reads "Share to Juno".
- **Media handling:** voice notes play inline (`_VoiceNotePlayer`), photos show
  as thumbnails and open the Media tab's resend flow; attachments travel as
  gadget audio utterances (voice) or chat file attachments (photos).
- **Auto-capture** (Settings-gated, §9): a timer in `main.dart` photographs with
  the chosen camera every interval and posts it to chat with a timestamped
  caption ("Auto-capture … (back camera)").
- **Markdown rendering** (`markdown_builders.dart`, 1,568 lines) — messages are
  split into rich segments before rendering:
  - full markdown via `flutter_markdown_plus` (headings, lists, links — tapped
    links open in the browser via `url_launcher`, tappable checkboxes);
  - **code blocks**: custom chrome with language label + copy button,
    collapsible long blocks, and **diff blocks** with +/- line colouring;
  - **KaTeX math**: inline `$…$` (custom `InlineMathSyntax`/`InlineMathBuilder`)
    and block `$$…$$`, rendered with `flutter_math_fork`;
  - **Mermaid**: ` ```mermaid ` blocks rendered to SVG in a hidden/offscreen
    WebView using the bundled `assets/js/mermaid.min.js` (fully offline), shown
    as `flutter_svg` with a pinch-to-zoom viewer dialog;
  - **GFM tables**: extracted into a sortable-header table widget with TSV copy;
  - **Obsidian/GitHub callouts**: `> [!note] Title` (foldable with `+`/`-`),
    kind-styled cards;
  - canvas cards: assistant messages that create/update a canvas document
    surface a tappable card in chat that opens the document (§2.2 #12).
- **Choice cards in chat/stage:** gateway `choice` messages and `display.show_card`
  render as tappable cards (§8/§3); server `display` cards are shown through the
  same `ChoiceCardStore` as button-less cards (body + items + "Progress: n%" +
  QR payload text as lines).

---

## 8. Approvals

Two approval surfaces share one service (`approval_service.dart`):

1. **Gateway `prompt` messages** (the Gadget SDK approval): `GadgetService`
   routes them into `ApprovalService` (default timeout 120 s when the frame has
   no `ttl_s`); the answer returns as `prompt.reply` (`yes`/`no`); `prompt.close`
   withdraws (withdrawal = deny).
2. **Local tool approvals**: agent/local-tool actions ask `Allow "<tool>"?`
   with a four-way choice (ported from hermes-mobile-app):
   **Allow once / Allow this session / Always allow / Deny**. Session choices
   allowlist the tool for the process lifetime; Always-allow persists the tool
   name set to SharedPreferences (`hermes_always_allowed_tools`) and
   auto-approves across restarts until revoked. Gateway `prompt`s (no tool name)
   never auto-approve.

Flow properties: one question at a time (requests queue); each request has a
TTL and **expiry auto-denies**; answers are debounced in the UI and complete the
request future exactly once; the dialog (`approval_prompt.dart`) shows title +
body and the four choices.

**Notifications:** when the app is backgrounded, `ApprovalNotifications`
(§10.1) posts a high-importance notification with inline **Allow once / Allow
this session / Deny** actions (answering works without opening the app), and
**re-posts every 10 s** until the request settles. Returning to the foreground
cancels the notifications and the in-app dialog takes over. A body tap just
opens the app.

---

## 9. Storage & settings

### 9.1 Secure storage (`flutter_secure_storage`)

| Key | Content |
|---|---|
| `hermes_gadget_device_key` | 32-byte gadget device key (base64) — the device identity (§3.2) |
| `hermes_openrouter_api_key` | OpenRouter API key for cloud TTS (`OpenRouterKeyStore`) |
| `hermes_home_assistant_token` | Home Assistant long-lived token (`HomeSecretsStore`) |
| `hermes_mqtt_password` | MQTT broker password (`HomeSecretsStore`) |

Secrets are never written to SharedPreferences, never logged, and never readable
or writable through device actions. Diagnostics dumps exclude them by design.
Unpair deletes the device key. (Pre-port `muse_`-prefixed keys were abandoned,
not migrated.)

### 9.2 SharedPreferences (`SettingsStore`, prefix `hermes_settings_` unless noted)

All `CompanionSettings` fields (§9.4) under `hermes_settings_<field>`:
`theme, keep_screen_on, speak_replies, allow_calls, allow_send_sms,
speech_volume, speech_voice, camera_facing, auto_capture_enabled,
auto_capture_interval_minutes, adb_info_sharing_enabled, usb_storage_enabled,
usb_serial_enabled, wake_word_enabled, wake_word_model, wake_word_sensitivity,
voice_provider, openrouter_model, openrouter_voice, local_tts_base,
home_assistant_enabled, home_assistant_base_url, mqtt_enabled, mqtt_host,
mqtt_port, mqtt_username, mqtt_topic_prefix`.

Unprefixed keys: `hermes_gateway_host`, `hermes_gateway_port`,
`hermes_last_profile`, `hermes_last_status` (last caption), `hermes_intro_sent`
(one-time setup message flag), `hermes_always_allowed_tools` (JSON list),
`chat_history_v1` (+ chat meta key), `chat_outbox_v1`.

### 9.3 File stores

| Store | Location | Notes |
|---|---|---|
| Canvas documents | `<documents>/canvas/<id>.json` | one JSON per doc, ~40 versions embedded, atomic writes |
| Agent memory | `<documents>/agent_memory.json` | atomic tmp+rename |
| Scenes | `<documents>/scenes.json` | atomic tmp+rename |
| Workspace | `<documents>/workspace/` | the `file.*` sandbox |
| Character cache | app-support dir (last character) + app-cache dir | `display.draw_url` downloads, 20 MiB cap |
| Activity log | memory only | 200 entries, session-scoped, never leaves the device |
| Choice cards | memory only | never persisted |

### 9.4 Settings screen — every option

- **Pairing card** (top): gateway address, connection state; opens Pairing;
  **Unpair** (confirm dialog; deletes the credential, drops the connection).
- **Background connection**: foreground-service status + **Battery settings**
  button (requests battery-optimisation exemption).
- **Open pages**: Dashboard, Diagnostics, Agent memory (cards with Open buttons).
- **Theme**: Light / Dark / System (segmented).
- **Keep screen on**: switch (companion screen only).
- **Speak replies**: switch (master TTS killswitch).
- **Speech volume**: slider 0–100 (default 80).
- **Voice**: voice picker (Automatic = clearest voice for the language, or a
  specific installed engine voice, grouped This language / Other languages);
  **Get clearer voices** (opens system TTS settings).
- **Voice provider**: Android TTS / Fish (free) / Drama 3 (local) / Qwen3
  (local); for OpenRouter: model id field, voice id field, API key field
  (saved value never shown — enter to replace, empty to clear); for local:
  local TTS base URL field (hint `http://192.168.1.96:8799`); **voice test**
  button ("This is a test of the selected voice.").
- **Wake word**: enable switch, keyword label ("Hey Jarvis (Hey Hermes model
  pending)"), sensitivity slider (%), mic-permission grant button, live status
  line, battery note.
- **Camera**: Back / Front selector (default camera for capture actions).
- **USB**: "USB storage (OTG)" switch (default on), "USB serial" switch
  (default on); changes are pushed to native (`setUsbToggles`) so
  `phone.capabilities` agrees.
- **Home**: Home Assistant switch + base URL field + token field (secure);
  MQTT switch + host, port (default 1883), username, password (secure),
  topic prefix (default `hermes/`).
- **Auto-capture**: enable switch; interval — the settings model accepts
  15/30/60/120/240 minutes, the UI offers Hourly / 6 hr / 12 hr / Daily.
- **ADB info sharing**: switch; **Check ADB info** (shows adb_enabled,
  wifi_adb_enabled, wifi_adb_port, model, serial from the native `adbInfo`);
  **Send to Hermes** (posts that info to chat).
- **Screen control**: status + button opening the system Accessibility settings
  for the Hermes accessibility service.
- **Phone control**: "Allow Hermes to place calls" switch (default off),
  "Allow Hermes to send texts" switch (default off).
- **Debug**: "Test approval popup" button; per-tool always-allow management
  ("<name> stays off until it is allowed").
- **Hermes link** (bottom): gateway `host:port` line; opens Pairing.

Defaults (`model.dart`): theme `system`, keepScreenOn false, speakReplies **true**,
allowCalls false, allowSendSms false, speechVolume 80, speechVoice `''`
(automatic), cameraFacing `back`, autoCapture off / 60 min, adbInfoSharing off,
usbStorage **on**, usbSerial **on**, wakeWord off / `hey_jarvis` / 0.5,
voiceProvider `android`, openRouterModel `fish-audio/s2.1-pro-free:free`,
openRouterVoice `''`, localTtsBase `http://192.168.1.96:8799`,
homeAssistant off / `''`, mqtt off / port 1883 / prefix `hermes/`.

---

## 10. Notifications

### 10.1 Local notifications (`flutter_local_notifications`)

- Channel `approval_requests` ("Approval requests", high importance) — the
  approval fallback of §8 (actions Allow once / Allow this session / Deny,
  10 s re-alert, payload = request id; background response handler is a
  `@pragma('vm:entry-point')` callback).
- Channel `hermes_link` ("Hermes link", low importance) — the foreground-service
  notification (§10.2).
- `phone.notify` device actions post through the **native** side (Kotlin
  `notify()`), not this plugin.

### 10.2 Foreground service (`foreground.dart`)

`flutter_foreground_task`, service id `0xC0FFEE`, type `connectedDevice`,
notification title "Hermes Companion" with live link-state text ("Connected to
<agent>", "Connecting…", "Not paired — open the app to pair", …) and a **Stop**
button. The background isolate does no work (the link loop is in the main
isolate); the handler only fields the Stop button. No wake lock, no wifi lock,
no boot restart (`autoRunOnBoot:false`). Starting on Android 14+ first ensures
the notification permission and a granted `bluetoothConnect` permission.
Manifest-side, the plugin's `ForegroundService` is declared with
`foregroundServiceType="connectedDevice"`, `exported=false`.

### 10.3 Notification listener service

`HermesNotificationListener` (Kotlin `NotificationListenerService`, §11) —
keeps the last 30 currently-posted notifications `{package, title, text, when}`
in memory so `phone.notifications` can read them. It does not post, dismiss or
reply to anything. Until the user grants Notification Access in system settings,
it reports disabled/empty. Dart can open that settings page
(`openNotificationAccess`).

---

## 11. Native bridges (Kotlin)

One MethodChannel: **`dev.hermescompanion/phone`** (`PhoneBridge.CHANNEL`),
registered by `MainActivity.configureFlutterEngine` → `PhoneBridge.register`.
One EventChannel for wake-word audio (name discrepancy noted in §5.1/§15).
`MainActivity` itself only forces immersive mode (hides system bars on create
and on focus regain) and registers the bridge.

### 11.1 `PhoneBridge.kt` (1,927 lines) — top-level methods

| Method | Args → result |
|---|---|
| `captureJpeg` | `{facing}` → JPEG bytes (Camera2 still capture, EXIF-rotated, shrunk) |
| `captureRgb565` | `{facing}` → `{width, height, data}` raw LE RGB565 (via a JPEG capture + conversion; ≤ 640×512) |
| `adbInfo` | → `{adb_enabled, wifi_adb_enabled, wifi_adb_port, model, serial, …}` |
| `startRecording` / `stopRecording` | start → null; stop → WAV bytes (AudioRecord 16 kHz mono PCM16 + WAV header) |
| `recordingAmplitude` | → RMS 0..1 while recording |
| `recordWav` | `{seconds}` (clamped 1–20) → WAV bytes (record + sleep + stop on an IO thread) |
| `speak` | `{text}` → completes when the utterance finishes (or is stopped) |
| `stopSpeak` | flush/stop TTS, completes any pending `speak` |
| `setSpeechVoice` | `{name}` (sanitised; empty = automatic best voice) |
| `listVoices` | → `{engine, voices:[{name, language, region, quality, network, sameLanguage}]}` |
| `openTtsSettings` | opens the system TTS settings |
| `openNotificationAccess` | opens the notification-access settings page |
| `setUsbToggles` | also reachable as a `run` command (below) |
| `run` | `{command, params}` → result map — the dispatch table below |

`run` dispatch (`PhoneBridge.dispatch`, plus three commands intercepted before
it): `phone.location` → location; `phone.screenshot`, `phone.tap`,
`phone.swipe` → `ScreenControl`. Everything else maps 1:1 onto §4.8's `phone.*`
table and §4.2/§4.3's `usb.*` table, plus `device.health` (= `phone.device`
snapshot) and `setUsbToggles` `{storage_enabled, serial_enabled}` → `{status:"ok"}`.
Unknown commands throw `unsupported command: <name>`; unknown top-level methods
return `notImplemented()`.

Native implementation notes: camera = Camera2 sessions with size selection and
auto exposure/white-balance; TTS = engine init + voice scoring (quality, locale,
network) with generation counters so overlapping speaks resolve correctly; SMS
inbox/contacts/calendar via content providers; radios report state and open
settings pages where Android forbids direct toggles; `phone.device`/`device.health`
snapshot includes battery, model, OS, storage and wifi/bluetooth/nfc/airplane states.

### 11.2 `ScreenControl.kt` (877 lines) — accessibility

`HermesAccessibilityService` (declared in the manifest, config
`res/xml/hermes_accessibility_service.xml`: window-state/content-change events,
`flagReportViewIds|flagRetrieveInteractiveWindows`, canRetrieveWindowContent,
canPerformGestures, canTakeScreenshot). Static helpers used by the bridge:

- `enabled()` / `offMessage()` — whether the service is on, and guidance when not.
- `screenshot(...)` — `takeScreenshot` → JPEG (scaled/compressed), with error mapping.
- `tap(...)` / `swipe(...)` — dispatch gestures by label match or coordinates/percents.
- `ui(...)` — walk the accessibility node tree of all windows → nodes with text,
  content description, view id, bounds, clickable/editable flags.
- `type(...)` — set text on the focused/target editable field.
- `press(...)` — global actions: `back`, `home`, `overview`, `notifications`,
  `quick_settings`, `lock`, `power`.
- `screenControl(...)` — status + open the accessibility settings page.
- `resolveLaunch()` / `listApps()` — launcher-app resolution/scoring (exact
  package 1000, exact label 800, prefix 600, all-words 500, contains 400/300)
  shared with `phone.launch_app`/`phone.list_apps`.
- Safety: a blocklist stops the service driving certain packages; external
  intents are started through the service when available so they work from
  the background.

### 11.3 `UsbOtgManager.kt` (273 lines)

BroadcastReceiver for USB attach/detach; `hasUsbHost`, `listDevices`
(name, vendor/product, class, hasPermission), `requestPermission` (system
dialog via PendingIntent), `listVolumes` (StorageManager removable volumes:
path, label, total/free), `listFiles` (≤ 500, folders first), `readFile`
(base64, 10 MB cap) — all guarded by `insideUsbVolume()` so paths outside
mounted removable volumes are refused.

### 11.4 `UsbSerialManager.kt` (389 lines)

Built on usb-serial-for-android; drivers: CDC-ACM, FTDI, CP210x, CH340, PL2303
(+ Prolific). Sessions keyed by generated ids: `listPorts`, `open` (device,
port, baud; 8N1), `write`, `writeLine`, `writeBytes`, `read`, `readLines`,
`drain`, `setBaud`, `setDtrRts`, `portInfo` (driver name, parity, settings),
`purge` (`rx`/`tx`/`both`), `close`. Unknown session ids error explicitly.

### 11.5 `HermesNotificationListener.kt` (55 lines)

See §10.3. Companion-object singleton holding the latest snapshot;
`recent()` / `enabled()` are read by the bridge's `phone.notifications`.

---

## 12. Other integrations

### 12.1 MQTT (`home_integrations.dart`, `mqtt_client`)

Purpose: let the agent **publish** (only) to a user-configured broker.
`RealMqttPublisher` connects per publish (`MqttServerClient`, host/port/
username/password from Settings + secure storage), publishes under the
configured topic prefix (default `hermes/`; anything outside is refused), and
disconnects. There are no subscriptions and no retained-message handling.
Exposed via `mqtt.status` / `mqtt.publish` (§4.7) and the `mqtt_*` local tools.

### 12.2 Home Assistant (`home_integrations.dart`)

REST client with the long-lived token as a Bearer header: `GET /api/` (ping),
`GET /api/states[/<entity>]` (list capped at 200), `POST
/api/services/<domain>/<service>` (15 s timeouts; entity/domain/service names
strictly validated). Exposed via `home.*` (§4.7) and `home_*` local tools.
Both integrations are opt-in and refuse when disabled/unconfigured; their
secrets are never exposed through commands.

### 12.3 Sensors (`sensors_snapshot.dart`, `sensors_plus`)

`sensors.read` (§4.6) and the `hello`/`state` sensor snapshot: accelerometer,
gyroscope, magnetometer first-sample reads with per-sensor availability.

### 12.4 Canvas rendering

Document types: markdown, HTML, code, text, SVG. HTML renders in a WebView
under a strict CSP injected by the app (`default-src 'none'`; images/fonts/
media `data:` only; remote resources only after the per-document network
opt-in). SVG documents are wrapped in a minimal HTML shell for the same
WebView. Markdown canvas docs render with `flutter_markdown_plus` (not the
chat's rich pipeline); code docs are plain monospace with copy.

### 12.5 LM Studio tools (`lmstudio_tools.dart`) — a registry without a client

42 OpenAI-style function-calling tools mirroring the gadget catalogue for a
**local model via LM Studio**: `take_photo, speak_text, get_device_health,
get_location, list_notifications, set_alarm, set_timer, show_notification,
open_url, launch_app, vibrate, get_clipboard, set_clipboard, toggle_flashlight,
usb_list_devices, usb_list_volumes, usb_list_files, usb_serial_list, file_list,
file_read, file_write, scene_save, scene_list, scene_run, scene_delete,
sensors_read, media_enqueue, media_queue, media_play, media_control,
display_show_card, display_card_status, display_clear_card, vision_analyze,
home_status, home_states, home_call, mqtt_status, mqtt_publish, canvas_create,
canvas_update, canvas_list`. `lmToolsFor()` filters by the USB gates and emits
OpenAI tool JSON; `lmToolNamed()` looks handlers up. **But no LM Studio client
ships in the app**: the header comment references a `lmstudio_client.dart` loop
that does not exist in `lib/`, and nothing calls `lmToolsFor`/`lmToolNamed` —
the registry is dead code in the current build (see §15).

### 12.6 Vision / ML Kit (`vision_analyze.dart`)

Google ML Kit on-device: text recognition (Latin) + barcode scanning (all
formats) over workspace images (§4.6). No cloud vision; camera photos for the
agent go through `vision.capture`/`camera.capture` instead.

### 12.7 Dashboard

Native Flutter status page, §2.2 #8. No WebView, no URL, no remote content.

---

## 13. Permissions (AndroidManifest.xml)

`uses-permission` (24 entries as listed in the manifest):

```
INTERNET, ACCESS_NETWORK_STATE,
FOREGROUND_SERVICE, FOREGROUND_SERVICE_CONNECTED_DEVICE,
POST_NOTIFICATIONS, REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
RECORD_AUDIO, CAMERA, FLASHLIGHT, MODIFY_AUDIO_SETTINGS,
ACCESS_COARSE_LOCATION, ACCESS_FINE_LOCATION,
READ_CONTACTS, READ_CALENDAR, READ_SMS, SEND_SMS, CALL_PHONE,
com.android.alarm.permission.SET_ALARM,
VIBRATE, WAKE_LOCK, ACCESS_WIFI_STATE, ACCESS_NOTIFICATION_POLICY,
WRITE_SETTINGS
```

`uses-feature` (all `required=false`): `android.hardware.camera`,
`android.hardware.camera.flash`, `android.hardware.usb.host`.

Declared components:

- `MainActivity` — `exported=true`, `singleTop`, MAIN/LAUNCHER; USB_DEVICE_ATTACHED
  filter with `@xml/device_filter` (mass-storage class 8/6/80, CDC-ACM 2/2/1,
  and six vendor/product pairs for common USB-serial chips); share filters:
  `ACTION_SEND` `text/plain`, `ACTION_SEND` `image/*`, `ACTION_SEND_MULTIPLE` `image/*`.
- `com.pravera.flutter_foreground_task.service.ForegroundService` —
  `exported=false`, type `connectedDevice`.
- `.HermesNotificationListener` — `exported=true`, guarded by
  `BIND_NOTIFICATION_LISTENER_SERVICE`.
- `.HermesAccessibilityService` — `exported=true`, guarded by
  `BIND_ACCESSIBILITY_SERVICE`, config `@xml/hermes_accessibility_service`.
- Application: `usesCleartextTraffic=true` (the gadget link and local TTS are
  plain http/ws on LAN/tailnet).

`<queries>`: PROCESS_TEXT (text/plain), MAIN+LAUNCHER, VIEW https, DIAL,
SENDTO smsto, SET_ALARM, SET_TIMER, TTS_SERVICE.

Runtime permissions are requested lazily by `PhoneBridge._ensure` /
`_ensureFor` (camera, microphone, location for `phone.location`, phone for
`phone.call`, SMS for `phone.sms`/`phone.messages`, contacts, calendar,
notifications for `phone.notify`) and by the foreground-service starter
(notifications + bluetoothConnect). No BLUETOOTH permission is declared in the
manifest itself.

---

## 14. WebView uses (`webview_flutter`, plus WebView-backed plugins)

`webview_flutter` is imported in exactly two files:

1. **`ui/canvas_screen.dart`** — the canvas HTML/SVG document viewer (§12.4):
   sandboxed `WebViewController`, JavaScript restricted by the injected CSP,
   navigation locked so a document can never steer the WebView to an attacker
   URL; remote resources only after the per-document network opt-in.
2. **`ui/markdown_builders.dart`** — Mermaid rendering: an offscreen/hidden
   WebView loads a generated page with the bundled `assets/js/mermaid.min.js`,
   runs the diagram source, and hands back SVG that is displayed with
   `flutter_svg` (pinch-to-zoom viewer). The WebView is a render engine only;
   it is never shown as a browser and loads no remote content.

WebView-backed but through other plugins (not `webview_flutter` directly):

3. **`model_viewer_plus`** (pulls `flutter_inappwebview`) — the GLB branch of
   `PixelStage` and the (unwired) 3D stage render 3D models in a WebView.
4. **`flutter_3d_controller`** — the (unwired) `Avatar3DStage`'s 3D WebView.

There is **no** general-purpose in-app browser, no dashboard WebView, and no
remote page loaded anywhere in the app.

---

## 15. Surprises, dead code & porting traps

1. **Duplicated `camera.capture` advertisement** — it is both a spec in
   `companionCommandSpecs()` and appended again by `hermesActionCatalogue()`.
2. **Unwired stages** — `Avatar3DStage` / `AvatarVideoStage` are referenced by
   no screen, and their assets (`assets/avatar/duck.glb`, `juno_*.mp4`) are
   neither on disk nor in pubspec. The live stage is `PixelStage` only.
3. **LM Studio registry with no client** — `lmstudio_tools.dart` (1,150 lines,
   42 tools) references a `lmstudio_client.dart` that does not exist; nothing
   calls its public API. Likewise `AgentMemory.promptContext()` has no caller
   (memory is viewable/forgettable in the UI but is not injected into any
   prompt by this build).
4. **Wake-word EventChannel name mismatch** — Dart constructs
   `dev.hermescompanion.hermes_companion/wake_word_audio`; Kotlin registers
   `dev.hermescompanion/phone/wake_word_audio`. As written, the two strings
   do not match.
5. **Wake-word README drift** — `assets/wake_word/README.md` says Duckets
   wants the keyword "Hey Muse"; the Dart source and UI say the target phrase
   is "Hey Hermes". The bundled model is "Hey Jarvis" either way.
6. **Foreground service needs a Bluetooth permission that the manifest does
   not declare** — `startLinkService` requests `bluetoothConnect` at runtime
   (an Android 14 connected-device FGS requirement inherited from the Muse
   fork's BLE era); there is no BLE feature left in the app.
7. **Cleartext everywhere** — `usesCleartextTraffic=true`, plain `ws://` gadget
   link and plain-http local TTS; the design assumes a trusted tailnet/LAN.
8. **Release builds are debug-signed** (explicit TODO in `build.gradle.kts`).
9. **Fork residue** — license headers still read "Copyright (c) Meta Platforms"
   on most Dart files; `invoke.dart`/`chat_events.dart` retain Muse-era
   link/NDJSON shapes alongside the Hermes protocol; one chat label still
   says "Share to Juno".
10. **Auto-capture interval mismatch** — the settings model documents
    15/30/60/120/240-minute intervals; the Settings UI offers only
    Hourly / 6 hr / 12 hr / Daily presets.

---

*Counts at a glance: 6 tabs + 7 pushed screens + profile-picker sheet +
approval dialog; 87 advertised device actions (+1 duplicate advertisement,
+3 buddy aliases); 33 server→device message types; 15 device→server wire
types; 4 binary channels; 42 (unwired) LM Studio tools; 15 top-level
method-channel methods + 1 event channel; 24 manifest permissions.*

---

# Native Kotlin + Compose port — results (2026-12-16)

The native port lives in `native-app/` (applicationId
`com.duckets.hermescompanion`; debug builds take a `.dev` suffix so they
install BESIDE the shipping Flutter app, never over it).

## Verified on device (Moto G, serial ZT4227P8NK)

- `./gradlew assembleDebug` — BUILD SUCCESSFUL (AGP 9.1.0, Kotlin 2.4.0,
  Compose BOM 2025.09.00, compileSdk/targetSdk 36, minSdk 24).
- Installed `com.duckets.hermescompanion.dev` alongside the shipping app;
  the shipping app was not uninstalled, overwritten, or data-cleared.
- Launch → native Compose UI renders (Companion stage with bundled
  avatar, bottom nav: Companion / Chat / Dashboard / Device / More).
- Live gateway handshake against the production gateway
  (ws://100.68.208.113:8765/gadget): hello → challenge → HMAC auth →
  welcome → PAIRING, showing code `5JNDQKF8` and the approve command.
  After `hermes pairing approve gadget 5JNDQKF8` on the gateway, the app
  reached **"Paired and connected"** (device id `hg-c381ec1befab8f0b`).
  That test-device enrollment can be revoked on the gateway at any time.
- First-connect intro message behavior matches the Flutter build
  (one-time `hermes_intro_sent` flag).
- Found + fixed during verification: Android 14+ rejects a
  connectedDevice foreground service without a granted nearby-device
  permission — the service now falls back instead of crashing the app,
  and MainActivity requests BLUETOOTH_CONNECT up front. (This is the
  same requirement noted in inventory item 6.)

## Memory (dumpsys meminfo, same pressured phone, 2026-12-16 ~18:07 ET)

- Native .dev (fresh, connected): TOTAL PSS 152,162 KB — of which
  SwapPss 83,823 KB (dex/art pages swapped out under the phone's
  current memory pressure) and ~97 MB shared "System" pages; private
  dirty+clean ≈ 54 MB; Graphics 28 MB; Java Heap PSS 7 MB. One process,
  no WebView renderer process at all.
- Shipping Flutter app at the same moment: TOTAL PSS 112,663 KB
  (SwapPss 49,791 KB), Graphics 45 MB — plus any Chromium sandboxed
  renderer processes when its WebViews are live (two webview sandboxed
  processes were resident on the phone at 39–74 MB RSS each).
- Honest read: TOTAL PSS at this snapshot is swap-dominated on a
  thrashing phone and does NOT show a clean win; the structural wins
  are (a) no Chromium renderer process exists in the native build, and
  (b) the link lives in a real foreground service, the process class
  Android's LMK kills last — the property that fixes the LOW_MEMORY
  companion kills.

## Parity checklist (against the inventory above)

Ported:
- Gadget protocol v1 client: hello/challenge/auth (key + HMAC),
  welcome, pairing flow + screen, heartbeat/pong, silence watchdog,
  exponential-backoff reconnect (HermesClient.kt).
- All 33 server→device message types parsed; chat event translation
  (turn/transcript/status/reply delta+final/turn end), display cards,
  prompts (approval dialog + notification fallback, once/session/
  always/deny, per-tool always-allow persisted), choices, notices,
  profile roster + switching + thumbnails, face streams (RGB565→PNG)
  to the stage, spoken-reply audio streams → WAV playback.
- All 87 advertised actions + camera.capture + 3 buddy.* aliases, with
  the Dart gates (calls/SMS/speak, USB storage/serial) — app-layer
  handlers native; phone.*/usb.* delegate to the ported Kotlin bridges
  (PhoneBridge/ScreenControl/UsbOtg/UsbSerial, transformed from the
  Flutter app's own Kotlin).
- Screens: Companion (stage, caption, poses, display + interactive
  cards, hold-to-talk, pet tap), Chat (history persisted chat_history_v1
  max 200 + chat_meta_v1, profile picker, voice notes, new session,
  cancel), Dashboard, Device (health + system switches), Diagnostics,
  Activity, Media queue (real MediaPlayer transport), Agent Memory
  (status, pin/archive, always-allow revoke), Settings (every field of
  storage.dart incl. secrets in Keystore-encrypted storage), Pairing,
  Canvas, Live.
- Foreground service (id 0xC0FFEE, channel hermes_link, Stop action),
  battery whitelist posture unchanged.
- Voice: hold-to-talk + voice.listen via bridge WAV → PCM uplink;
  TTS routing android / OpenRouter / local (OpenAI-style speech API);
  wake word: full openWakeWord pipeline (melspec → embedding →
  classifier, 1280-sample chunks, threshold 0.8 − 0.6·sensitivity,
  2 s debounce) on the bridge PCM stream; Live mode loop
  (listen → 2 s silence → send → think → speak, 5 min idle end).
- Home Assistant REST (states/call), MQTT publish + HA discovery
  bridge (30 s state cadence), auto-capture scheduler, share intents,
  notification listener + accessibility services, USB attach filter.

Partial / different-by-design:
- sendChat attachments: the Flutter build's sendChat silently drops
  attachment bytes (only a fallback label is sent); the native port
  keeps that wire behavior for parity but stores the attachment
  locally and renders it in chat. The gateway still receives text only.
- Canvas documents render in a sandboxed WebView — the single WebView
  in the app, justified: canvas docs are arbitrary agent-authored
  HTML/SVG, as in the Flutter build. Core UI is 100% native Compose.
- Media queue playback uses Android MediaPlayer (Flutter used
  audioplayers); status payload shape matches, transport is native.
- Scene store keys scenes by id (the Dart store's title is folded
  into the id field in results).
- The 42 LM Studio tools in lmstudio_tools.dart ship in the Flutter
  app without a client loop (registry only); the native port exposes
  the same capabilities through the command executor and does not
  re-add the dead registry.
- display.draw_url returns real decoded width/height; Dart returned
  the stage size. Gateway-visible behavior (image drawn + cached) is
  identical.

Missing:
- Nothing in the inventory is unimplemented. Untested end-to-end
  (code present, needs a live scenario): USB serial/OTG actions
  (no device attached during verification), HA/MQTT against a live
  broker, wake-word detection against real speech, Live mode full
  loop against a live turn.

## Design parity pass (2026-12-16 evening, owner feedback)

The first native build used a default Material scaffold (bottom
navigation bar, stock palette) — rejected by the owner: a port
carries the LOOK too. The UI was restyled from hermes_theme.dart and
screenshots of the running Flutter app:

- Exact palette: indigo #5A3FD4, deep indigo #2A1A6E, gold #D9A441,
  ink #0A0618, night #150E2E, card #221650, mist #F5F1E8, input fill
  #1E1745.
- Full-screen glossy bubble backdrop (the app's own
  hermes-bg-glossy.png) behind every screen; transparent scaffold.
- Floating bubble top bar (gradient + gloss band + white 22% border):
  circular menu button, glossy logo, dashboard pulse button, white
  bold 20sp title, theme moon, battery %.
- Navigation is the original's slide-in drawer (ink background, logo
  header, #22FFFFFF divider, active row inside a HermesBubble) over
  the same six destinations: Home, Chat, Device, Activity, Media,
  Settings. No bottom navigation bar anywhere.
- HermesBubble treatment (gradient, gloss, indigo shadow, radius 22)
  for cards, the caption bubble, and the drawer active row; indigo
  filled buttons radius 22; circular tinted icon buttons.
- Companion layout matches the original: profile chip under the top
  bar, mic glyph + letter-spaced status (READY) above the round
  stage, caption bubble beside the stage, green-dot agent chip,
  "Tap to pet, hold to talk" — tap pets, hold talks, on the stage
  itself (no separate talk button).

Side-by-side verification (Moto G, landscape): original Flutter
Companion vs native Companion and the open drawer were screenshot
and compared by eye. Remaining visual differences, honestly:

- The top-bar title is the gateway profile's name as the native
  client receives it ("Hermes"); the Flutter screenshot showed
  "Agent Smith". Same slot and treatment; the string is data.
- The drawer adds a "More" section (Dashboard, Agent memory, Canvas,
  Live, Diagnostics, Pairing) under the six original destinations;
  the Flutter build reaches those as pushed pages from inside
  screens instead. Styling is identical.
- The stage image is whatever character/face the gateway sends;
  both builds render the same source (observed: photo face first,
  then the drawn character).
- Chat keeps Material text-field chrome inside the Hermes palette;
  every other surface uses the bubble system.

Memory note for the restyled build: TOTAL PSS 222,924 KB with
SwapPss ~0 on a quiet phone (vs 152,162 KB with 83,823 KB swapped
under pressure earlier) — PSS on this 3.7 GB phone swings with
system state; the structural facts are unchanged: one process, no
Chromium renderer process, link in a foreground service.
