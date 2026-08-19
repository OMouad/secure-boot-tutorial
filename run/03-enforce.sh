#!/usr/bin/env bash
# Part 3 - Enforce it. A validly signed kernel boots green, the payload that executes is the payload
# that was checked, and the PUBLIC KEY is what makes the difference between "verifies" and "refused".
set -euo pipefail
COMPACT=0
case "${1-}" in
  '') ;;
  --compact) COMPACT=1 ;;
  *) echo "usage: $0 [--compact]" >&2; exit 2 ;;
esac
HERE="$(cd "$(dirname "$0")" && pwd)"; . "$HERE/lib.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
rc=0
# THE CHAIN, in one place. README.md names this assertion by function; keep prose and assertion together.
chain(){ sbt_expect "$1" 'sha256,rsa2048:dev+ OK' 'Loading Kernel Image' 'Starting kernel' 'TVAL: 000000005f544253'; }

# The key-bearing control FDT, and the SAME FDT with the key removed - the whole differential.
# Both are generated runtime outputs, so sbt_verify_hashes refuses a swapped one.
KEY="$SBT_IMAGES/control.dtb"
NOKEY="$SBT_IMAGES/control-nokey.dtb"

# One boot, one log file, never a pipe into a filter.
# THE ENV DRIVE IS NOT OPTIONAL: the signed script fails closed without a counter store, and a
# signature-only assertion would report PASS on exactly that never-booted console.
boot(){  # $1=control-dtb  $2=itb  $3=logfile
  cp "$SBT_IMAGES/env.img" "$W/env.img"
  sbt_boot_disk "$2" "$W/boot.img"
  sbt_boot_flowA "$SBT_IMAGES/u-boot-signed" "$1" "$W/boot.img" "$W/env.img" >"$3" 2>&1 || true
}

echo "== Part 3: a VERIFYING U-Boot + the KEY in the control FDT - a signed kernel verifies and boots =="
boot "$KEY" "$SBT_IMAGES/kernel-v1.itb" "$W/good.log"
if [ "$COMPACT" -eq 1 ]; then
  sed -n -E '/sha256,rsa2048:dev\+ OK|Loading Kernel Image|Starting kernel|TVAL:/p' "$W/good.log"
else
  cat "$W/good.log"
fi
echo

# ------------------------------------------------------------------ 1. the WHOLE chain, not one line
# Four links, each invisible to a signature-only predicate:
#   dev+ OK                    the CONFIGURATION signature verified against the key in the live FDT
#   Loading Kernel Image to    BOOTM_STATE_LOADOS ran - the payload was actually copied to 0x88000000
#   Starting kernel            control was transferred
#   TVAL: ...5f544253          and what the CPU fetched was "SBT_", the first word of the verified payload
if chain "$W/good.log"; then
  echo ">> Signature verified ('dev+ OK'), payload LOADED, control transferred, and TVAL is 0x5f544253"
  echo ">>   = \"SBT_\" - the first four bytes of the verified payload. The thing that executed is the"
  echo ">>   thing that was checked. A green boot without that last link proves almost nothing."
else
  rc=1
  echo ">> [FAIL] the signed boot did not establish the complete verification-to-execution chain."
fi
echo

# ---------------------------------------------------- 2. the differential the reader was promised
# A GREEN SIGNED BOOT IS NOT EVIDENCE OF ENFORCEMENT - it looks identical with verification silently
# disabled. The evidence is the boot-vs-refuse flip on nothing but the key in the control FDT.
echo "== the differential: the same FITs, once with the key in the control FDT and once without =="

arm_refuse(){  # $1=label  $2=itb  $3..=diagnostics
  local label="$1" itb="$2"; shift 2
  boot "$KEY" "$itb" "$W/arm.log"
  if sbt_refuse "$W/arm.log" "$@"; then echo "  [OK]   $label"; else echo "  [FAIL] $label"; rc=1; fi
}
arm_boot(){  # $1=label  $2=itb
  local label="$1" itb="$2"
  boot "$NOKEY" "$itb" "$W/arm.log"
  # Assert control transfer AND the payload TVAL AND that the refusal diagnostic is gone. (Not
  # `chain`: with the key gone there is no 'dev+ OK' line to find - that is the point of the arm.)
  if sbt_expect "$W/arm.log" 'Starting kernel' 'TVAL: 000000005f544253' >/dev/null \
     && sbt_reject "$W/arm.log" 'Failed to verify required signature'; then
    echo "  [OK]   $label"
  else
    sbt_expect "$W/arm.log" 'Starting kernel' 'TVAL: 000000005f544253' >/dev/null \
      || echo "         (it did not reach an executed payload)"
    sbt_reject "$W/arm.log" 'Failed to verify required signature' \
      || echo "         (a required-signature failure is still on the console)"
    echo "  [FAIL] $label"; rc=1
  fi
}

echo "-- key PRESENT: the enforcing case"
arm_refuse "kernel-unsigned.itb  REFUSED - no signature to satisfy 'required = conf'" \
  "$SBT_IMAGES/kernel-unsigned.itb" "Failed to verify required signature 'key-dev'"
arm_refuse "kernel-wrongkey.itb  REFUSED - signed with keys/attacker.key" \
  "$SBT_IMAGES/kernel-wrongkey.itb" 'sha256,rsa2048:dev-  error!' "Failed to verify required signature 'key-dev'"
echo "-- key REMOVED (images/control-nokey.dtb): nothing left to enforce"
arm_boot "kernel-unsigned.itb  BOOTS - same bytes, no key, no policy" "$SBT_IMAGES/kernel-unsigned.itb"
arm_boot "kernel-wrongkey.itb  BOOTS - same bytes, no key, no policy" "$SBT_IMAGES/kernel-wrongkey.itb"

echo
echo ">> The two FITs that were REFUSED with the key present BOOT once it is removed. Nothing about"
echo ">> the images changed - only the policy in the control FDT. That boot-vs-refuse flip is the"
echo ">> proof that *signatures*, not just hashes, are being enforced; and each refusal is asserted"
echo ">> as a DECISION (no 'Starting kernel', and a reset), not as the presence of a message."
exit $rc
