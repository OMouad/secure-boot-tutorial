#!/usr/bin/env bash
# entrypoint.sh - shared QEMU floor check (run/lib.sh), then exec the requested command.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../run/lib.sh
. "$ROOT/run/lib.sh"
# lib.sh defers the absent-QEMU case; this call handles it and fills the status line's variables.
sbt_require_qemu
echo "qemu-system-riscv64 $SBT_QEMU_VERSION >= pinned floor $SBT_QEMU_MIN - OK"
exec "$@"
