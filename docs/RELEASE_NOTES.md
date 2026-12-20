# Community preview

First downloadable preview of the native Mac app and self-hosted gateway source.

- macOS 15 or newer, Apple Silicon (arm64).
- Dictation, text polishing, personal dictionary, selected-text translation and meeting notes.
- Whisper large-v3 remains the default. Configure your own speech gateway and Ollama service using the setup guide.
- Separate community storage and Keychain identifiers; no bundled token, SSH host, personal dictionary, recordings, transcripts or model weights.

The app is ad-hoc signed and is not Developer ID notarized. macOS may block first launch pending the user's security approval. Do not disable Gatekeeper globally. Source ZIP is also provided for building locally.

License selection is pending; this preview does not grant an open-source license. See LICENSE-PENDING.md and THIRD_PARTY_NOTICES.md before redistribution. Speech recognition and generated notes require human review.

Both archives are built from the tagged commit. SHA256SUMS accompanies the downloads. Native tests, synthetic gateway tests, source secret scans and archive privacy checks are required before automated publication; real meeting/GPU acceptance testing is not part of that workflow.
