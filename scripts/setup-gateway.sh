#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
python_bin=${PYTHON_BIN:-python3.12}
"$python_bin" -m venv .venv
.venv/bin/python -m pip install --disable-pip-version-check -r gateway/requirements.txt
.venv/bin/python - <<'PY'
from pathlib import Path
import os,secrets
directory=Path(os.environ.get('LOI_CONFIG_DIR',str(Path.home()/'.config/loi-community')))
directory.mkdir(mode=0o700,parents=True,exist_ok=True)
path=directory/'gateway-token'
try:
    fd=os.open(path,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
except FileExistsError:
    pass
else:
    with os.fdopen(fd,'w') as file:file.write(secrets.token_urlsafe(32))
path.chmod(0o600)
print('Gateway token created or preserved. Token contents were not printed.')
PY
printf '%s\n' 'Install the model with: .venv/bin/python scripts/download-model.py' 'Then configure gateway/gateway.env.example and start scripts/start-gateway.sh.'
