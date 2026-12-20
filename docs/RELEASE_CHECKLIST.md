# Release checklist

This source preview is prepared for `tungtv202/loi-muon-noi`. Before a licensed product release:

- Owner selects a license for original code and branding; replace LICENSE-PENDING.md.
- Publish only the sanitized snapshot. Do not push private history, branches, tags or remotes.
- Run native and gateway tests, public audit, gitleaks, and dependency audit on the exact release tree.
- Review source archive contents and scan the built app for local paths, credentials and certificate identity.
- Perform a clean-machine setup with a real large-v3 gateway, microphone and system-audio permissions. Verify dictation insertion in target apps and meeting retention/deletion.
- Decide whether to distribute source only or obtain Developer ID signing/notarization for a downloadable app. Current local builds are ad-hoc signed.
- Enable an appropriate private vulnerability reporting channel on the selected repository.

Create the source archive with `python3 scripts/package-source.py`. It uses an explicit allowlist and excludes Git history, build caches, environments, recordings and runtime data. Do not zip the whole working directory. `.gitignore` alone does not remove previously tracked files; the public audit checks tracked files against the allowlist.

Build without installation using `scripts/package-app.sh`. Nothing in these scripts deploys to a personal server or publishes to GitHub.
