# Xiaozhi

A voice-assistant client for Android that talks to a
[Xiaozhi](https://github.com/78/xiaozhi-esp32) server (xiaozhi.me or
self-hosted). Hold to talk, have a live voice call, type messages, or
let the assistant see through your camera.

## Requirements

- **Android 10 and up** (API 29+)
- A microphone and a camera
- A Xiaozhi server account (the model is chosen in the server console,
  not in this app)

## Features

- **Hold to talk** — press and hold the mic button; release to send.
- **Live call** — a phone-call-style screen with continuous listening:
  the assistant answers, then listens again automatically. Mute and
  hold-to-talk controls included.
- **Text chat** — type a message; the assistant replies by voice and
  in the chat.
- **Camera with simple recognition** — the assistant can ask to take a
  photo (`self.camera.take_photo` MCP tool); the photo is sent to the
  server's vision model and the answer comes back in the chat. You can
  also tap the camera button yourself. The in-app preview lets you
  switch between the front and rear camera, and the choice is
  remembered.
- **Activation pairing** — on first run the app shows a 6-digit code
  from the server; enter it in the console to pair the device.

## Settings

- **OTA URL / WebSocket URL** — the server endpoints.
- **Microphone source** — MIC (default, the normal primary mic) or
  CAMCORDER (routes to the top mic; use it if the phone's primary
  microphone is broken).
- **Camera** — front or rear, remembered for the camera button and the
  assistant's photo tool.
- **MAC address** — the stable device identity shown to the server.
  Changing it requires pairing the device again.

## Build

APKs are built by GitHub Actions (`.github/workflows/build-apk.yml`):
push to `main` and download the `app-release` artifact. The APK is
debug-signed; no keystore lives in this repo.

Local check (no Gradle build needed):

```bash
flutter pub get
flutter analyze
flutter test
```

Flutter 3.50.1, Android SDK 35, JDK 17.

## How it works

The protocol and state machine are a port of the official
[xiaozhi-esp32](https://github.com/78/xiaozhi-esp32) implementation:
hello, listen start/stop/detect, TTS start/stop, MCP tools, and the
idle / listening / speaking states.

Audio details that matter:

- Microphone: 16 kHz mono Opus, 60 ms frames, echo cancellation on,
  noise suppression off.
- Assistant voice: Opus decoded at **24 kHz** (the server's TTS rate)
  and played through a single long-lived `just_audio` player fed by a
  live WAV stream. No `flutter_sound` / `taudio` anywhere.

## Test steps

1. Install the APK and open the app. If a 6-digit code appears, pair
   the device in the console.
2. Type "hello" — the assistant should answer by voice.
3. Hold the mic button, say something, release — the reply should
   play, and the chat should show both sides.
4. Tap the phone icon for a live call; talk back and forth.
5. Tap the camera button, take a photo — the assistant should describe
   what it sees. Try the front/rear switch in the preview.
