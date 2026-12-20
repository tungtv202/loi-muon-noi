# Release checklist

This source preview is prepared for `tungtv202/loi-muon-noi`. Before a licensed product release:

- Owner selects a license for original code and branding; replace LICENSE-PENDING.md.
- Publish only the sanitized snapshot. Do not push private history, branches, tags or remotes.
- Run native and gateway tests, public audit, gitleaks, and dependency audit on the exact release tree.
- Review source archive contents and scan the built app for local paths, credentials and certificate identity.
- Perform a clean-machine setup with a real large-v3 gateway, microphone and system-audio permissions. Verify dictation insertion in target apps and meeting retention/deletion.
- Decide whether to obtain Developer ID signing/notarization for wider app distribution. Current preview builds are ad-hoc signed.
- Enable an appropriate private vulnerability reporting channel on the selected repository.

Create the source archive with `python3 scripts/package-source.py`. It uses an explicit allowlist and excludes Git history, build caches, environments, recordings and runtime data. Do not zip the whole working directory. `.gitignore` alone does not remove previously tracked files; the public audit checks tracked files against the allowlist.

Build without installation using `scripts/package-app.sh`. Nothing in these scripts deploys to a personal server or publishes to GitHub.

For a local preview release, run `LOI_VERSION=0.1.0-beta.2 python3 scripts/package-release.py` after native and gateway tests pass. It builds arm64 and x86_64, forces ad-hoc signing, audits the app and source archive, mounts the DMG read-only to verify its contents/signature, and writes SHA-256 checksums. It requires gitleaks on PATH.

Pushing a version tag such as `v0.1.0-beta.2` runs the native and gateway checks on GitHub, then builds the Universal DMG and source ZIP and publishes a GitHub prerelease. The release job alone receives repository contents-write permission. Never move or reuse a published tag to replace a build; make a new version instead.
