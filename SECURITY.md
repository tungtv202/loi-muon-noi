# Security

Keep the gateway bound to loopback. Use the built-in SSH tunnel or a separately configured HTTPS reverse proxy for remote access. Never expose an unauthenticated Ollama service or plain HTTP gateway to an untrusted network.

The gateway requires a bearer token of at least 24 characters. Setup generates a random token with owner-only file permissions. The Mac stores the token in its own Keychain service. Do not place credentials in a URL, Git repository, issue, screenshot or shell command argument.

For a vulnerability, use GitHub private vulnerability reporting if it is enabled on the eventual repository, or contact the maintainer privately. Do not publish live credentials or recordings in an issue. No reporting endpoint has been established for this local preview.

Dependency and source scans reduce risk but are not a security certification. Review permissions, deployment configuration and model outputs before use with confidential material.
