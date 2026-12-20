# Lời Community

Native macOS dictation and meeting notes, powered by a self-hosted speech gateway.

**Source preview. Licensing is pending; no open-source license has been granted yet.** See [license status](LICENSE-PENDING.md).

Lời captures microphone or system audio on the Mac. A configurable Python gateway runs Whisper **large-v3** for transcription and calls a local Ollama text model for polishing, translation and meeting notes. Model weights are downloaded separately. This package does not include a hosted service or an on-device Mac inference backend.

- Toggle dictation using Right Command, a Context Menu key or a custom shortcut; insert the result into the focused app, with clipboard fallback.
- Polish dictated text and maintain a personal correction dictionary.
- Translate selected text between English and Vietnamese with the default `Command + Control + T` shortcut.
- Record meetings with original transcript, Vietnamese translation and accumulating notes. Meeting recognition defaults to English; Auto is available.
- Keep meeting audio, transcript and notes on the Mac. Configure a recording time limit in Settings.
- Select microphone, theme, shortcuts and login startup behavior.

## Screenshots

Captured from the native community build with sample terminology. These screens show a fresh installation; configure your own gateway and macOS permissions before recording. No real meeting content or credentials are shown. Click an image to view it at full size.

<table>
  <tr>
    <td><strong>Voice dictation</strong><br><a href="docs/images/dictation.png"><img src="docs/images/dictation.png" alt="Native dictation screen with natural writing and verbatim modes" width="460"></a></td>
    <td><strong>Meeting setup</strong><br><a href="docs/images/meeting.png"><img src="docs/images/meeting.png" alt="Meeting language and sample vocabulary configuration before recording" width="460"></a></td>
  </tr>
  <tr>
    <td><strong>Personal dictionary</strong><br><a href="docs/images/dictionary.png"><img src="docs/images/dictionary.png" alt="Personal dictionary with a sample TypeScript pronunciation correction" width="460"></a></td>
    <td><strong>Themes and model settings</strong><br><a href="docs/images/settings.png"><img src="docs/images/settings.png" alt="Theme choices and self-hosted gateway configuration with large-v3 selected" width="460"></a></td>
  </tr>
</table>

## Get started

Requirements: macOS 15 or newer, full Xcode with Swift 6 for builds, Python 3.12 for the gateway, and Ollama for text processing. The normal gateway target is Linux with a compatible NVIDIA GPU and CUDA/cuDNN runtime. CPU mode is available for experiments but has not been benchmarked for interactive use.

Download the **Universal DMG installer** for Apple Silicon and Intel from [Releases](https://github.com/tungtv202/loi-muon-noi/releases). Open the `.dmg`, drag **Lời Community.app** onto **Applications**, then open it from Applications. Running the Mac app requires macOS 15 or newer and your own gateway configuration; Xcode and Python are needed only for building source or hosting the gateway. Previews are ad-hoc signed. Source ZIP, checksums and license status accompany the downloads.

Follow [setup](docs/SETUP.md), then build without replacing another installation:

```sh
scripts/package-app.sh
open "dist/Lời Community.app"
```

The local build is ad-hoc signed, not Apple Developer ID notarized. macOS permissions must be granted by the user; do not disable Gatekeeper globally. In Settings, enter your gateway URL and token, or configure your own SSH destination and enable the tunnel.

## Development

```sh
scripts/test-native.sh
scripts/test-gateway.sh
python3 scripts/audit-public.py
```

The default test suites use synthetic fixtures and do not require a running GPU gateway. Real-audio integration checks are opt-in and require private fixtures supplied locally; see [contributing](CONTRIBUTING.md).

Read [architecture](docs/ARCHITECTURE.md), [privacy](docs/PRIVACY.md), [security](SECURITY.md), [third-party notices](THIRD_PARTY_NOTICES.md), and the [release checklist](docs/RELEASE_CHECKLIST.md). This preview has limitations: speech recognition can omit or invent words, automatic insertion varies by target application, and notes need human verification.
