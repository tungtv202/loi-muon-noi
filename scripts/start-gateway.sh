#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
config_dir=${LOI_CONFIG_DIR:-"$HOME/.config/loi-community"}
env_file=${LOI_ENV_FILE:-"$config_dir/gateway.env"}
if [[ -f "$env_file" ]]; then
  set -a
  # This is a local, user-owned configuration file, never an uploaded file.
  source "$env_file"
  set +a
fi
export LOI_TOKEN_FILE=${LOI_TOKEN_FILE:-"$config_dir/gateway-token"}
export LOI_CONFIG_DIR="$config_dir"
python_bin="$root/.venv/bin/python"
[[ -x "$python_bin" ]] || { printf '%s\n' 'Run scripts/setup-gateway.sh first.' >&2; exit 1; }
if [[ $(uname -s) == Linux ]]; then
  site=$($python_bin -c 'import site; print(site.getsitepackages()[0])')
  libs=""
  for directory in "$site"/nvidia/*/lib; do
    [[ -d "$directory" ]] && libs="${libs:+$libs:}$directory"
  done
  export LD_LIBRARY_PATH="${libs}${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi
cd "$root/gateway"
umask 077
exec "$python_bin" -m uvicorn server:app --host 127.0.0.1 --port "${LOI_PORT:-18910}" --no-access-log --log-level warning
