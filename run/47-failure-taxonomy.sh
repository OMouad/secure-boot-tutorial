#!/usr/bin/env bash
# Part 4.7 - The failure taxonomy. Six live attacks; Attack 6 is a state-replay lab.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SBT_ATTACK6_PROBE=0
if [ "${1-}" = "--attack6-structure-probe" ]; then
  SBT_ATTACK6_PROBE=1
else
  . "$HERE/lib.sh"
  W="$(mktemp -d)" || exit 1; trap 'rm -rf "$W"' EXIT
  KEY="$SBT_IMAGES/control.dtb"
fi
rc=0; a6rc=0
die(){ echo "ATTACK-6-SETUP: FAIL: $*" >&2; exit 1; }
must(){ "$@" || die "required operation failed: $*"; }
digest(){ sha256sum "$1" | awk '{print $1}'; }
qemu_terminal(){ # $1=status $2=log, after the QEMU command has completed
  case "$1" in
    0|124) return 0 ;;
    *) die "QEMU ended unexpectedly (status $1); refusing to interpret $2" ;;
  esac
}

boot(){
  local fit="$1" env="$2" log="$3"
  local disk="${log%.log}.boot.img" qemu_rc
  must sbt_boot_disk "$fit" "$disk"
  sbt_boot_flowA "$SBT_IMAGES/u-boot-signed" "$KEY" "$disk" "$env" >"$log" 2>&1
  qemu_rc=$?
  case "$qemu_rc" in
    0|124) return 0 ;;
    *) die "QEMU ended unexpectedly (status $qemu_rc); refusing to interpret $log" ;;
  esac
}
check(){ local l="$1" log="$2"; shift 2; if sbt_expect "$log" "$@" >/dev/null 2>&1; then echo "  [OK] $l"; else echo "  [FAIL] $l"; sbt_expect "$log" "$@" | sed 's/^/    /'; rc=1; fi; }
refuse(){ local l="$1" log="$2"; shift 2; if sbt_refuse "$log" "$@" >/dev/null 2>&1; then echo "  [OK] $l"; else echo "  [FAIL] $l"; sbt_refuse "$log" "$@" | sed 's/^/    /'; rc=1; fi; }
record(){ echo "$1"; }

attack2(){
  local disk="$W/attack2.boot.img" env="$W/attack2.env.img" log="$W/attack2.log"
  echo "#2 wrong key (authenticity):"
  must cp "$SBT_IMAGES/env.img" "$env"
  must sbt_boot_disk "$SBT_IMAGES/kernel-wrongkey.itb" "$disk"
  sbt_boot_flowA "$SBT_IMAGES/u-boot-signed" "$KEY" "$disk" "$env" >"$log" 2>&1
  qemu_terminal "$?" "$log"
  refuse "refused, and it did NOT boot" "$log" 'Failed to verify required signature'
}

attack4(){
  local disk="$W/attack4.boot.img" env="$W/attack4.env.img" log="$W/attack4.log"
  echo "#4 forge the version (authenticated freshness -- the counter's INPUT must be signed):"
  must cp "$SBT_IMAGES/env.img" "$env"
  must sbt_boot_disk "$SBT_IMAGES/kernel-v1-forgedver.itb" "$disk"
  sbt_boot_flowA "$SBT_IMAGES/u-boot-signed" "$KEY" "$disk" "$env" >"$log" 2>&1
  qemu_terminal "$?" "$log"
  refuse "forged v1 script refused: Bad Data Hash (edited script hash vs signed node)" "$log" 'Bad Data Hash'
}

attack5(){
  local legacy_disk="$W/attack5-legacy.boot.img" legacy_log="$W/attack5-legacy.log"
  local signed_disk="$W/attack5-signed.boot.img" signed_env="$W/attack5-signed.env.img" signed_log="$W/attack5-signed.log"
  local legacy_qemu_rc
  echo "#5 legacy-format parser comparison (CRC/loading versus signed-lane policy):"
  must sbt_boot_disk "$SBT_IMAGES/kernel-legacy.uImage" "$legacy_disk"
  sbt_boot_flowA "$SBT_IMAGES/u-boot-nosign" "-" "$legacy_disk" >"$legacy_log" 2>&1
  legacy_qemu_rc=$?
  qemu_terminal "$legacy_qemu_rc" "$legacy_log"
  check "nosign parsed legacy uImage (legacy banner, CRC OK, Loading Kernel Image, Device tree not found or missing FDT support)" "$legacy_log" 'Booting kernel from Legacy Image' 'Verifying Checksum ... OK' 'Loading Kernel Image' 'Device tree not found or missing FDT support' 'Please RESET the board'
  if sbt_reject "$legacy_log" 'Starting kernel'; then
    echo "  [OK] nosign legacy parser did not reach Starting kernel"
  else
    echo "  [FAIL] nosign legacy parser reached Starting kernel"; rc=1
  fi
  if [ "$legacy_qemu_rc" -eq 124 ]; then
    echo "  [OK] nosign legacy parser timed out after requesting a reset"
  else
    echo "  [FAIL] nosign legacy parser did not take the expected timeout path (status $legacy_qemu_rc)"; rc=1
  fi
  if sbt_reject "$legacy_log" 'Verifying Hash Integrity'; then
    echo "  [OK] nosign legacy parser did not enter the FIT hash-integrity path"
  else
    echo "  [FAIL] the nosign legacy parser entered the FIT hash-integrity path"; rc=1
  fi
  must cp "$SBT_IMAGES/env.img" "$signed_env"
  must sbt_boot_disk "$SBT_IMAGES/kernel-legacy.uImage" "$signed_disk"
  sbt_boot_flowA "$SBT_IMAGES/u-boot-signed" "$KEY" "$signed_disk" "$signed_env" >"$signed_log" 2>&1
  qemu_terminal "$?" "$signed_log"
  refuse "signed lane refused legacy input because legacy image support is disabled" "$signed_log" 'Wrong Image Type for bootm command'
}

# Each arm names its input and expected console evidence; the sequence runs in curriculum order.
require_attack6_definitions(){
  local a6_name
  for a6_name in attack6_setup attack6_intact attack6_one_byte_proof attack6_raw_edit attack6_valid_replay attack6_differential attack6_run; do
    command builtin declare -F "$a6_name" >/dev/null 2>&1 || { echo "ATTACK-6-STRUCTURE: FAIL: missing helper $a6_name" >&2; return 1; }
  done
  return 0
}

attack6_setup(){
  must sbt_verify_hashes
  SOURCE_ENV_SHA="$(digest "$SBT_IMAGES/env.img")" || die "cannot hash images/env.img"
  must cp "$SBT_IMAGES/env.img" "$W/pristine.img"
  must mcopy -i "$W/pristine.img" ::uboot.env "$W/pristine.env"
  must mcopy -i "$W/pristine.img" ::uboot.env "$W/pristine.reextract"
  must cmp "$W/pristine.env" "$W/pristine.reextract"
  must cp "$SBT_IMAGES/env.img" "$W/state2.img"
  boot "$SBT_IMAGES/kernel-v2.itb" "$W/state2.img" "$W/v2.log"
  if sbt_expect "$W/v2.log" 'sha256,rsa2048:dev+ OK' 'Ratcheting anti-rollback counter: 0 -> 2' 'Anti-rollback: counter committed at 2' 'Loading Kernel Image' 'Starting kernel' 'TVAL: 000000005f544253'; then
    record 'ATTACK-6-SETUP: PASS: manifest-verified pristine state; signed v2 committed 0->2 and booted'
  else
    die "signed v2 did not establish the state2 master"
  fi
}

attack6_intact(){
  must cp "$W/state2.img" "$W/intact.img"
  boot "$SBT_IMAGES/kernel-v1.itb" "$W/intact.img" "$W/intact.log"
  if sbt_refuse "$W/intact.log" 'ROLLBACK BLOCKED'; then
    record 'ATTACK-6-INTACT: PASS: CRC-valid state2 refused signed v1'
  else
    rc=1; a6rc=1; echo 'ATTACK-6-INTACT: FAIL: intact state2 did not refuse v1' >&2
    return 1
  fi
}

attack6_one_byte_proof(){
  raw_changes="$(cmp -l "$W/raw.before" "$W/raw.after" || true)"
  if [ "$(printf '%s\n' "$raw_changes" | grep -c .)" -eq 1 ] && printf '%s\n' "$raw_changes" | awk '$1 > 4 && $2 == 62 && $3 == 61 { ok=1 } END { exit !ok }'; then
    :
  else
    die 'raw edit was not exactly ASCII 2->1 outside the retained CRC'
  fi
}

attack6_raw_edit(){
  must cp "$W/state2.img" "$W/raw.img"
  must mcopy -i "$W/raw.img" ::uboot.env "$W/raw.before"
  must cp "$W/raw.before" "$W/raw.after"
  raw_offset="$(LC_ALL=C grep -abo 'rollback_min=2' "$W/raw.after" | sed -n '1{s/:.*//;p;}')"
  [ -n "$raw_offset" ] || die 'rollback_min=2 is absent or ambiguous in state2 env blob'
  raw_digit=$((raw_offset + 13))
  printf '1' | dd of="$W/raw.after" bs=1 seek="$raw_digit" count=1 conv=notrunc >/dev/null 2>&1 || die 'one-byte raw edit failed'
  must dd if="$W/raw.before" of="$W/raw.before.crc" bs=1 count=4 >/dev/null 2>&1
  must dd if="$W/raw.after" of="$W/raw.after.crc" bs=1 count=4 >/dev/null 2>&1
  must cmp "$W/raw.before.crc" "$W/raw.after.crc"
  attack6_one_byte_proof || return 1
  must mdel -i "$W/raw.img" ::uboot.env
  must mcopy -i "$W/raw.img" "$W/raw.after" ::uboot.env
  must mcopy -i "$W/raw.img" ::uboot.env "$W/raw.reextract"
  must cmp "$W/raw.after" "$W/raw.reextract"
  boot "$SBT_IMAGES/kernel-v1.itb" "$W/raw.img" "$W/raw.log"
  if sbt_refuse "$W/raw.log" 'bad CRC' 'ROLLBACK FAIL-CLOSED'; then
    record 'ATTACK-6-RAW-EDIT: PASS: one-byte stale-CRC edit failed closed; signed v1 did not boot'
  else
    rc=1; a6rc=1; echo 'ATTACK-6-RAW-EDIT: FAIL: stale-CRC raw edit was not refused' >&2
    return 1
  fi
}

attack6_valid_replay(){
  must cp "$W/state2.img" "$W/replay.img"
  must mdel -i "$W/replay.img" ::uboot.env
  must mcopy -i "$W/replay.img" "$W/pristine.env" ::uboot.env
  must mcopy -i "$W/replay.img" ::uboot.env "$W/replay.reextract"
  must cmp "$W/pristine.env" "$W/replay.reextract"
  boot "$SBT_IMAGES/kernel-v1.itb" "$W/replay.img" "$W/replay.log"
  if sbt_expect "$W/replay.log" 'sha256,rsa2048:dev+ OK' 'Ratcheting anti-rollback counter: 0 -> 1' 'Anti-rollback: counter committed at 1' 'Loading Kernel Image' 'Starting kernel' 'TVAL: 000000005f544253'; then
    record 'ATTACK-6-VALID-REPLAY: PASS: pristine CRC-valid state replay let signed v1 ratchet and boot'
  else
    rc=1; a6rc=1; echo 'ATTACK-6-VALID-REPLAY: FAIL: valid prior-state replay did not boot v1' >&2
    return 1
  fi
}

attack6_differential(){
  if [ "$a6rc" -eq 0 ] && [ "$(digest "$SBT_IMAGES/env.img")" = "$SOURCE_ENV_SHA" ]; then
    record 'ATTACK-6-DIFFERENTIAL: PASS: intact and raw arms refused; valid replay booted; source env.img unchanged'
  else
    rc=1; echo 'ATTACK-6-DIFFERENTIAL: FAIL: a predicate failed or images/env.img changed' >&2
    return 1
  fi
}

attack6_run(){
  echo "#6 valid prior-state replay (freshness state, not boot logic):"
  attack6_setup || return 1
  attack6_intact || return 1
  attack6_raw_edit || return 1
  attack6_valid_replay || return 1
  attack6_differential || return 1
}

taxonomy_verdict(){
  [ "$rc" -eq 0 ] && echo 'taxonomy: all live attacks behaved as documented' || echo 'taxonomy: a row misbehaved'
}

# ATTACK6-PROBE-GATE-BEGIN
if [ "$SBT_ATTACK6_PROBE" -eq 1 ]; then
  if require_attack6_definitions; then
    echo 'ATTACK-6-STRUCTURE: PASS: all required Attack-6 helpers are active definitions'
    exit 0
  fi
  echo 'ATTACK-6-STRUCTURE: FAIL: Attack-6 helper definitions are unavailable' >&2
  exit 1
fi
# ATTACK6-PROBE-GATE-END

# ATTACK6-TOPLEVEL-LINEAR-BEGIN
attack2
attack4
attack5
if attack6_run; then
  :
else
  rc=1
  echo 'ATTACK-6-ORCHESTRATION: FAIL: Attack-6 helper execution failed' >&2
fi
echo '#1 corrupt the kernel (integrity) -> run/04-tamper.sh (Bad Data Hash)'
echo '#3 downgrade (freshness)          -> run/45-rollback-brick.sh (ROLLBACK BLOCKED)'
echo '#7 CVE-2020-10648: #conf-1 is defense in depth; apply the verifier fix/upgrade to remediate -- see parts/47-failure-taxonomy.md.'
echo ''
taxonomy_verdict
exit "$rc"
# ATTACK6-TOPLEVEL-LINEAR-END
