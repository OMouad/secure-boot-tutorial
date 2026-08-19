#!/usr/bin/env bash
set -euo pipefail
umask 022
export LC_ALL=C
die(){ echo "build-uboot: FAIL: $*" >&2; exit 1; }
reject_path_tricks(){
  case "$1" in *"/../"*|*"/./"*|*/..|*/.) die "path contains dot components: $1";; esac
}
reject_symlink_ancestors(){
  local path=$1 part cur=/
  [ "${path#/}" != "$path" ] || die "path must be absolute: $path"
  IFS=/ read -r -a parts <<< "${path#/}"
  for part in "${parts[@]}"; do
    [ -n "$part" ] || continue
    cur=$cur/$part
    [ ! -L "$cur" ] || die "path component is a symlink: $cur"
  done
}
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd -P)
ROOT=$(cd "$SCRIPT_DIR/.." && pwd -P)
ENV_FILE=$ROOT/upstream/u-boot.env
CONTRACT=$ROOT/configs/build-contract.tsv
PATCH=$ROOT/patches/0001-qemu-riscv-env-flags.patch
SRC=
OUT=
CROSS=${CROSS_COMPILE:-riscv64-linux-gnu-}
JOBS=${UBOOT_JOBS:-2}
while [ "$#" -gt 0 ]; do
 case "$1" in
  --source) [ "$#" -ge 2 ] || die usage; SRC=$2; shift 2;;
  --output) [ "$#" -ge 2 ] || die usage; OUT=$2; shift 2;;
  --cross) [ "$#" -ge 2 ] || die usage; CROSS=$2; shift 2;;
  --jobs) [ "$#" -ge 2 ] || die usage; JOBS=$2; shift 2;;
  *) die usage;;
 esac
done
case "$SRC:$OUT" in /*:/*) ;; *) die "absolute source/output required";; esac
reject_path_tricks "$SRC"
reject_path_tricks "$OUT"
[ -d "$SRC" ] && [ -f "$SRC/Makefile" ] || die "invalid source"
reject_symlink_ancestors "$SRC"
reject_symlink_ancestors "$OUT"
SRC=$(cd -P "$SRC" && pwd)
OUT_PARENT=$(dirname "$OUT")
[ -d "$OUT_PARENT" ] || die "output parent must already exist"
OUT_PARENT=$(cd -P "$OUT_PARENT" && pwd)
OUT_BASE=$(basename "$OUT")
[ -n "$OUT_BASE" ] && [ "$OUT_BASE" != . ] && [ "$OUT_BASE" != .. ] || die "invalid output name"
TARGET_OUT=$OUT_PARENT/$OUT_BASE
[ ! -e "$TARGET_OUT" ] && [ ! -L "$TARGET_OUT" ] || die "output target already exists"
case "$TARGET_OUT/" in "$SRC/"*) die "output is inside source tree";; esac
[ -r "$ENV_FILE" ] && [ -r "$CONTRACT" ] && [ -r "$PATCH" ] || die "missing authority input"
case "$JOBS" in ''|*[!0-9]*) die "invalid jobs";; esac
[ "$JOBS" -gt 0 ] || die "invalid jobs"
declare -A U=()
n=0
while IFS= read -r line || [ -n "$line" ]; do
 case "$line" in
  UBOOT_VERSION=*|UBOOT_TAG=*|UBOOT_TAG_OBJECT=*|UBOOT_COMMIT=*|UBOOT_URL=*|UBOOT_SHA256=*|UBOOT_ARCHIVE_ROOT=*) ;;
  *) die "bad upstream line";;
 esac
 k=${line%%=*}; v=${line#*=}
 case "$v" in ''|*[[:space:]]*) die "bad upstream value";; esac
 [ -z "${U[$k]+x}" ] || die "duplicate upstream key"
 U[$k]=$v; n=$((n+1))
done < "$ENV_FILE"
[ "$n" -eq 7 ] || die "upstream key count"
[ "${U[UBOOT_VERSION]}" = 2026.04 ] || die "upstream version"
[ "${U[UBOOT_TAG]}" = v2026.04 ] || die "upstream tag"
[ "${U[UBOOT_TAG_OBJECT]}" = 32750a1d473aa4932de6303e62afc5306aee2b1f ] || die "upstream tag object"
[ "${U[UBOOT_COMMIT]}" = 88dc2788777babfd6322fa655df549a019aa1e69 ] || die "upstream commit"
[ "${U[UBOOT_URL]}" = https://ftp.denx.de/pub/u-boot/u-boot-2026.04.tar.bz2 ] || die "upstream url"
[ "${U[UBOOT_SHA256]}" = ac7c04b8b7004923b00a4e5d6699c5df4d21233bac9fda690d8cfbc209fff2fd ] || die "upstream sha"
[ "${U[UBOOT_ARCHIVE_ROOT]}" = u-boot-2026.04 ] || die "upstream root"
[ "$(basename "$SRC")" = "${U[UBOOT_ARCHIVE_ROOT]}" ] || die "source root mismatch"
[ "$(head -n1 "$CONTRACT")" = $'kind\tlane\tname\tvalue' ] || die "bad contract header"
declare -A contract_rows=()
prev=; rows=0; outputs=0
while IFS= read -r line || [ -n "$line" ]; do
 [ "$line" = "kind"$'\t'"lane"$'\t'"name"$'\t'"value" ] && continue
 [ -n "$line" ] || die "blank contract line"
 [ -z "$prev" ] || [[ "$prev" < "$line" ]] || die "contract not C-sorted"
 prev=$line
 IFS=$'\t' read -r kind lane name value extra <<< "$line"
 [ -z "${extra:-}" ] || die "contract fields"
 [ -z "${contract_rows[$kind:$lane:$name]+x}" ] || die "duplicate contract row: $kind/$lane/$name"
 contract_rows[$kind:$lane:$name]=$value
 case "$kind:$lane" in output:all) outputs=$((outputs+1));; symbol:nosign|symbol:signed|symbol:pflash) ;; *) die "contract row";; esac
 case "$name" in ''|*[!A-Za-z0-9._-]*) die "unsafe contract name";; esac
 [ -n "$value" ] || die "empty contract value"
 rows=$((rows+1))
done < "$CONTRACT"
[ "$rows" -eq 56 ] && [ "$outputs" -eq 13 ] || die "contract row/output count"
has(){ awk -F '\t' -v w="$1" 'NR>1 && $0==w{ok=1} END{exit !ok}' "$CONTRACT"; }
for x in \
 $'output\tall\tcontrol-nokey.dtb\t0644' $'output\tall\tcontrol.dtb\t0644' $'output\tall\tenv.img\t0644' \
 $'output\tall\tkernel-legacy.uImage\t0644' $'output\tall\tkernel-unsigned.itb\t0644' $'output\tall\tkernel-v1-forgedver.itb\t0644' \
 $'output\tall\tkernel-v1.itb\t0644' $'output\tall\tkernel-v2.itb\t0644' $'output\tall\tkernel-wrongkey.itb\t0644' \
 $'output\tall\tmkimage\t0755' $'output\tall\tu-boot-nosign\t0755' $'output\tall\tu-boot-pflash.bin\t0644' $'output\tall\tu-boot-signed\t0755'; do
 has "$x" || die "required output row missing"
done
for x in \
 $'symbol\tnosign\tCONFIG_BOOTCOMMAND\tsetenv fitaddr 0x84000000 && load virtio 0:1 ${fitaddr} boot.itb && bootm ${fitaddr}#conf-1; reset' \
 $'symbol\tnosign\tCONFIG_BOOTDELAY\t0' $'symbol\tnosign\tCONFIG_DISTRO_DEFAULTS\ty' \
 $'symbol\tnosign\tCONFIG_EFI_LOADER\tn' $'symbol\tnosign\tCONFIG_FIT\ty' \
 $'symbol\tnosign\tCONFIG_FIT_SIGNATURE\tn' $'symbol\tnosign\tCONFIG_LEGACY_IMAGE_FORMAT\ty' \
 $'symbol\tnosign\tCONFIG_TOOLS_MKEFICAPSULE\tn' $'symbol\tnosign\tCONFIG_USE_BOOTCOMMAND\ty' \
 $'symbol\tpflash\tCONFIG_AVAILABLE_HARTS\tunset' $'symbol\tpflash\tCONFIG_EFI_LOADER\tn' \
 $'symbol\tpflash\tCONFIG_SYS_MONITOR_BASE\t0x80200000' $'symbol\tpflash\tCONFIG_TEXT_BASE\t0x20000000' \
 $'symbol\tpflash\tCONFIG_TOOLS_MKEFICAPSULE\tn' $'symbol\tpflash\tCONFIG_XIP\ty' \
 $'symbol\tsigned\tCONFIG_AUTO_COMPLETE\ty' \
 $'symbol\tsigned\tCONFIG_BOOTCOMMAND\tvirtio scan; fatload virtio 1:1 0x83000000 uboot.env && env import -c 0x83000000 0x20000; setenv fitaddr 0x84000000 && load virtio 0:1 ${fitaddr} boot.itb && bootm start ${fitaddr}#conf-1 && source ${fitaddr}:antirollback-1 ; reset' \
 $'symbol\tsigned\tCONFIG_BOOTDELAY\t0' $'symbol\tsigned\tCONFIG_CMDLINE\ty' \
 $'symbol\tsigned\tCONFIG_CMDLINE_EDITING\ty' $'symbol\tsigned\tCONFIG_CMD_BOOTM\ty' \
 $'symbol\tsigned\tCONFIG_CMD_FAT\ty' $'symbol\tsigned\tCONFIG_CMD_FDT\ty' \
 $'symbol\tsigned\tCONFIG_CMD_FS_GENERIC\ty' $'symbol\tsigned\tCONFIG_CMD_SAVEENV\ty' \
 $'symbol\tsigned\tCONFIG_CMD_SOURCE\ty' $'symbol\tsigned\tCONFIG_DISTRO_DEFAULTS\tn' \
 $'symbol\tsigned\tCONFIG_EFI_LOADER\tn' $'symbol\tsigned\tCONFIG_ENV_FAT_DEVICE_AND_PART\t1:1' \
 $'symbol\tsigned\tCONFIG_ENV_FAT_FILE\tuboot.env' $'symbol\tsigned\tCONFIG_ENV_FAT_INTERFACE\tvirtio' \
 $'symbol\tsigned\tCONFIG_ENV_IS_IN_FAT\ty' $'symbol\tsigned\tCONFIG_ENV_WRITEABLE_LIST\ty' \
 $'symbol\tsigned\tCONFIG_FAT_WRITE\ty' $'symbol\tsigned\tCONFIG_FIT\ty' \
 $'symbol\tsigned\tCONFIG_FIT_FULL_CHECK\ty' $'symbol\tsigned\tCONFIG_FIT_SIGNATURE\ty' \
 $'symbol\tsigned\tCONFIG_HUSH_PARSER\ty' $'symbol\tsigned\tCONFIG_LEGACY_IMAGE_FORMAT\tn' \
 $'symbol\tsigned\tCONFIG_RSA\ty' $'symbol\tsigned\tCONFIG_SYS_LONGHELP\ty' \
 $'symbol\tsigned\tCONFIG_TOOLS_MKEFICAPSULE\tn' $'symbol\tsigned\tCONFIG_USE_BOOTCOMMAND\ty'; do
 has "$x" || die "required symbol row missing"
done
expect_cfg(){
 lane=$1; cfg=$2
 while IFS=$'\t' read -r kind rl name value; do
  [ "$kind" = symbol ] && [ "$rl" = "$lane" ] || continue
  case "$value" in
   unset) ! grep -qE "^$name=" "$cfg" || die "$lane symbol unexpectedly set";;
   n) grep -qxF "# $name is not set" "$cfg" || die "$lane symbol mismatch";;
   y) grep -qxF "$name=y" "$cfg" || die "$lane symbol mismatch";;
   *) grep -qxF "$name=\"${value}\"" "$cfg" || grep -qxF "$name=$value" "$cfg" || die "$lane value mismatch";;
  esac
 done < "$CONTRACT"
}
LANES=$(mktemp -d "$OUT_PARENT/.sbt-lanes.XXXXXX") || die "cannot create lane staging"
OUT=$LANES/output
mkdir "$OUT"
# Kbuild would retain the random staging path in __FILE__/debug/macro metadata. APPEND the map
# flags: assigning aggregate KBUILD_* variables on the command line would replace toolchain defaults.
MAP_ROOT=$LANES
MAP_FLAGS="-ffile-prefix-map=$MAP_ROOT=/usr/src/u-boot -fdebug-prefix-map=$MAP_ROOT=/usr/src/u-boot -fmacro-prefix-map=$MAP_ROOT=/usr/src/u-boot"
MAKE_PREFIX_ARGS=("KCFLAGS+=$MAP_FLAGS" "KAFLAGS+=$MAP_FLAGS" "HOSTCFLAGS+=$MAP_FLAGS" "HOSTCXXFLAGS+=$MAP_FLAGS")
finish(){ st=$?; trap - EXIT; rm -rf -- "$LANES"; exit "$st"; }
trap finish EXIT
make_lane(){
 lane=$1; dir=$LANES/$lane; build=$LANES/$lane-build
 cp -a "$SRC/." "$dir"
 if [ "$lane" = signed ]; then
  cp "$dir/include/configs/qemu-riscv.h" "$dir/include/configs/qemu-riscv.h.orig"
  patch --dry-run --batch --fuzz=0 --forward -p1 -d "$dir" < "$PATCH" >/dev/null || die "patch dry-run"
  patch --batch --fuzz=0 --forward -p1 --reject-file="$dir/patch.rej" -d "$dir" < "$PATCH" >/dev/null || die "patch apply"
  [ ! -e "$dir/patch.rej" ] || die "patch reject"
  [ "$(grep -cF '#define CFG_ENV_FLAGS_LIST_STATIC "bootcmd:sr,rollback_min:dw"' "$dir/include/configs/qemu-riscv.h")" -eq 1 ] || die "patch content"
  ! grep -qF CFG_ENV_FLAGS_LIST_STATIC "$dir/include/configs/qemu-riscv.h.orig" || die "source already patched"
  unlink "$dir/include/configs/qemu-riscv.h.orig"
 fi
 case "$lane" in
  nosign) frags=("$ROOT/configs/frag-nosign.config");;
  signed) frags=("$ROOT/configs/frag-verify.config" "$ROOT/configs/frag-env-fat.config");;
  pflash) frags=("$ROOT/configs/frag-pflash.config");;
 esac
 make -C "$dir" O="$build" ARCH=riscv CROSS_COMPILE="$CROSS" "${MAKE_PREFIX_ARGS[@]}" qemu-riscv64_smode_defconfig >/dev/null
 (cd "$build" && "$dir/scripts/kconfig/merge_config.sh" -m .config "${frags[@]}") >/dev/null
 make -C "$dir" O="$build" ARCH=riscv CROSS_COMPILE="$CROSS" "${MAKE_PREFIX_ARGS[@]}" olddefconfig >/dev/null
 expect_cfg "$lane" "$build/.config"
 export ARCH=riscv CROSS_COMPILE="$CROSS" SOURCE_DATE_EPOCH=1786203077 KBUILD_BUILD_USER=sbt KBUILD_BUILD_HOST=sbt KBUILD_BUILD_TIMESTAMP='Thu Aug 13 00:00:00 UTC 2026' TZ=UTC LC_ALL=C
 make -C "$dir" O="$build" ARCH=riscv CROSS_COMPILE="$CROSS" "${MAKE_PREFIX_ARGS[@]}" -j"$JOBS" >/dev/null
 [ -f "$build/u-boot" ] && [ -f "$build/u-boot.bin" ] || die "missing lane output"
 case "$lane" in
  nosign) install -m 0755 "$build/u-boot" "$OUT/u-boot-nosign";;
  signed)
   install -m 0755 "$build/u-boot" "$OUT/u-boot-signed"
   [ "$(grep -aFo 'bootcmd:sr,rollback_min:dw' "$build/u-boot" | wc -l)" -eq 1 ] || die "signed env-flags macro missing or duplicated"
   ;;
  pflash) [ "$(stat -c %s "$build/u-boot.bin")" -le 33554432 ] || die "pflash source exceeds 32 MiB"; install -m 0644 "$build/u-boot.bin" "$OUT/u-boot-pflash.bin"; truncate -s 33554432 "$OUT/u-boot-pflash.bin";;
 esac
}
make_lane nosign
make_lane signed
make_lane pflash
SIGNED_BUILD=$LANES/signed-build
[ -x "$SIGNED_BUILD/tools/mkimage" ] && [ -x "$SIGNED_BUILD/tools/mkenvimage" ] || \
 make -C "$LANES/signed" O="$SIGNED_BUILD" ARCH=riscv CROSS_COMPILE="$CROSS" "${MAKE_PREFIX_ARGS[@]}" tools-only NO_PYTHON=1 >/dev/null
[ -x "$SIGNED_BUILD/tools/mkimage" ] && [ -x "$SIGNED_BUILD/tools/mkenvimage" ] || die "missing host tools"
install -m 0755 "$SIGNED_BUILD/tools/mkimage" "$OUT/mkimage"
install -m 0755 "$SIGNED_BUILD/tools/mkenvimage" "$OUT/.mkenvimage"
[ "$(stat -c %s "$OUT/u-boot-pflash.bin")" -eq 33554432 ] || die "pflash size"
for artifact in u-boot-nosign u-boot-signed u-boot-pflash.bin mkimage .mkenvimage; do
 [ -f "$OUT/$artifact" ] && [ ! -L "$OUT/$artifact" ] || die "missing firmware output: $artifact"
 ! grep -aF -- "$MAP_ROOT" "$OUT/$artifact" >/dev/null || die "random lane path embedded in $artifact"
 ! grep -aF -- "$(basename "$MAP_ROOT")" "$OUT/$artifact" >/dev/null || die "random lane basename embedded in $artifact"
 ! grep -aF -- '.sbt-lanes.' "$OUT/$artifact" >/dev/null || die "staging marker embedded in $artifact"
done
mv -- "$OUT" "$TARGET_OUT"
echo "build-uboot: built three lanes from ${U[UBOOT_ARCHIVE_ROOT]} (${U[UBOOT_COMMIT]})"
