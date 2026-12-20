# Local preparation validation

Validated on 2026-12-20, Apple Silicon, Swift 6.4.4 and Python 3.12. This report records source preparation checks; a licensed product release is still pending.

| Check | Result |
| --- | --- |
| Swift native tests | 122 executed: 113 passed, 9 opt-in integration tests skipped, 0 failures |
| Python gateway tests | 40 passed with synthetic audio/fake inference |
| Fresh connection configuration | Empty SSH host and glossary, SSH disabled by default, large-v3 retained, separate storage/Keychain |
| Setup/start smoke | Random token created with mode 600, preserved on rerun, not printed; loopback health works, protected endpoint rejects missing token |
| Public source guard | Personal home paths, private network addresses, credential URLs, email, unexpected binary metadata and out-of-allowlist tracked files checked |
| Gitleaks | No findings in the prepared directory; historical private repository scanned separately and not exported |
| pip-audit | No known vulnerabilities reported for gateway requirements at validation time |
| App packaging | Release build succeeded; ad-hoc signature verified; no personal home paths in packaged files |
| Icon | PNG reduced to image-data chunks; provenance/text metadata excluded |
| Archive verification | Source ZIP unpacked and rescanned with no findings; app ZIP unpacked and its code signature verified |
| Beta release packaging | Versioned packages and SHA-256 checksums; only the five expected app files included; ad-hoc identity enforced |

The dependency audit initially reported issues in the old Starlette and python-multipart versions. The community snapshot pins FastAPI 0.168.3, Starlette 1.11.2 and python-multipart 0.0.37 and passes the gateway tests after that update. No dependency or service was changed on an existing production installation.

For beta packaging, the shortcut recognizer now declares its initializer explicitly so older Xcode compilers can build it. The same 122 native tests pass locally after that fix. Tag publication additionally requires both hosted native and gateway checks; consult GitHub Actions for the result associated with each tag.

Universal DMG packaging builds arm64 and x86_64 slices, copies only the built app and generic installation instructions, and links to the system Applications directory. The image is mounted read-only to compare app contents with the audited bundle and verify its signature. No app profile or home-directory data is copied into the installer.

The public snapshot excludes private repository history, private documentation/QA reports, deployment paths and server hostnames, project-specific vocabulary, real audio/transcripts, credentials, hardware-derived installation identity and the personal server process-control extension. Source export uses a reviewed allowlist rather than `.gitignore` alone. Its scripts create no GitHub remote or public release. Four native UI screenshots were added using a separate fresh community profile and synthetic terminology; no real meeting was recorded for these screenshots.

Limits: these checks do not certify the absence of every secret or vulnerability. No fresh Linux/CUDA large-v3 inference, live meeting, third-party application insertion, clean-Mac permission flow or Intel hardware runtime test was performed for this packaging pass. Existing private meeting fixtures were not included or replayed for export validation. Universal previews are ad-hoc signed and are not Developer ID notarized. License selection remains pending.
