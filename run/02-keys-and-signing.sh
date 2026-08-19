#!/usr/bin/env bash
# Part 2 - Keys and signing. Generate a fresh key, sign a FIT, deliver its public half to U-Boot,
# and observe matching acceptance and comparison refusal.
#
# WHAT IT SHOWS. Each arm changes one meaningful input so the console evidence has a clear cause.
#
#   A1  the public key reached the control FDT: `key-dev` is absent from QEMU's dumped DTB and
#       present after `mkimage -K` writes the generated copy.
#   A2  the FIT carries a configuration signature: the signed FIT lists
#       `Sign algo: sha256,rsa2048:dev`, while an unsigned twin built from the same inputs does not.
#   A3  the FIT verifies against the fresh key in U-Boot and control reaches the payload: `dev+ OK`,
#       `Starting kernel`, and the payload TVAL marker all appear.
#   A4  the same FIT meets a comparison control FDT with a different key of the same name and shows
#       `dev-  error!`, `Failed to verify required signature 'key-dev'`, and no `Starting kernel`.
#   A5  the final snapshot confirms the protected source/runtime trees retain their entries, modes,
#       content, links, and required directories.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SBT_ROOT="$(cd "$HERE/.." && pwd)"
SBT_IMAGES="$SBT_ROOT/images"
TREE_GUARD_SOURCE="$SBT_ROOT/run/tree-snapshot.sh"
[ -f "$TREE_GUARD_SOURCE" ] && [ -r "$TREE_GUARD_SOURCE" ] || {
  echo "!! FATAL: $TREE_GUARD_SOURCE is absent or unreadable; the repository-write guard cannot run" >&2
  exit 1
}
# Load into this shell before any candidate tool is probed: the EXIT trap calls these in-memory
# functions, so a later edit of the source file cannot change the final capture.
. "$TREE_GUARD_SOURCE"
W="$(mktemp -d)" || { echo "!! FATAL: cannot create scratch workspace" >&2; exit 1; }
TREE_BEFORE="$W/repository.before"
TREE_AFTER="$W/repository.after"
TREE_GUARD_ARMED=0
die(){ echo "!! FATAL: $*" >&2; exit 1; }
ok(){  echo "  [OK]   $*"; }
no(){  echo "  [FAIL] $*"; rc=1; }

# Content-only second witness beside the all-entry snapshot; a failed `find` cannot become evidence.
tracked_digest(){
  (
    cd "$SBT_ROOT" || exit 1
    local root
    for root in keys src images run; do
      [ -d "$root" ] && [ -r "$root" ] && [ -x "$root" ] || {
        echo "tracked digest root is absent or unreadable: $root" >&2
        exit 1
      }
    done
    find keys src images run -type f -exec sha256sum {} + \
      | LC_ALL=C sort \
      | sha256sum \
      | awk '{print $1}'
  )
}

tree_guard_exit() {
  local status=$? guard_failed=0
  trap - EXIT
  if [ "$TREE_GUARD_ARMED" = 1 ]; then
    echo "-- A5. compare the final state of all protected source/runtime entries"
    if ! sbt_tree_capture "$SBT_ROOT" "$TREE_AFTER"; then
      echo "  [FAIL] the after-snapshot could not be captured; the tree comparison is incomplete"
      guard_failed=1
    elif ! sbt_tree_compare "$TREE_BEFORE" "$TREE_AFTER" 24; then
      echo "  [FAIL] keys/src/images/run differ at the final capture"
      guard_failed=1
    else
      ok "protected source/runtime entries retain their paths, modes, hashes, links, and roots"
    fi
  fi
  rm -rf "$W"
  [ "$guard_failed" -eq 0 ] || status=1
  exit "$status"
}
trap tree_guard_exit EXIT

BEFORE="$(tracked_digest)" \
  || die "could not digest every protected root before any candidate tool invocation"
[ -n "$BEFORE" ] || die "the protected-root digest was empty; refusing to treat no input as evidence"

sbt_tree_capture "$SBT_ROOT" "$TREE_BEFORE" \
  || die "could not capture keys/src/images/run before any candidate tool invocation"
TREE_GUARD_ARMED=1

# Source the boot library after A5 is armed so all candidate-tool work is covered by the snapshot.
. "$HERE/lib.sh"
rc=0

# --- 0. discover and report the tools ------------------------------------------------------------
# Print the selected tool so the evidence stays tied to the executable that produced the FIT.
MK="$(sbt_resolve_mkimage 2>/dev/null || true)"
if [ -z "$MK" ] || ! command -v openssl >/dev/null 2>&1; then
  # SBT_NO_SKIP=1 makes a missing tool an explicit run result; the tutorial image supplies both.
  if [ "${SBT_NO_SKIP:-0}" = 1 ]; then
    echo "!! FATAL: SBT_NO_SKIP=1 and this host has no runnable mkimage and/or no openssl."
    echo "!!        Skipping Part 2 is not permitted on this run. Unverified without them: A1 the"
    echo "!!        pubkey reaches the control FDT, A2 the FIT carries a configuration signature,"
    echo "!!        A3 the reader's FIT verifies and boots, A4 it is refused under the comparison FDT."
    exit 1
  fi
  echo ">> SKIP: Part 2 needs a runnable mkimage and openssl; this host has"
  echo ">>       mkimage='${MK:-none found}'  openssl='$(command -v openssl 2>/dev/null || echo none)'."
  echo ">>       images/mkimage is Linux x86-64; on another architecture build one with"
  echo ">>       'NO_PYTHON=1 make tools-only_defconfig' then 'NO_PYTHON=1 make tools-only'"
  echo ">>       in the pinned U-Boot tree"
  echo ">>       (Part 2 lists the host prerequisites), or set SBT_MKIMAGE."
  # These records let the harness distinguish an unrun arm from a complete pass.
  echo "SBT-SKIP: no runnable mkimage and/or no openssl on this host"
  echo "SBT-UNVERIFIED: A1 pubkey reaches the control FDT; A2 the FIT carries a configuration"
  echo "SBT-UNVERIFIED:    signature; A3 the reader's own FIT verifies and boots ('dev+ OK',"
  echo "SBT-UNVERIFIED:    'Starting kernel', TVAL marker); A4 it is refused under the comparison FDT"
  exit 77
fi

# lib.sh defers the absent-QEMU case; this script launches QEMU directly, so check here.
sbt_require_qemu || exit 1

echo "== Part 2: your OWN key, your OWN FIT - signed, delivered, verified, and refused =="
echo "   workspace: $W"
echo "   mkimage:   $MK  ($("$MK" -V 2>&1 | head -1))"

mkdir -p "$W/keys" "$W/build" "$W/out" || die "cannot create the scratch tree under $W"

# --- 2. a fresh demo key in scratch storage ------------------------------------------------------
echo "-- 2. generate a fresh RSA-2048 demo key"
openssl genpkey -algorithm RSA -out "$W/keys/dev.key" \
  -pkeyopt rsa_keygen_bits:2048 -pkeyopt rsa_keygen_pubexp:65537 2>/dev/null \
  || die "openssl genpkey failed (rc=$?)"
openssl req -batch -new -x509 -days 3650 -key "$W/keys/dev.key" -out "$W/keys/dev.crt" \
  -subj "/CN=sbt-reader-dev-key" 2>/dev/null || die "openssl req failed"
[ -s "$W/keys/dev.key" ] && [ -s "$W/keys/dev.crt" ] || die "the key pair was not written"
ok "keys/dev.key + keys/dev.crt created under the scratch tree"

# --- 3. stage the /incbin/ inputs beside the .its ------------------------------------------------
# mkimage resolves /incbin/ against the current directory; stage inputs under the names kernel.its uses.
echo "-- 3. stage the /incbin/ inputs the .its names, under their .its names"
cp "$SBT_ROOT/src/payloads/kernel-v1.bin" "$W/build/kernel.bin" || die "cannot stage kernel.bin"
dtc -I dts -O dtb -o "$W/build/dummy.dtb" "$SBT_ROOT/src/payloads/dummy.dts" \
  || die "cannot compile dummy.dts"
# ${FWVER} is the signed script's authenticated version; single quotes defer expansion to sed.
sed 's/${FWVER}/1/' "$SBT_ROOT/src/scripts/antirollback.cmd" > "$W/build/antirollback-v1.txt" \
  || die "cannot render antirollback-v1.txt"
grep -q '^setenv fw_version 1$' "$W/build/antirollback-v1.txt" \
  || die "the \${FWVER} substitution did not take - the staged script would carry a literal placeholder"
cp "$SBT_ROOT/src/its/kernel.its" "$W/build/kernel.its" || die "cannot stage kernel.its"
ok "kernel.bin, dummy.dtb, antirollback-v1.txt and kernel.its staged in $W/build"

# --- 4. the control FDT QEMU hands over -----------------------------------------------------------
# OF_BOARD: QEMU generates the control FDT at run time; dump and patch that machine-shaped copy.
echo "-- 4. dump the control FDT for this machine shape (-machine dumpdtb=...)"
"$SBT_QEMU" -M virt -m "$SBT_MEM" -smp "$SBT_SMP" -machine "dumpdtb=$W/out/control.dtb" -nographic \
  >/dev/null 2>&1 || true
[ -s "$W/out/control.dtb" ] \
  || die "$SBT_QEMU produced no control.dtb from -machine dumpdtb=. Nothing below can be measured."
cp "$W/out/control.dtb" "$W/out/control-before.dtb" || die "cannot snapshot the pre-patch DTB"
ok "control FDT dumped ($(wc -c < "$W/out/control.dtb" | tr -d ' ') bytes)"

# --- 5. sign the CONFIGURATION and inject the public key into that DTB ---------------------------
# -k reads the pair by key-name-hint; -K writes the public key into the DTB; -r marks it required.
echo "-- 5. sign the configuration and write the public key into the dumped DTB"
( cd "$W/build" && "$MK" -f kernel.its -k "$W/keys" -K "$W/out/control.dtb" -r "$W/out/kernel-reader.itb" ) \
  >"$W/mkimage.log" 2>&1 || { sed 's/^/     /' "$W/mkimage.log"; die "mkimage failed to sign"; }
[ -s "$W/out/kernel-reader.itb" ] || die "mkimage wrote no FIT"
ok "signed FIT written: $W/out/kernel-reader.itb"

# The A2 twin: same inputs and tool, signature node removed.
sed 's|signature { algo="sha256,rsa2048"; key-name-hint="dev"; sign-images="kernel","fdt","bootscript"; };||' \
  "$W/build/kernel.its" > "$W/build/unsigned.its" || die "cannot render unsigned.its"
cmp -s "$W/build/kernel.its" "$W/build/unsigned.its" \
  && die "the signature node was not removed from unsigned.its - A2's known-bad arm would be a second copy of its known-good arm, which is not a check"
( cd "$W/build" && "$MK" -f unsigned.its "$W/out/kernel-unsigned.itb" ) >/dev/null 2>&1 \
  || die "mkimage could not build the unsigned control FIT"

# --- A1. did the key reach the DTB? ---------------------------------------------------------------
# Same file before and after -K; the node name is ASCII in the FDT structure block.
echo "-- A1. the public key reached the control FDT"
b1=$(grep -c -a 'key-dev' "$W/out/control-before.dtb" 2>/dev/null || true); b1=${b1:-0}
a1=$(grep -c -a 'key-dev' "$W/out/control.dtb"        2>/dev/null || true); a1=${a1:-0}
if [ "$b1" -eq 0 ] && [ "$a1" -ge 1 ]; then
  ok "key-dev: absent from the DTB QEMU dumped, present after mkimage -K (before=$b1 after=$a1)"
else
  no "key-dev before=$b1 after=$a1 - wanted 0 then >=1. Equal counts mean -K wrote nothing, or the"
  echo "         dumped DTB already carried a key, and either way this arm is not measuring -K."
fi

# --- A2. does the FIT carry a configuration signature? -------------------------------------------
# The signed/unsigned twins prove the listing predicate discriminates this run's outputs.
echo "-- A2. the signed FIT lists a configuration signature; an unsigned one built the same way does not"
if ! "$MK" -l "$W/out/kernel-reader.itb" >"$W/signed.list" 2>&1; then
  no "mkimage could not list the signed FIT; A2 refuses to interpret tool-error output as evidence"
  sed 's/^/         /' "$W/signed.list" | head -5
elif ! "$MK" -l "$W/out/kernel-unsigned.itb" >"$W/unsigned.list" 2>&1; then
  no "mkimage could not list the unsigned control FIT; A2 refuses to interpret tool-error output as evidence"
  sed 's/^/         /' "$W/unsigned.list" | head -5
elif sbt_expect "$W/signed.list" 'Sign algo:    sha256,rsa2048:dev' >/dev/null 2>&1; then
  if sbt_reject "$W/unsigned.list" 'Sign algo:'; then
    ok "'Sign algo:    sha256,rsa2048:dev' listed for your FIT, and no 'Sign algo:' for the unsigned twin"
  else
    no "the UNSIGNED twin also lists a configuration signature - the predicate does not discriminate"
  fi
else
  no "your FIT lists no 'Sign algo:    sha256,rsa2048:dev'. $MK built a FIT that carries no"
  echo "         signature: it was built without signature support. That is the failure Part 2 warns"
  echo "         about, and it is silent - the FIT exists, it just is not signed."
  sed 's/^/         /' "$W/signed.list" | head -5
fi

# --- A3/A4. two boots differing in one meaningful input ------------------------------------------
# Both use the signed firmware and fresh counter stores; only the control FDT's key differs.
cp "$SBT_IMAGES/env.img" "$W/env-good.img" || die "cannot copy the counter store"
cp "$SBT_IMAGES/env.img" "$W/env-bad.img"  || die "cannot copy the counter store"
cp "$SBT_IMAGES/control.dtb" "$W/out/control-comparison.dtb" || die "cannot copy the generated comparison control FDT"
sbt_boot_disk "$W/out/kernel-reader.itb" "$W/boot.img" || die "cannot build the FAT boot disk"

echo "-- A3. boot YOUR FIT with YOUR control FDT"
sbt_boot_flowA "$SBT_IMAGES/u-boot-signed" "$W/out/control.dtb" "$W/boot.img" "$W/env-good.img" \
  > "$W/good.log" 2>&1 || true
grep -aE 'dev\+ OK|dev-|Anti-rollback OK|Starting kernel|TVAL' "$W/good.log" | sed 's/^/     /' || true
# TVAL 0x5f544253 = "SBT_": verification paired with control observably reaching the checked payload.
if sbt_expect "$W/good.log" 'sha256,rsa2048:dev+ OK' 'Loading Kernel Image' 'Starting kernel' 'TVAL: 000000005f544253'; then
  ok "your key verified your FIT ('dev+ OK') and the payload actually ran (TVAL 0x5f544253)"
else
  no "the good arm did not verify-and-execute"
fi

echo "-- A4. boot the SAME FIT with the generated comparison control FDT (a different key, same name)"
sbt_boot_flowA "$SBT_IMAGES/u-boot-signed" "$W/out/control-comparison.dtb" "$W/boot.img" "$W/env-bad.img" \
  > "$W/bad.log" 2>&1 || true
grep -aE 'dev\+ OK|dev-|Failed to verify|Starting kernel' "$W/bad.log" | sed 's/^/     /' || true
if sbt_refuse "$W/bad.log" 'sha256,rsa2048:dev-' "Failed to verify required signature 'key-dev'"; then
  ok "comparison key produced 'dev-  error!', required-signature refusal, reset, and no control transfer"
else
  no "the comparison arm did not show the required signature refusal"
  echo "         A3 and A4 must differ through the control-DTB key evidence."
fi

if ! AFTER="$(tracked_digest)"; then
  no "could not digest every protected root after Part 2; the content comparison is incomplete"
elif [ "$BEFORE" = "$AFTER" ]; then
  ok "the protected-root content digest is unchanged (keys/src/images/run)"
else
  no "the protected-root content digest changed (keys/src/images/run)"
fi

echo
if [ "$rc" -eq 0 ]; then
  echo ">> You generated a key, signed a configuration, delivered its public half, and watched"
  echo ">> the FIT verify under your key and refuse under the comparison key. A5 now completes"
  echo ">> from the EXIT trap; Part 3 applies the same evidence to generated runtime outputs."
else
  echo ">> Part 2 did NOT complete. See the [FAIL] lines above."
fi
exit "$rc"
