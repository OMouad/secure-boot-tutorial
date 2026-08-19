#!/usr/bin/env bash
# Part 4.6 - observe the read-only first-stage storage model. Flow B remains a design boundary.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; . "$HERE/lib.sh"; rc=0
W=""; PF=""; LOG=""; FIFO_OPEN=0; CLEAN=0; FINALIZED=0

# One owner for normal exit and every signal; the scratch copy is evidence after an interruption,
# so it is removed only after the pflash predicates completed.
finalize(){
  [ "$FINALIZED" = 0 ] || return 0
  FINALIZED=1
  # A second HUP/INT/TERM while wait reaps the direct PID stays within this bounded cleanup path.
  trap '' HUP INT TERM
  if [ "$FIFO_OPEN" = 1 ]; then exec 9>&- 2>/dev/null || :; FIFO_OPEN=0; fi
  case "${SBT_TG_STATE:-READY}" in OWNED|STARTING_UNOWNED) sbt_tg_stop || :;; esac
  if [ "$CLEAN" = 1 ] && [ "${SBT_TG_STATE:-}" = STOPPED_SAFE ] && [ -n "$W" ]; then rm -rf "$W"; fi
}
trap 'finalize' EXIT
trap 'finalize; exit 129' HUP
trap 'finalize; exit 130' INT
trap 'finalize; exit 143' TERM

echo "== First-stage storage: U-Boot runs XIP from a READ-ONLY pflash =="

# The two discriminators make the storage observation concrete:
#   XIP  OpenSBI enters S-mode at 0x20000000, the flash window itself; a DRAM boot enters at 0x80200000.
#   R/O  the guest erases the booted sector and reads it back; the bytes remain when the drive is read-only.

sbt_require_qemu || exit 1
sbt_verify_hashes || exit 1
sbt_timeout_group_load || exit 1
sbt_timeout_resolve || exit 1
W="$(mktemp -d)" || { echo "FATAL: could not create pflash scratch directory" >&2; exit 1; }

# Work on a copy; verification compares the copy's host hash and the guest read-back.
PF="$W/pflash0.bin"; LOG="$W/p46.log"
cp "$SBT_IMAGES/u-boot-pflash.bin" "$PF"
BEFORE="$(sha256sum < "$PF" | cut -d' ' -f1)"
# Read U-Boot's first instruction word from the file so the read-back follows the generated image.
WORD0="$(od -A n -t x4 -N 4 "$PF" | tr -d ' \n')"

: > "$LOG"; mkfifo "$W/in"
# Launch the timeout group directly so its process group owns every QEMU descendant.
SBT_TG_STDIN="$W/in"; SBT_TG_LOG="$LOG"
sbt_tg_start "$SBT_TIMEOUT" "$SBT_QEMU" -M virt -m "$SBT_MEM" -smp "$SBT_SMP" -nographic \
  -drive "if=pflash,format=raw,unit=0,file=$PF,readonly=on" \
  || { echo "CANNOT ASSERT: timeout process group was not safely owned; retaining $W" >&2; exit 1; }
QPID="$SBT_TG_PID"
# FIFO open read-write so the launch does not block waiting for a reader.
exec 9<>"$W/in"
FIFO_OPEN=1
sbt_tg_claim || { echo "CANNOT ASSERT: timeout process group was not safely owned; retaining $W" >&2; exit 1; }

# Wait for a boot marker, not a guessed sleep; filter the file QEMU has already written.
seen(){  # $1=fragment  $2=occurrences needed  $3=deciseconds to wait
  local i=0
  while :; do
    [ "$(grep -oaF "$1" "$LOG" 2>/dev/null | wc -l)" -ge "$2" ] && return 0
    # QEMU gone: look once more (it may have flushed on the way out), then give up rather than spin.
    sbt_tg_alive || { [ "$(grep -oaF "$1" "$LOG" 2>/dev/null | wc -l)" -ge "$2" ]; return $?; }
    [ "$i" -ge "$3" ] && return 1
    sleep 0.1; i=$((i+1))
  done
}

if seen 'Hit any key to stop autoboot' 1 200; then
  printf '\n' >&9                     # stop the countdown and take the shell
  # Read the boot word, erase its sector, read again; the second `20000000: ` line is the read-back.
  printf 'md.l 0x20000000 1; erase 0x20000000 +0x20000; md.l 0x20000000 1\n' >&9
  seen '20000000: ' 2 300 || true
fi
exec 9>&-; FIFO_OPEN=0
if ! sbt_tg_stop; then
  echo "CANNOT ASSERT: QEMU timeout group was not proven gone; retaining $W" >&2
  exit 1
fi
AFTER="$(sha256sum < "$PF" | cut -d' ' -f1)"

LC_ALL=C tr -d '\r\000' < "$LOG" > "$W/console.txt"
# Squeeze space runs: the ADDRESS must be exact, OpenSBI's column width need not be.
sed 's/  */ /g' "$W/console.txt" > "$W/squeezed.txt"
# `sed -n 2p`, not `tail -1`: with no erase there is only the pre-erase read, which would have passed.
grep -a '^20000000: ' "$W/console.txt" > "$W/reads.txt"
sed -n '2p' "$W/reads.txt" > "$W/readback.txt"

# (a) XIP, and thereby pflash0: this machine maps the flash window at 0x20000000.
if sbt_expect "$W/squeezed.txt" 'Domain0 Next Address : 0x0000000020000000'; then
  echo "  [OK] XIP from pflash0: OpenSBI enters S-mode at 0x20000000, the flash window itself"
  echo "       (a -kernel or -device loader payload is copied into DRAM and entered at 0x80200000)"
else echo "  [FAIL] the S-mode payload did not run from the flash window: this was not XIP from pflash0"; rc=1; fi

# (b) Precondition only: U-Boot prints this for either drive mode; the read-back supplies the result.
if sbt_expect "$W/console.txt" 'Erased 1 sectors'; then
  echo "  [OK] the guest really did try: U-Boot's CFI driver accepted an erase of the sector at 0x20000000"
else echo "  [FAIL] no erase reached the flash driver, so the read-back below would prove nothing"; rc=1; fi

# (c) A writable drive changes the read-back and the copy hash; a read-only drive preserves both.
if ! sbt_expect "$W/readback.txt" "20000000: $WORD0"; then
  echo "  [FAIL] the flash read-back after erase is not '20000000: $WORD0'"
  echo "         (an empty read-back means the second md.l never printed -- see CANNOT ASSERT above)"; rc=1
elif [ "$BEFORE" != "$AFTER" ]; then
  echo "  [FAIL] the guest rewrote the backing FILE, whatever the guest could still read:"
  echo "         sha256 $BEFORE -> $AFTER"; rc=1
else
  echo "  [OK] and it changed nothing: 0x20000000 still reads $WORD0 after the erase, and the backing"
  echo "       file's sha256 is unmoved -- the running system cannot rewrite pflash0."
fi
echo "  The storage evidence comes from the read-back and host hash: QEMU drops the guest write while"
echo "  U-Boot still prints 'Erased 1 sectors'. Read-only pflash models an unwritable first-stage medium."

# Flow B stays a design boundary: no enforcing SPL implementation or negative arm exists here, so
# it gets an explicit status record rather than the SBT-SKIP protocol.
echo
if [ "$rc" -eq 0 ]; then
  echo "PFLASH-LAB: PASS"
else
  echo "PFLASH-LAB: FAIL"
fi
echo "== DESIGN BOUNDARY: a verifying link below U-Boot proper (Flow B) =="
echo "FLOW-B-STATUS: NOT DEMONSTRATED; NO ENFORCEMENT VERDICT IS CLAIMED"
echo "  Part 4.6 describes the lower link and what would be required to make it enforceable."
echo "  The executable PASS/FAIL above reports only the read-only pflash result."
CLEAN=1
exit $rc
