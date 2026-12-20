"""Explicit source export allowlist. Runtime and build data are never included."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PATTERNS = (
    '.gitignore', 'Package.swift', 'README.md', 'CONTRIBUTING.md',
    'LICENSE', 'LICENSE-PENDING.md', 'SECURITY.md', 'THIRD_PARTY_NOTICES.md',
    'docs/SETUP.md', 'docs/PRIVACY.md', 'docs/ARCHITECTURE.md',
    'docs/RELEASE_CHECKLIST.md', 'docs/VALIDATION.md',
    'docs/RELEASE_NOTES.md',
    'docs/images/dictation.png', 'docs/images/meeting.png',
    'docs/images/dictionary.png', 'docs/images/settings.png',
    'Sources/Loi/*.swift', 'Tests/LoiTests/*.swift',
    'gateway/*.py', 'gateway/requirements*.txt', 'gateway/gateway.env.example',
    'gateway/tests/test_*.py', 'scripts/*.py', 'scripts/*.sh', 'scripts/*.swift',
    'design/branding/loi-icon-a.png', '.github/workflows/*.yml',
)

def release_files(root=ROOT):
    return sorted({p for pattern in PATTERNS for p in root.glob(pattern) if p.is_file()})
