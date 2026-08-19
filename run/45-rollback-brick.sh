#!/usr/bin/env bash
# Part 4.5 - Anti-rollback: ratchet freshness and observe availability lockout.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; . "$HERE/lib.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
cp "$SBT_IMAGES/env.img" "$W/env.img" \
  || { echo "FATAL: cannot prepare fresh rollback counter store" >&2; exit 1; }
boot(){ # $1=fit $2=fresh disk path
  local qemu_rc
  sbt_boot_disk "$1" "$2" \
    || { echo "FATAL: rollback arm setup failed; QEMU was not started" >&2; return 1; }
  sbt_boot_flowA "$SBT_IMAGES/u-boot-signed" "$SBT_IMAGES/control.dtb" "$2" "$W/env.img"
  qemu_rc=$?
  # A successful guest exit and timeout expiry are the only terminal outcomes this lab expects.
  case "$qemu_rc" in
    0|124) return 0 ;;
    *) echo "FATAL: QEMU ended unexpectedly (status $qemu_rc)" >&2; return "$qemu_rc" ;;
  esac
}
boot_arm(){ # $1=fit $2=fresh disk $3=console log
  local boot_rc
  # Capture without putting `boot` in if/|| status context, which would disable errexit inside it.
  set +e
  boot "$1" "$2" >"$3" 2>&1
  boot_rc=$?
  set -e
  if [ "$boot_rc" -ne 0 ]; then
    cat "$3" >&2
    return "$boot_rc"
  fi
}
# Capture to a file: a direct `boot ... | grep` can lose buffered console output at timeout expiry.
ratchet(){ grep -aE 'Ratchet|Anti-rollback OK|BLOCKED' "$1" || true; }
rc=0
# Steps 1 and 2 establish step 3; each is asserted explicitly.
echo "== 1) boot v1 (signed): ratchets the counter 0 -> 1 =="
boot_arm "$SBT_IMAGES/kernel-v1.itb" "$W/boot1.img" "$W/boot1.log"; ratchet "$W/boot1.log"
sbt_expect "$W/boot1.log" 'Ratcheting anti-rollback counter: 0 -> 1' 'Anti-rollback: counter committed at 1' 'Starting kernel' || rc=1
echo "== 2) boot v2 (signed, newer): ratchets 1 -> 2 =="
boot_arm "$SBT_IMAGES/kernel-v2.itb" "$W/boot2.img" "$W/boot2.log"; ratchet "$W/boot2.log"
sbt_expect "$W/boot2.log" 'Ratcheting anti-rollback counter: 1 -> 2' 'Anti-rollback: counter committed at 2' 'Starting kernel' || rc=1
echo "== 3) try v1 again -- also VALIDLY SIGNED, but older than the counter =="
boot_arm "$SBT_IMAGES/kernel-v1.itb" "$W/boot3.img" "$W/boot3.log"
# No `| head -N`: SIGPIPE(141) under pipefail would kill the script before the assertion.
grep -aE 'dev\+ OK|ROLLBACK BLOCKED|resetting' "$W/boot3.log" || true
echo
# Valid signature and freshness are separate decisions; sbt_refuse checks diagnostic AND halted hand-off.
sbt_refuse "$W/boot3.log" 'sha256,rsa2048:dev+ OK' 'ROLLBACK BLOCKED' || rc=1
echo ">> v1's signature is valid ('dev+ OK') and it is refused as stale ('ROLLBACK BLOCKED')."
echo ">> If no acceptable recovery path exists after the v2 ratchet, this is an availability lockout."
echo ">> The FAT environment is mutable teaching state; Part 4.7 attack 6 shows the valid-state replay case."
exit $rc
