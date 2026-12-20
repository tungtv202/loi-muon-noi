# Privacy and data lifecycle

The community app's default local data root is `~/Library/Application Support/LoiCommunity`. It stores configuration, personal dictionary, dictation history, meeting audio, transcripts, translations, notes and diagnostics as features are used. These files are local application data, not encrypted by the app; use macOS account security and FileVault where appropriate.

Tokens are stored under the separate `org.loi.community` Keychain service. The app reads selected text and uses Accessibility/clipboard operations to translate or insert text in other apps. Automatic insertion can fall back to the clipboard. Clipboard restoration is best effort; third-party clipboard managers may retain copied text.

Audio is sent to the gateway selected in Settings. Transcripts, vocabulary and text for polishing, translation and notes are sent to its configured Ollama service. The bundled gateway keeps processing state in memory and does not intentionally log audio or transcript content. Reverse proxies, service managers, crash reports or external model servers can have their own logging policies. Do not enable verbose content logging on confidential sessions.

Meeting recordings are kept on the Mac. Dictation audio is saved only when its explicit test-recording option is enabled. Dictionary correction monitoring observes edits associated with a recent insertion to suggest a saved correction; review suggestions before saving. Dictation during a meeting is excluded through the capture interval mechanism; acoustic pickup, capture boundaries and device routing still require real-world verification.

Use the app's available delete controls for individual items. To remove all community data, quit the community app, remove its local data directory and delete its Keychain item. Removing the app alone does not erase these records. Backups, exports and clipboard managers must be managed separately.

Gateway setup stores a random bearer token and a random installation UUID in `~/.config/loi-community`, plus downloaded models under `~/.cache/loi/models`. The UUID is not derived from machine identity. No analytics SDK is included in the app. Package/model downloads contact their upstream registries; review third-party tools' own network behavior.

Only sanitized source and the branding image are included in the source export. No personal recordings, model weights, tokens, user dictionary, private diagnostics or historical Git commits are bundled.
