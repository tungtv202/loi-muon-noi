# Architecture

`Sources/Loi` contains the native SwiftUI/AppKit application. `AppState` coordinates microphone/system capture, streaming, dictation insertion, meeting persistence and notes. Core types represent configuration, transcript segments, quality evidence and local records. Key handling and paste/selection transactions manage application focus and clipboard fallback.

`gateway/server.py` exposes authenticated HTTP and WebSocket APIs under `/v1`. `protocol.py` defines audio framing, `recognition.py` coordinates decoding/context, and `asr_quality.py` applies speech and alignment checks. The gateway uses faster-whisper/CTranslate2 for ASR and HTTP requests to Ollama for text tasks.

The scheduler prioritizes dictation over queued meeting recognition. Background quality repair yields to foreground work; an already executing GPU decode cannot be interrupted immediately. Retry identities and revisions keep repeated requests from creating duplicate transcript entries.

The Mac keeps audio before the network session becomes ready, and prepares models while running. Readiness tracks the gateway identity and configuration. These mechanisms reduce cold-start loss but cannot eliminate device initialization delays or server resource contention.

SSH is optional and accepts an explicitly configured destination. The app performs no LAN/Tailscale/cable route selection. Remote plain HTTP is rejected; HTTPS or an SSH loopback tunnel is required. The community app has no endpoint for terminating unrelated server workloads.

Tests cover state transitions, framing/retry behavior, scheduling, text guards, layout calculations and insertion transactions with synthetic fixtures. Real microphone, GPU model accuracy, capture permissions and application-specific paste behavior require separate opt-in acceptance testing.
