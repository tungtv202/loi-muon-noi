# Community preview

Installable DMG preview of the native Mac app, with the self-hosted gateway source provided separately.

- macOS 15 or newer, Universal binary for Apple Silicon (arm64) and Intel (x86_64).
- Open the DMG and drag Lời Community.app onto Applications. Running the Mac app does not require Xcode or Python; the AI gateway must be configured separately.
- Dictation, text polishing, personal dictionary, selected-text translation and meeting notes.
- Whisper large-v3 remains the default. Configure your own speech gateway and Ollama service using the setup guide.
- Separate community storage and Keychain identifiers; no bundled token, SSH host, personal dictionary, recordings, transcripts or model weights.

The app is ad-hoc signed and is not Developer ID notarized. macOS may block first launch pending the user's security approval. Do not disable Gatekeeper globally. Source ZIP is also provided for building locally.

License selection is pending; this preview does not grant an open-source license. See LICENSE-PENDING.md and THIRD_PARTY_NOTICES.md before redistribution. Speech recognition and generated notes require human review.

The DMG and source ZIP are built from the tagged commit. SHA256SUMS accompanies the downloads. The DMG is mounted read-only to verify its app signature and contents before upload. Native tests, synthetic gateway tests, source secret scans and package privacy checks are required before automated publication; real meeting/GPU acceptance testing is not part of that workflow.
