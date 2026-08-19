#!/usr/bin/env bash
# Part 1 - Boot it, unverified. Establish the integrity-only baseline and observe hand-off.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; . "$HERE/lib.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
echo "== Part 1: the integrity-only U-Boot lane hands an unsigned FIT to the payload =="

# Structural anatomy first: the signed canary shows what a listed configuration signature looks like.
sbt_verify_hashes
if "$SBT_IMAGES/mkimage" -V >/dev/null 2>&1; then
  # Under set -e an unguarded listing failure dies with its only diagnostic in a scratch file the
  # EXIT trap deletes, so each arm replays the tool's output before exiting.
  "$SBT_IMAGES/mkimage" -l "$SBT_IMAGES/kernel-unsigned.itb" >"$W/unsigned.list" 2>&1 \
    || { echo "!! TOOL ERROR: mkimage could not list the baseline FIT; its output was:"
         sed 's/^/     /' "$W/unsigned.list"; exit 1; }
  "$SBT_IMAGES/mkimage" -l "$SBT_IMAGES/kernel-v1.itb" >"$W/signed.list" 2>&1 \
    || { echo "!! TOOL ERROR: mkimage could not list the signed canary; its output was:"
         sed 's/^/     /' "$W/signed.list"; exit 1; }
  sbt_reject "$W/unsigned.list" 'Sign algo:' \
    || { echo "!! INPUT ERROR: the baseline FIT lists a configuration signature"; exit 1; }
  sbt_expect "$W/signed.list" 'Sign algo:    sha256,rsa2048:dev' \
    || { echo "!! CHECK ERROR: the signed canary did not list its expected signature"; exit 1; }
  echo ">> FIT anatomy confirmed: the challenge lists no configuration signature, the canary does."
  ANATOMY=yes
else
  # SBT_NO_SKIP=1 turns a missing runnable tool into an explicit failure instead of a skip.
  if [ "${SBT_NO_SKIP:-0}" = 1 ]; then
    echo "!! FATAL: SBT_NO_SKIP=1 and images/mkimage did not execute here. Skipping the FIT-anatomy"
    echo "!!        arms is not permitted on this run. Unverified without them: sbt_reject unsigned"
    echo "!!        'Sign algo:' and sbt_expect signed 'Sign algo:    sha256,rsa2048:dev'."
    exit 1
  fi
  ANATOMY=no
  echo ">> SKIP: images/mkimage cannot execute here (it is Linux x86-64; use the supported container)."
  echo ">>       The FIT-anatomy arms are skipped. The boot assertion below still runs, so this Part"
  echo ">>       still shows the handoff - but on this host it is NOT paired with the input check."
  echo ">>       Native execution is outside the support contract; use the Linux/amd64 container."
  # These records let the harness tell a skipped anatomy arm from a complete pass.
  echo "SBT-SKIP: images/mkimage cannot execute here"
  echo "SBT-UNVERIFIED: FIT-anatomy arms (sbt_reject unsigned 'Sign algo:', sbt_expect signed 'Sign algo:    sha256,rsa2048:dev')"
fi

sbt_boot_disk "$SBT_IMAGES/kernel-unsigned.itb" "$W/boot.img"
sbt_boot_flowA "$SBT_IMAGES/u-boot-nosign" "-" "$W/boot.img" | tee "$W/console.log" || true
echo
# TVAL 0x5f544253 = "SBT_": control reached the loaded payload's own bytes.
sbt_expect "$W/console.log" 'Loading Kernel Image' 'Starting kernel' 'TVAL: 000000005f544253'
if [ "$ANATOMY" = yes ]; then
  echo ">> FIT anatomy: no configuration signature listed; U-Boot reached 'Starting kernel'."
  echo ">> The integrity-only baseline transferred control without a configuration signature."
else
  echo ">> U-Boot reached 'Starting kernel' for this input."
  echo ">> NOT established here: that the FIT lists no configuration signature - the check that would"
  echo ">> show it needs a runnable mkimage, and this host has none. Re-run where one exists."
fi
