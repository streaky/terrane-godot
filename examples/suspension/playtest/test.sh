#!/usr/bin/env bash
set -euo pipefail
here=$(cd -- "$(dirname -- "$0")" && pwd)
exec "$here/../../../playtest/run.sh" "$here" 'Suspension playground playtest passed.' "$@"
