# Contributing

This is a local release preparation snapshot. Contribution and redistribution terms await the owner's license decision.

Keep code changes focused and include meaningful checks for behavior changes. Use synthetic fixtures: never submit real meeting recordings, transcripts, screenshots containing personal information, tokens, server addresses, user dictionaries or diagnostic logs.

Validation:

```sh
scripts/test-native.sh
scripts/test-gateway.sh
python3 scripts/audit-public.py
gitleaks dir --redact --no-banner .
.venv/bin/pip-audit -r gateway/requirements.txt
```

Install gitleaks and pip-audit separately for release checks. Do not copy an existing private repository's Git history. Use the source exporter instead of archiving the whole working directory.

Optional native integration tests use environment variables beginning with `LOI_TEST_`, `LOI_REAL_GATEWAY`, `LOI_QUALITY_`, or `LOI_MIC_`; inspect the relevant test before enabling it. Real tests can send audio to the configured gateway, capture a microphone, or interact with a focused application. Do not run them during a live meeting. Never commit private fixtures or opt-in environment files.
