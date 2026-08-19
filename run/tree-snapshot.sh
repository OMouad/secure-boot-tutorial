#!/usr/bin/env bash
# Fail-closed snapshot primitive for Part 2's repository-write guard. Records EVERY entry under
# keys/src/images/run (path, type, mode, hash/target); untracked additions participate. Unsafe name
# bytes are rejected with a hex diagnostic rather than fed to a line-oriented format. run/02 sources
# this before probing candidate tools, so no candidate can replace the final-capture code.
# Validation only: never repairs or removes.
set -uo pipefail

SBT_TREE_RECORD_FLOOR=4
SBT_TREE_DIFF_MAX=24

sbt_tree_fail() { echo "TREE-SNAPSHOT: FAIL: $*" >&2; return 1; }

sbt_tree_hex_value() {
  LC_ALL=C printf '%s' "$1" | od -An -tx1 | tr -d ' \n'
}

sbt_tree_path_is_recordable() {
  case "$1" in
    *'|'*|*$'\n'*|*$'\r'*|*$'\t'*) return 1 ;;
  esac
  return 0
}

sbt_tree_portable_mode() {
  local value
  value=$(stat -c '%a' "$1" 2>/dev/null) || value=$(stat -f '%Lp' "$1" 2>/dev/null) || return 1
  case "$value" in ''|*[!0-7]*) return 1 ;; esac
  printf '%s' "$value"
}

sbt_tree_record_error() {
  # Created before enumeration; the parent also refuses an empty/short snapshot.
  printf '%s\n' "$2" >> "$1" 2>/dev/null || echo "TREE-SNAPSHOT: could not record an error" >&2
}

sbt_tree_record_entry() {
  local root=$1 out=$2 errors=$3 path=$4 rel mode kind detail hash captured raw target st
  case "$path" in
    "$root") rel=. ;;
    "$root"/*) rel=${path#"$root"/} ;;
    *) sbt_tree_record_error "$errors" "find returned an entry outside the snapshot root"; return ;;
  esac
  if ! sbt_tree_path_is_recordable "$rel"; then
    sbt_tree_record_error "$errors" "unsupported protected path bytes: $(sbt_tree_hex_value "$rel")"
    return
  fi
  mode=$(sbt_tree_portable_mode "$path") || {
    sbt_tree_record_error "$errors" "cannot read type/permission mode for path hex $(sbt_tree_hex_value "$rel")"
    return
  }
  if [ -L "$path" ]; then
    kind=symlink
    captured=$(readlink "$path" 2>/dev/null; st=$?; printf '__SBT_LINK_END__'; exit "$st") || {
      sbt_tree_record_error "$errors" "cannot read symlink target for path hex $(sbt_tree_hex_value "$rel")"
      return
    }
    raw=${captured%__SBT_LINK_END__}
    case "$raw" in *$'\n') target=${raw%$'\n'} ;; *)
      sbt_tree_record_error "$errors" "readlink produced no terminated target for path hex $(sbt_tree_hex_value "$rel")"
      return ;;
    esac
    if ! sbt_tree_path_is_recordable "$target"; then
      sbt_tree_record_error "$errors" "unsupported symlink target bytes at path hex $(sbt_tree_hex_value "$rel"): $(sbt_tree_hex_value "$target")"
      return
    fi
    detail=$target
  elif [ -f "$path" ]; then
    kind=file
    hash=$(sha256sum < "$path" 2>/dev/null) || {
      sbt_tree_record_error "$errors" "cannot hash regular file at path hex $(sbt_tree_hex_value "$rel")"
      return
    }
    detail=${hash%% *}
    case "$detail" in ''|*[!0-9a-fA-F]*)
      sbt_tree_record_error "$errors" "invalid SHA-256 output at path hex $(sbt_tree_hex_value "$rel")"
      return ;;
    esac
  elif [ -d "$path" ]; then
    kind=directory
    detail=-
  else
    sbt_tree_record_error "$errors" "unsupported protected entry type at path hex $(sbt_tree_hex_value "$rel")"
    return
  fi
  printf '%s|%s|%s|%s\n' "$rel" "$kind" "$mode" "$detail" >> "$out" 2>/dev/null ||
    sbt_tree_record_error "$errors" "cannot append snapshot record for path hex $(sbt_tree_hex_value "$rel")"
}

sbt_tree_capture() {
  local requested_root=$1 out=$2 root unsorted errors paths records d path find_rc=0 seen=0
  root=$(cd "$requested_root" 2>/dev/null && pwd -P) || {
    sbt_tree_fail "cannot resolve snapshot root: $requested_root"; return 1;
  }
  unsorted="${out}.unsorted.$$"
  errors="${out}.errors.$$"
  paths="${out}.paths.$$"
  : > "$unsorted" 2>/dev/null || { sbt_tree_fail "cannot create temporary record file"; return 1; }
  : > "$errors" 2>/dev/null || { rm -f "$unsorted"; sbt_tree_fail "cannot create temporary error file"; return 1; }
  : > "$paths" 2>/dev/null || {
    rm -f "$unsorted" "$errors"; sbt_tree_fail "cannot create temporary path file"; return 1;
  }

  for d in keys src images run; do
    if [ ! -d "$root/$d" ] || [ -L "$root/$d" ]; then
      sbt_tree_record_error "$errors" "required protected directory is absent or not a directory: $d"
    fi
  done

  if [ ! -s "$errors" ]; then
    # No mapfile on Bash 3.2: NUL-delimited find output goes through a checked temp file and is
    # consumed in this parent - no /tmp callback for a candidate tool to replace.
    find "$root/keys" "$root/src" "$root/images" "$root/run" -print0 > "$paths" || find_rc=$?
    [ "$find_rc" -eq 0 ] || sbt_tree_record_error "$errors" "find failed with rc=$find_rc"
    [ -s "$paths" ] || sbt_tree_record_error "$errors" "find returned an empty path stream"
    if [ ! -s "$errors" ]; then
      while IFS= read -r -d '' path; do
        seen=$((seen + 1))
        sbt_tree_record_entry "$root" "$unsorted" "$errors" "$path"
      done < "$paths"
      [ "$seen" -ge "$SBT_TREE_RECORD_FLOOR" ] ||
        sbt_tree_record_error "$errors" "only $seen NUL-delimited paths enumerated"
    fi
  fi

  if [ -s "$errors" ]; then
    echo "TREE-SNAPSHOT: capture refused:" >&2
    sed -n '1,12p' "$errors" | sed 's/^/  /' >&2
    rm -f "$unsorted" "$errors" "$paths"
    return 1
  fi
  LC_ALL=C sort "$unsorted" > "$out" 2>/dev/null || {
    rm -f "$unsorted" "$errors" "$paths" "$out"
    sbt_tree_fail "cannot sort/write snapshot"; return 1;
  }
  rm -f "$unsorted" "$errors" "$paths"
  records=$(wc -l < "$out" 2>/dev/null | tr -d ' ') || records=0
  case "$records" in ''|*[!0-9]*) records=0 ;; esac
  if [ "$records" -lt "$SBT_TREE_RECORD_FLOOR" ]; then
    rm -f "$out"
    sbt_tree_fail "only $records records captured, under floor $SBT_TREE_RECORD_FLOOR"
    return 1
  fi
  for d in keys src images run; do
    grep -q "^$d|directory|" "$out" 2>/dev/null || {
      rm -f "$out"
      sbt_tree_fail "snapshot omitted required directory record: $d"; return 1;
    }
  done
  echo "TREE-SNAPSHOT: captured $records entries from keys/src/images/run"
}

sbt_tree_compare() {
  local before=$1 after=$2 max=${3:-$SBT_TREE_DIFF_MAX} cmp_rc changed total
  for changed in "$before" "$after"; do
    [ -f "$changed" ] && [ -r "$changed" ] || {
      sbt_tree_fail "snapshot is absent or unreadable: $changed"; return 1;
    }
  done
  cmp -s "$before" "$after"; cmp_rc=$?
  [ "$cmp_rc" -eq 0 ] && { echo "TREE-SNAPSHOT: unchanged"; return 0; }
  [ "$cmp_rc" -eq 1 ] || { sbt_tree_fail "could not compare snapshots (cmp rc=$cmp_rc)"; return 1; }
  case "$max" in ''|*[!0-9]*|0) max=$SBT_TREE_DIFF_MAX ;; esac
  changed="${after}.changes.$$"
  LC_ALL=C comm -23 "$before" "$after" | sed 's/^/- /' > "$changed" || {
    rm -f "$changed"; sbt_tree_fail "could not derive removed/changed records"; return 1;
  }
  LC_ALL=C comm -13 "$before" "$after" | sed 's/^/+ /' >> "$changed" || {
    rm -f "$changed"; sbt_tree_fail "could not derive added/changed records"; return 1;
  }
  total=$(wc -l < "$changed" 2>/dev/null | tr -d ' ') || total=0
  echo "TREE-SNAPSHOT: CHANGED ($total record side(s)); first $max:" >&2
  sed -n "1,${max}p" "$changed" | sed 's/^/  /' >&2
  [ "$total" -le "$max" ] || echo "  [...] bounded at $max of $total record sides" >&2
  rm -f "$changed"
  return 1
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in
    --capture)
      [ "$#" -eq 3 ] || { echo "usage: run/tree-snapshot.sh --capture ROOT OUT" >&2; exit 2; }
      sbt_tree_capture "$2" "$3"
      ;;
    --compare)
      [ "$#" -ge 3 ] && [ "$#" -le 4 ] || {
        echo "usage: run/tree-snapshot.sh --compare BEFORE AFTER [MAX]" >&2; exit 2;
      }
      sbt_tree_compare "$2" "$3" "${4:-$SBT_TREE_DIFF_MAX}"
      ;;
    *)
      echo "usage: run/tree-snapshot.sh --capture ROOT OUT | --compare BEFORE AFTER [MAX]" >&2
      exit 2
      ;;
  esac
fi
