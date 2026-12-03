#!/usr/bin/env bash
# F93 - runner da suite Python (TAP minimo). Sem rede, sem dependencia nova.
set -euo pipefail
cd "$(dirname "$0")/.."

PY="python"
command -v python >/dev/null 2>&1 || PY="python3"

echo "1..1"
if "$PY" -I -c "import sys,unittest; sys.path[:0]=['lib','bin']; r=unittest.main(module=None, argv=['x','discover','-s','tests/F93','-p','test_*.py','-t','.'], exit=False); sys.exit(not r.result.wasSuccessful())"; then
  echo "ok 1 - F93 python suite"
else
  echo "not ok 1 - F93 python suite"
  exit 1
fi
