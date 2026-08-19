#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
fail(){ echo "verify-hashes: FAIL: $*" >&2; exit 1; }
[ "$#" -eq 1 ] || fail "usage: $0 IMAGES"
IMAGES=$1
[ -d "$IMAGES" ] && [ ! -L "$IMAGES" ] || fail "images is not a directory"
MANIFEST=$IMAGES/SHA256SUMS
[ -f "$MANIFEST" ] && [ ! -L "$MANIFEST" ] || fail "SHA256SUMS missing"
[ "0$(stat -c %a "$MANIFEST")" = 0644 ] || fail "SHA256SUMS mode drift"
CONTRACT=$(cd "$IMAGES/.." && pwd -P)/src/configs/build-contract.tsv
[ -f "$CONTRACT" ] && [ ! -L "$CONTRACT" ] || fail "build contract missing or symlinked"
[ "0$(stat -c %a "$CONTRACT")" = 0644 ] || fail "build contract mode drift"
[ "$(head -n1 "$CONTRACT")" = $'kind\tlane\tname\tvalue' ] || fail "build contract header drift"

declare -A expected=()
declare -A contract_rows=()
previous=""
contract_count=0
while IFS= read -r line || [ -n "$line" ]; do
 [ -n "$line" ] || fail "blank build contract row"
 [ "$line" = $'kind\tlane\tname\tvalue' ] && continue
 [ -z "$previous" ] || [[ "$previous" < "$line" ]] || fail "build contract is not C-sorted"
 previous=$line
 IFS=$'\t' read -r kind lane name mode extra <<< "$line"
 [ -z "${extra:-}" ] || fail "malformed build contract row"
 case "$kind:$lane" in output:all|symbol:nosign|symbol:signed|symbol:pflash) ;; *) fail "unknown build contract row";; esac
 [ -n "$name" ] && [ -n "$mode" ] || fail "malformed build contract row"
 if [ "$kind" = output ]; then
   case "$name" in ''|*[!A-Za-z0-9._-]*) fail "unsafe output name: $name";; esac
 else
   case "$name" in ''|*[!A-Za-z0-9._-]*) fail "unsafe symbol name: $name";; esac
 fi
 [ -z "${contract_rows[$kind:$lane:$name]+x}" ] || fail "duplicate build contract row: $kind/$lane/$name"
 contract_rows[$kind:$lane:$name]=$mode
 if [ "$kind" = output ]; then
   case "$mode" in 0644|0755) ;; *) fail "invalid output mode: $name";; esac
   [ -z "${expected[$name]+x}" ] || fail "duplicate output contract row: $name"
   expected[$name]=$mode
 else
   [ -n "$mode" ] || fail "empty symbol contract value"
 fi
 contract_count=$((contract_count + 1))
done < "$CONTRACT"
[ "$contract_count" -eq 56 ] || fail "build contract row count drift"
[ "${#expected[@]}" -eq 13 ] || fail "contract does not declare 13 outputs"

declare -A seen=()
previous=""
rows=0
while IFS= read -r line || [ -n "$line" ]; do
 [ -n "$line" ] || fail "blank manifest row"
 hash=${line%%  *}
 [ "$hash" != "$line" ] || fail "manifest row lacks two-space separator"
 name=${line#*  }
 [[ "$hash" =~ ^[0-9a-f]{64}$ ]] || fail "manifest hash must be lowercase SHA-256"
 case "$name" in ''|*[!A-Za-z0-9._-]*) fail "manifest name is unsafe: $name";; esac
 [ -z "$previous" ] || [[ "$previous" < "$name" ]] || fail "manifest names are not strict C-sorted"
 previous=$name
 [ -z "${seen[$name]+x}" ] || fail "manifest duplicate: $name"
 seen[$name]=$hash
 rows=$((rows+1))
 [ -f "$IMAGES/$name" ] && [ ! -L "$IMAGES/$name" ] || fail "manifest entry missing or symlink: $name"
 [ "0$(stat -c %a "$IMAGES/$name")" = "${expected[$name]-}" ] || fail "mode drift: $name"
 actual=$(sha256sum "$IMAGES/$name" | cut -d' ' -f1)
 [ "$actual" = "$hash" ] || fail "digest mismatch: $name"
done < "$MANIFEST"
[ "$rows" -eq 13 ] || fail "manifest must contain exactly 13 rows"
for name in "${!expected[@]}"; do [ -n "${seen[$name]+x}" ] || fail "contract output absent from manifest: $name"; done
[ "$(find "$IMAGES" -mindepth 1 -maxdepth 1 | wc -l)" -eq 14 ] || fail "extra image output or missing manifest"
echo "verify-hashes: OK (13 outputs, strict contract and lowercase SHA-256 manifest)"
