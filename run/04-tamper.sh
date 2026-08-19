#!/usr/bin/env bash
# Part 4 - The attack, the aha. Flip one byte; watch it refuse.
set -euo pipefail
COMPACT=0
case "${1-}" in
  '') ;;
  --compact) COMPACT=1 ;;
  *) echo "usage: $0 [--compact]" >&2; exit 2 ;;
esac
HERE="$(cd "$(dirname "$0")" && pwd)"; . "$HERE/lib.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
cp "$SBT_IMAGES/kernel-v1.itb" "$W/tampered.itb"
# grep -m1, not `| head -1`: head's early close means SIGPIPE(141), and pipefail under set -e
# would kill the script before the byte-flip or assertion.
OFF=$(grep -m1 -aboF 'SBT_DEMO_KERNEL_PAYLOAD' "$SBT_IMAGES/kernel-v1.itb" | cut -d: -f1); OFF=$((OFF+4096))
printf '\xff' | dd of="$W/tampered.itb" bs=1 seek="$OFF" count=1 conv=notrunc 2>/dev/null
echo "== Part 4: one byte flipped inside the kernel payload (offset $OFF), then boot the same signed U-Boot =="
sbt_boot_disk "$W/tampered.itb" "$W/boot.img"
# The env drive makes the flipped byte the ONLY possible cause of refusal; without it the signed
# script's fail-closed counter check would refuse for an unrelated reason.
cp "$SBT_IMAGES/env.img" "$W/env.img"
if [ "$COMPACT" -eq 1 ]; then
  sbt_boot_flowA "$SBT_IMAGES/u-boot-signed" "$SBT_IMAGES/control.dtb" "$W/boot.img" "$W/env.img" >"$W/console.log" 2>&1 || true
  sed -n -E '/sha256,rsa2048:dev\+ OK|Bad Data Hash|Starting kernel|resetting/p' "$W/console.log"
else
  sbt_boot_flowA "$SBT_IMAGES/u-boot-signed" "$SBT_IMAGES/control.dtb" "$W/boot.img" "$W/env.img" | tee "$W/console.log" || true
fi
echo
# sbt_refuse, not sbt_expect, for the second claim: "does NOT boot" is about control transfer, and
# a fragment assert could not tell a halted boot from a booted one.
sbt_expect "$W/console.log" 'sha256,rsa2048:dev+ OK'
sbt_refuse "$W/console.log" 'Bad Data Hash'
echo ">> The signature PASSED ('dev+ OK') but the HASH failed ('Bad Data Hash') - the tampered image does NOT boot:"
echo ">> 'Starting kernel' never appears and the board resets. Asserted, not narrated."
echo ">> Note: a byte-flip is caught by the integrity/hash check, not the signature. That distinction is the point."
