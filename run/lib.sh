#!/usr/bin/env bash
# run/lib.sh - shared harness for every run/NN-*.sh.
# Assembles the scenario's FAT boot disk with mtools, wraps QEMU with a timeout, and
# asserts golden console fragments so a step tells you it worked instead of guessing.
set -u
SBT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)"
SBT_IMAGES="$SBT_ROOT/images"
SBT_QEMU="${SBT_QEMU:-qemu-system-riscv64}"
SBT_MEM="${SBT_MEM:-256M}"; SBT_SMP="${SBT_SMP:-1}"
SBT_FITADDR="${SBT_FITADDR:-0x84000000}"
SBT_TIMEOUT="${SBT_TIMEOUT:-20}"

# Loaded only when a caller starts QEMU; `type -P` + --version rejects aliases and BSD lookalikes.
sbt_timeout_group_load(){
  [ "${_SBT_TIMEOUT_GROUP_LOADED:-0}" = 1 ] && return 0
  . "$SBT_ROOT/run/timeout-group.sh" || return 1
  _SBT_TIMEOUT_GROUP_LOADED=1
}
_sbt_timeout(){ sbt_timeout_group_load && sbt_timeout_resolve && "$SBT_TG_TIMEOUT" --kill-after=2s "$@"; }

# ------------------------------------------------------------------- the QEMU version floor
# The floor lives HERE because every boot path sources this file; the QEMU authority triple is read
# from VERSIONS and nowhere else, so policy and boot paths cannot drift.
SBT_QEMU_VERSION=""
SBT_QEMU_MIN=""

# Print the complete token after the single literal word `version` in the producer's output.
# rc=0 exactly one marker/token pair; rc=1 producer failed; rc=2 malformed call or no unique pair.
# Suffixed/odd tokens pass through for _sbt_vlt to reject. A second marker is rejected even when it
# repeats the first token - accepting it would make conflicting producer output fail open.
_sbt_qemu_version_token(){
  [ "$#" -eq 1 ] || return 2
  local qemu="$1"
  (
    local output word marker_count=0 expect_token=0 token=""
    if output="$("$qemu" --version 2>/dev/null)"; then
      :
    else
      return 1
    fi
    set -f
    # Whitespace-split the COMPLETE output with globbing off (`version *.*.*` must not name host
    # files); scan every word so a later conflicting marker is never hidden by the first match.
    # shellcheck disable=SC2086
    set -- $output
    for word in "$@"; do
      if [ "$expect_token" -eq 1 ]; then
        token="$word"
        expect_token=0
      fi
      if [ "$word" = version ]; then
        marker_count=$((marker_count + 1))
        expect_token=1
      fi
    done
    [ "$marker_count" -eq 1 ] || return 2
    [ "$expect_token" -eq 0 ] || return 2
    [ -n "$token" ] || return 2
    printf '%s\n' "$token"
    return 0
  )
}

# Accept exactly MAJOR.MINOR[.PATCH]; print `MAJOR MINOR PATCH` (missing patch as 0). Rejects
# leading zeroes, empty/extra components, prefixes/suffixes, and components over nine digits - the
# bound that makes plain shell arithmetic an exact comparison. rc=0 valid, rc=1 invalid; refusal
# of the incomparable surfaces as _sbt_vlt's rc=2.
_sbt_vlt_parse(){
  [ "$#" -eq 1 ] || return 1
  local v="$1" major rest minor patch part
  case "$v" in
    ''|*[!0-9.]*|.*|*.) return 1 ;;
  esac
  major=${v%%.*}
  rest=${v#*.}
  [ "$rest" != "$v" ] || return 1
  minor=${rest%%.*}
  if [ "$rest" = "$minor" ]; then
    patch=0
  else
    patch=${rest#*.}
    case "$patch" in ''|*.*) return 1 ;; esac
  fi
  for part in "$major" "$minor" "$patch"; do
    case "$part" in
      0) : ;;
      [1-9]*) : ;;
      *) return 1 ;;
    esac
    [ "${#part}" -le 9 ] || return 1
  done
  printf '%s %s %s\n' "$major" "$minor" "$patch"
  return 0
}

# Grammar-only wrapper; argument count still checked because `set -u` is in force.
_sbt_vlt_valid(){
  [ "$#" -eq 1 ] || return 1
  _sbt_vlt_parse "$1" >/dev/null
}

# Strict tri-state: rc=0 $1<$2, rc=1 $1>=$2, rc=2 malformed. The if/else status handling is not
# decoration: sourced under `set -e`, a failing command in statement position would kill the
# caller, and rc=2 must never become acceptance.
_sbt_vlt(){
  [ "$#" -eq 2 ] || return 2
  local lp rp lmajor lminor lpatch rmajor rminor rpatch
  local IFS=' '
  if lp=$(_sbt_vlt_parse "$1") && rp=$(_sbt_vlt_parse "$2"); then :; else return 2; fi
  if read -r lmajor lminor lpatch <<<"$lp" && read -r rmajor rminor rpatch <<<"$rp"; then
    :
  else
    return 2
  fi
  if [ "$lmajor" -lt "$rmajor" ]; then return 0; fi
  if [ "$rmajor" -lt "$lmajor" ]; then return 1; fi
  if [ "$lminor" -lt "$rminor" ]; then return 0; fi
  if [ "$rminor" -lt "$lminor" ]; then return 1; fi
  if [ "$lpatch" -lt "$rpatch" ]; then return 0; fi
  return 1
}

# Known-answer gate at source time. Nothing else here can observe the BELOW direction - every
# producer sits at or above the floor - so a comparator hardwired to "at or above" would pass every
# other check. The table asserts both directions, digit-length ordering, the lexical trap, the
# missing-patch default, and the malformed rc=2 shapes. `exit`, not `return`: see the enforcement
# block below.
_sbt_vlt_selfcheck(){
  local row left right want cmp
  for row in \
    '8.2.1 8.2.2 0' \
    '8.2.2 8.2.2 1' \
    '8.2.2 10.0.11 0' \
    '10.0.11 8.2.2 1' \
    '8.10.0 8.9.9 1' \
    '8.9.9 8.10.0 0' \
    '8.2 8.2.1 0' \
    '8.2.1 8.2 1' \
    '8.02.2 8.2.2 2' \
    '8.2.2.1 8.2.2 2' \
    '1234567890.0.0 8.2.2 2' \
    '8.2.2 8.2.1234567890 2'; do
    # Rows are digits, dots and single spaces; the split cannot glob or surprise.
    # shellcheck disable=SC2086
    set -- $row
    left="$1"; right="$2"; want="$3"
    if _sbt_vlt "$left" "$right"; then cmp=0; else cmp=$?; fi
    if [ "$cmp" -ne "$want" ]; then
      echo "FATAL: lib.sh version comparator failed its known-answer check ($left vs $right: got $cmp, want $want)" >&2
      return 1
    fi
  done
  return 0
}
_sbt_vlt_selfcheck || exit 1

# One executable's reported version against one floor; same tri-state as _sbt_vlt.
# SBT_QEMU_VERSION carries the parsed token for diagnostics; a failing producer leaves it empty.
_sbt_qemu_floor_cmp(){
  [ "$#" -eq 2 ] || return 2
  local qemu="$1" floor="$2" have tokenrc cmp
  SBT_QEMU_VERSION=""
  if have="$(_sbt_qemu_version_token "$qemu")"; then
    tokenrc=0
  else
    tokenrc=$?
  fi
  [ "$tokenrc" -eq 0 ] || return 2
  SBT_QEMU_VERSION="$have"
  if _sbt_vlt "$have" "$floor"; then
    cmp=0
  else
    cmp=$?
  fi
  case "$cmp" in 0|1) return "$cmp" ;; 2|*) return 2 ;; esac
}

# One strict authority triple from VERSIONS: QEMU_MIN must equal the true minimum of
# QEMU_VALIDATED, and QEMU_VERSION must be a unique member. Reparsed on every call - no stale cache.
_sbt_qemu_authority(){
  [ "$#" -eq 1 ] || return 2
  local vf="$1" line key value min_count=0 version_count=0 validated_count=0
  local validated="" true_min="" member cmp
  local -a members=()
  declare -A seen=()
  [ -r "$vf" ] || return 2
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      QEMU_MIN=*)
        min_count=$((min_count + 1)); value=${line#QEMU_MIN=}
        [ -n "$value" ] && case "$value" in *[[:space:]]*) return 1;; esac || return 1
        SBT_QEMU_MIN=$value;;
      QEMU_VERSION=*)
        version_count=$((version_count + 1)); value=${line#QEMU_VERSION=}
        [ -n "$value" ] && case "$value" in *[[:space:]]*) return 1;; esac || return 1
        SBT_QEMU_VERSION_DECL=$value;;
      QEMU_VALIDATED=*)
        validated_count=$((validated_count + 1)); validated=${line#QEMU_VALIDATED=}
        [ -n "$validated" ] && case "$validated" in *[[:space:]]*) return 1;; esac || return 1;;
      QEMU_MIN|QEMU_MIN[[:space:]]*|QEMU_VERSION|QEMU_VERSION[[:space:]]*|QEMU_VALIDATED|QEMU_VALIDATED[[:space:]]*) return 1;;
    esac
  done < "$vf" || return 2
  [ "$min_count" -eq 1 ] && [ "$version_count" -eq 1 ] && [ "$validated_count" -eq 1 ] || return 1
  case "$validated" in ,*|*,|*,,*) return 1;; esac
  IFS=, read -r -a members <<< "$validated"
  [ "${#members[@]}" -gt 0 ] || return 1
  for member in "${members[@]}"; do
    _sbt_vlt_valid "$member" || return 1
    [ -z "${seen[$member]+x}" ] || return 1
    seen[$member]=1
    if [ -z "$true_min" ]; then
      true_min=$member
    elif _sbt_vlt "$member" "$true_min"; then
      true_min=$member
    else
      cmp=$?
      [ "$cmp" -eq 1 ] || return 2
    fi
  done
  _sbt_vlt_valid "$SBT_QEMU_MIN" || return 1
  _sbt_vlt_valid "$SBT_QEMU_VERSION_DECL" || return 1
  [ "$SBT_QEMU_MIN" = "$true_min" ] || return 1
  [ -n "${seen[$SBT_QEMU_VERSION_DECL]+x}" ] || return 1
  SBT_QEMU_VALIDATED=$validated
  return 0
}

# Refuses - never warns - and deliberately does not cache: every caller reprobes --version.
sbt_require_qemu(){
  local vf="$SBT_ROOT/VERSIONS" have cmp
  SBT_QEMU_MIN=""
  SBT_QEMU_VERSION=""
  SBT_QEMU_VERSION_DECL=""
  SBT_QEMU_VALIDATED=""
  [ -f "$vf" ] || { echo "FATAL: VERSIONS is missing - the QEMU authority cannot be read" >&2; return 1; }
  if ! _sbt_qemu_authority "$vf"; then
    echo "FATAL: VERSIONS must contain one strict QEMU_MIN/QEMU_VERSION/QEMU_VALIDATED authority triple" >&2
    return 1
  fi
  command -v "$SBT_QEMU" >/dev/null 2>&1 \
    || { echo "FATAL: $SBT_QEMU is not on PATH. Install QEMU >= $SBT_QEMU_MIN, or use the Docker image." >&2; return 1; }
  if _sbt_qemu_floor_cmp "$SBT_QEMU" "$SBT_QEMU_MIN"; then cmp=0; else cmp=$?; fi
  have="$SBT_QEMU_VERSION"
  case "$cmp" in
    0)
      echo "FATAL: $SBT_QEMU $have is below the pinned floor $SBT_QEMU_MIN. Use the Docker image or upgrade QEMU." >&2
      return 1;;
    1)
      return 0;;
    2|*)
      SBT_QEMU_VERSION=""
      if [ -n "$have" ]; then
        echo "FATAL: '$SBT_QEMU --version' reported invalid version '$have'" >&2
      else
        echo "FATAL: '$SBT_QEMU --version' failed or printed no complete version token" >&2
      fi
      return 1;;
  esac
}
# Enforced at SOURCE time. `exit`, not `return`: run/46 and run/47 do not set -e, so a returning
# failure would be ignored by exactly the scripts that look like they checked. The absent-QEMU case
# is deferred; every boot path calls sbt_require_qemu strictly.
if command -v "$SBT_QEMU" >/dev/null 2>&1; then
  sbt_require_qemu || exit 1
fi

# `-V` only proves the candidate starts; the caller still runs the signing discriminator.
# Precedence override/generated/PATH lets a non-Linux host select its own tools-only build.
sbt_resolve_mkimage(){
  local cand
  for cand in "${SBT_MKIMAGE:-}" "$SBT_IMAGES/mkimage" mkimage; do
    [ -n "$cand" ] || continue
    command -v "$cand" >/dev/null 2>&1 || [ -x "$cand" ] || continue
    "$cand" -V >/dev/null 2>&1 || continue
    printf '%s\n' "$cand"
    return 0
  done
  return 1
}

# Fail once, before scratch state exists, instead of raw "command not found" at depth.
sbt_require_host_tools(){
  local tool missing=0
  for tool in dd mformat mcopy mdel mkfifo od tr cut wc sha256sum awk sed grep cmp comm \
      find sort stat readlink timeout mktemp install cp mkdir rm touch; do
    if ! command -v "$tool" >/dev/null 2>&1; then
      echo "FATAL: required host tool '$tool' is missing. Install Bash, mtools and standard core tools, or use the Docker image." >&2
      missing=1
    fi
  done
  [ "$missing" -eq 0 ]
}

# With QEMU present this is a real run; reject an incomplete tool set up front.
if command -v "$SBT_QEMU" >/dev/null 2>&1; then
  sbt_require_host_tools || exit 1
fi

# FAT superfloppy boot disk holding <itb> as boot.itb (mformat -i whole-disk; U-Boot loads "0:1").
sbt_boot_disk(){  # $1=itb  $2=out.img
  sbt_require_host_tools || return 1
  # Callers may run this in if/|| context where errexit is off for the body, so each producer
  # carries its own failure edge - a failed format/copy must not boot yesterday's image.
  if ! dd if=/dev/zero of="$2" bs=1048576 count=64 status=none 2>/dev/null; then
    dd if=/dev/zero of="$2" bs=1m count=64 >/dev/null 2>&1 \
      || { echo "FATAL: cannot create boot disk: $2" >&2; return 1; }
  fi
  mformat -i "$2" -v BOOTDISK :: \
    || { echo "FATAL: cannot format boot disk: $2" >&2; return 1; }
  mcopy -i "$2" "$1" ::boot.itb \
    || { echo "FATAL: cannot copy FIT into boot disk: $1 -> $2" >&2; return 1; }
}

# Flow A boot: S-mode U-Boot in -kernel; OpenSBI in default -bios; key delivered via -dtb (Route A).
# control_dtb="-" omits -dtb (Part 1). Prints console; returns qemu rc.

# Integrity gate: generated runtime outputs must match SHA256SUMS before any boot; the mutable env
# store is unlisted and skipped. The memo is per-process and non-exported: a cache may remember this
# process's check, never an inherited answer.
_SBT_HASHES_VERIFIED=0
sbt_verify_hashes(){
  [ "$_SBT_HASHES_VERIFIED" = 1 ] && return 0
  "$SBT_ROOT/src/scripts/verify-hashes.sh" "$SBT_IMAGES" >/dev/null \
    || { echo 'FATAL: generated runtime outputs failed the SHA256SUMS integrity gate' >&2; return 1; }
  _SBT_HASHES_VERIFIED=1
}

sbt_boot_flowA(){  # $1=uboot  $2=control_dtb|-  $3=boot.img  [$4=env.img]
  sbt_require_qemu || return 1   # strict here: an absent qemu is refused
  sbt_verify_hashes || return 1
  local args=(-M virt -m "$SBT_MEM" -smp "$SBT_SMP" -nographic -kernel "$1")
  [ "$2" != "-" ] && args+=(-dtb "$2")
  args+=(-drive "if=virtio,format=raw,file=$3")
  [ $# -ge 4 ] && [ -n "$4" ] && args+=(-drive "if=virtio,format=raw,file=$4")
  _sbt_timeout "$SBT_TIMEOUT" "$SBT_QEMU" "${args[@]}" -no-reboot </dev/null 2>&1
}

# strip ANSI escapes + carriage returns from a console log (U-Boot emits both).
_sbt_clean(){ LC_ALL=C tr -d '\r' < "$1" | LC_ALL=C sed "s/$(printf '\033')\[[0-9;?]*[A-Za-z]//g"; }
# Both asserts REFUSE A VERDICT on absent input. The gate is `-n` on the CLEANED text, not `-r` on
# the file: an empty log is perfectly readable, and `-r` would let sbt_reject fail open.
#
# expected-output assert: every fragment must be present.
sbt_expect(){  # $1=logfile  $2..=fragments
  local log="$1"; shift; local clean ok=0 f
  # An empty fragment LIST or an empty fragment would match anything and score [OK] against a
  # console nobody read; both are refused.
  [ $# -ge 1 ] || { echo "  CANNOT ASSERT: sbt_expect was given no fragments to look for" >&2; return 1; }
  for f in "$@"; do
    [ -n "$f" ] || { echo "  CANNOT ASSERT: sbt_expect was given an empty fragment" >&2; return 1; }
  done
  clean="$(_sbt_clean "$log" 2>/dev/null)"
  [ -n "$clean" ] || { echo "  CANNOT ASSERT: log is missing or empty: $log" >&2; return 1; }
  # No pipe: grep -q exits at first match, printf takes SIGPIPE(141), pipefail promotes it.
  for f in "$@"; do [[ "$clean" == *"$f"* ]] || { echo "  MISSING expected fragment: $f"; ok=1; }; done
  return $ok
}
# negative assert: fragment must be ABSENT from a log that exists and has content. Over empty input
# `!= *x*` is trivially true, so a missing log would pass identically to a real one lacking the
# fragment - the two inputs it must tell apart.
sbt_reject(){  # $1=logfile  $2=fragment
  local c
  # An empty fragment returns 1 safely; this just names the reason.
  [ -n "${2-}" ] || { echo "  CANNOT REJECT: sbt_reject was given an empty fragment" >&2; return 1; }
  c="$(_sbt_clean "$1" 2>/dev/null)"
  [ -n "$c" ] || { echo "  CANNOT REJECT: log is missing or empty: $1" >&2; return 1; }
  [[ "$c" != *"$2"* ]]
}

# ----------------------------------------------------------------------- the REFUSAL assert
# A REFUSAL IS A DECISION, NOT A MESSAGE. Three facts, all evaluated, no short-circuit:
#   1. the demonstrated diagnostic(s) are PRESENT;
#   2. 'Starting kernel' is ABSENT - no control transfer (the discriminating fact);
#   3. 'resetting ...' is PRESENT - refusal-to-reset, not an interactive prompt. (The stub also
#      resets on success, so this alone is not a boot-vs-refuse discriminator.)
sbt_refuse(){  # $1=logfile  $2..=diagnostic fragments that must be PRESENT
  local log="$1"; shift; local ok=0
  [ $# -ge 1 ] || { echo "  CANNOT ASSERT: sbt_refuse was given no diagnostic to look for" >&2; return 1; }
  sbt_expect "$log" "$@" || ok=1
  sbt_reject "$log" 'Starting kernel' \
    || { echo "  REFUSAL NOT PROVED: the console reached 'Starting kernel' - control WAS transferred"; ok=1; }
  sbt_expect "$log" 'resetting ...' >/dev/null \
    || { echo "  REFUSAL NOT PROVED: no 'resetting ...' - the board did not reset (interactive prompt?)"; ok=1; }
  return $ok
}
