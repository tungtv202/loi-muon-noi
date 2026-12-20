#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
test_config=$(mktemp -d)
trap 'rm -rf "$test_config"' EXIT
export LOI_CONFIG_DIR="$test_config"
export LOI_TOKEN_FILE="$test_config/nonexistent-token"
export PYTHONPATH="$root/gateway${PYTHONPATH:+:$PYTHONPATH}"
exec_python=${PYTHON_BIN:-"$root/.venv/bin/python"}
"$exec_python" -m unittest discover -s gateway/tests -v
