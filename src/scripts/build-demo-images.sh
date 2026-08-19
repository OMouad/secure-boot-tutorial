#!/usr/bin/env bash
set -euo pipefail
umask 022
export LC_ALL=C
die(){ echo "build-demo-images: FAIL: $*" >&2; exit 1; }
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
SRC_ROOT=$(cd "$SCRIPT_DIR/.." && pwd -P)
PUBLIC_ROOT=$(cd "$SRC_ROOT/.." && pwd -P)
IMAGES=${SBT_IMAGES:-}
FIRMWARE_DIR=${SBT_FIRMWARE_DIR:-}
MKIMAGE=${SBT_MKIMAGE:-$PUBLIC_ROOT/.mkimage}
MKENVIMAGE=${SBT_MKENVIMAGE:-$PUBLIC_ROOT/.mkenvimage}
QEMU=${SBT_QEMU:-qemu-system-riscv64}
DTC=${SBT_DTC:-dtc}
MKIMAGE_SOURCE_DATE_EPOCH=1786203077
FAT_SOURCE_DATE_EPOCH=1786203076
FAT_TZ=UTC0
while [ "$#" -gt 0 ]; do
 case "$1" in
  --images) [ "$#" -ge 2 ] || die usage; IMAGES=$2; shift 2;;
  --firmware-dir) [ "$#" -ge 2 ] || die usage; FIRMWARE_DIR=$2; shift 2;;
  --mkimage) [ "$#" -ge 2 ] || die usage; MKIMAGE=$2; shift 2;;
  --mkenvimage) [ "$#" -ge 2 ] || die usage; MKENVIMAGE=$2; shift 2;;
  --qemu) [ "$#" -ge 2 ] || die usage; QEMU=$2; shift 2;;
  --dtc) [ "$#" -ge 2 ] || die usage; DTC=$2; shift 2;;
  *) die usage;;
 esac
done
[ -n "$IMAGES" ] || die "--images is required"
case "$IMAGES" in /*) ;; *) die "images path must be absolute";; esac
reject_path_tricks "$IMAGES"
reject_symlink_ancestors "$IMAGES"
IMAGES_PARENT=$(dirname "$IMAGES")
[ -d "$IMAGES_PARENT" ] || die "images parent must already exist"
IMAGES_PARENT=$(cd -P "$IMAGES_PARENT" && pwd)
IMAGES_BASE=$(basename "$IMAGES")
[ -n "$IMAGES_BASE" ] && [ "$IMAGES_BASE" != . ] && [ "$IMAGES_BASE" != .. ] || die "invalid images name"
TARGET_IMAGES=$IMAGES_PARENT/$IMAGES_BASE
[ ! -e "$TARGET_IMAGES" ] && [ ! -L "$TARGET_IMAGES" ] || die "images output target already exists"
case "$TARGET_IMAGES/" in "$PUBLIC_ROOT/keys/"*) die "images output is inside key inputs";; esac
case "$TARGET_IMAGES/" in "$SRC_ROOT/"*) die "images output is inside source inputs";; esac
[ -z "$FIRMWARE_DIR" ] || {
  case "$FIRMWARE_DIR" in /*) ;; *) die "firmware directory must be absolute";; esac
  reject_path_tricks "$FIRMWARE_DIR"
  reject_symlink_ancestors "$FIRMWARE_DIR"
  [ -d "$FIRMWARE_DIR" ] && [ ! -L "$FIRMWARE_DIR" ] || die "firmware directory is invalid"
  FIRMWARE_DIR=$(cd -P "$FIRMWARE_DIR" && pwd)
  case "$TARGET_IMAGES/" in "$FIRMWARE_DIR/"*) die "images output is inside firmware inputs";; esac
  [ "$(find "$FIRMWARE_DIR" -mindepth 1 -maxdepth 1 | wc -l)" -eq 5 ] || die "firmware directory has extras or missing tools"
  for tool_name in mkimage .mkenvimage; do
    [ -f "$FIRMWARE_DIR/$tool_name" ] && [ ! -L "$FIRMWARE_DIR/$tool_name" ] || die "missing firmware tool: $tool_name"
    [ "$(stat -c %a "$FIRMWARE_DIR/$tool_name")" = 755 ] || die "firmware tool mode drift: $tool_name"
  done
  [ "$(cd "$(dirname "$MKIMAGE")" && pwd -P)/$(basename "$MKIMAGE")" = "$FIRMWARE_DIR/mkimage" ] || die "mkimage is outside firmware directory"
  [ "$(cd "$(dirname "$MKENVIMAGE")" && pwd -P)/$(basename "$MKENVIMAGE")" = "$FIRMWARE_DIR/.mkenvimage" ] || die "mkenvimage is outside firmware directory"
  while IFS= read -r path; do
    case "$(basename "$path")" in
      u-boot-nosign|u-boot-signed|u-boot-pflash.bin|mkimage|.mkenvimage) :;;
      *) die "unexpected firmware entry: $(basename "$path")";;
    esac
  done < <(find "$FIRMWARE_DIR" -mindepth 1 -maxdepth 1 -print)
}
[ -f "$MKIMAGE" ] && [ ! -L "$MKIMAGE" ] && [ -x "$MKIMAGE" ] || die "mkimage is not a regular executable"
[ -f "$MKENVIMAGE" ] && [ ! -L "$MKENVIMAGE" ] && [ -x "$MKENVIMAGE" ] || die "mkenvimage is not a regular executable"
command -v "$QEMU" >/dev/null || die "QEMU is missing"
command -v "$DTC" >/dev/null || die "dtc is missing"
WORK=$(mktemp -d "$IMAGES_PARENT/.sbt-images.XXXXXX") || die "cannot create image staging"
cleanup(){ st=$?; trap - EXIT; [ -d "$WORK" ] && rm -rf -- "$WORK"; exit "$st"; }
trap cleanup EXIT
IMAGES=$WORK/images
MANIFEST_STAGE=$WORK/SHA256SUMS
mkdir "$IMAGES"
[ -n "$FIRMWARE_DIR" ] && {
  for lane in u-boot-nosign u-boot-signed u-boot-pflash.bin; do
    [ -f "$FIRMWARE_DIR/$lane" ] && [ ! -L "$FIRMWARE_DIR/$lane" ] || die "missing firmware lane: $lane"
    case "$lane" in u-boot-nosign|u-boot-signed) [ "$(stat -c %a "$FIRMWARE_DIR/$lane")" = 755 ] || die "firmware mode drift: $lane";; *) [ "$(stat -c %a "$FIRMWARE_DIR/$lane")" = 644 ] || die "firmware mode drift: $lane";; esac
    install -m "$(stat -c %a "$FIRMWARE_DIR/$lane")" "$FIRMWARE_DIR/$lane" "$IMAGES/$lane"
  done
}

KEYS=$WORK/keys
mkdir "$KEYS"
 [ -d "$PUBLIC_ROOT/keys" ] && [ ! -L "$PUBLIC_ROOT/keys" ] || die "source key directory is not a directory"
 [ "$(find "$PUBLIC_ROOT/keys" -mindepth 1 -maxdepth 1 | wc -l)" -eq 5 ] || die "source key directory has extras or missing files"
while IFS= read -r path; do
 name=$(basename "$path")
 case "$name" in attacker.crt|attacker.key|dev.crt|dev.key|README.md) ;; *) die "unexpected key-directory entry: $name";; esac
 [ -f "$path" ] && [ ! -L "$path" ] && [ "$(stat -c %a "$path")" = 644 ] || die "invalid key-directory entry: $name"
done < <(find "$PUBLIC_ROOT/keys" -mindepth 1 -maxdepth 1 -print)
for name in attacker.crt attacker.key dev.crt dev.key; do
 path=$PUBLIC_ROOT/keys/$name
 [ -f "$path" ] && [ ! -L "$path" ] || die "missing or non-regular demo key: $name"
 [ "$(stat -c %a "$path")" = 644 ] || die "demo key mode drift: $name"
 install -m 0644 "$path" "$KEYS/$name"
done
[ "$(find "$KEYS" -mindepth 1 -maxdepth 1 -type f | wc -l)" -eq 4 ] || die "unexpected staged key count"
[ -z "$(find "$KEYS" -mindepth 1 -maxdepth 1 ! -type f -print -quit)" ] || die "non-regular staged key"

PAYLOAD=$SRC_ROOT/payloads
ITS=$SRC_ROOT/its/kernel.its
ANTI=$SRC_ROOT/scripts/antirollback.cmd
[ -f "$PAYLOAD/kernel-v1.bin" ] && [ "$(stat -c %s "$PAYLOAD/kernel-v1.bin")" -eq 16384 ] || die "kernel-v1 payload mismatch"
[ -f "$PAYLOAD/kernel-v2.bin" ] && [ "$(stat -c %s "$PAYLOAD/kernel-v2.bin")" -eq 16384 ] || die "kernel-v2 payload mismatch"
[ -f "$PAYLOAD/dummy.dts" ] && [ -f "$ITS" ] && [ -f "$ANTI" ] || die "source FIT input missing"
"$DTC" -I dts -O dtb -o "$WORK/dummy.dtb" "$PAYLOAD/dummy.dts" >/dev/null 2>&1 || die "dummy DTS compilation failed"
install -m 0644 "$PAYLOAD/kernel-v1.bin" "$WORK/kernel-v1.bin"
install -m 0644 "$PAYLOAD/kernel-v2.bin" "$WORK/kernel-v2.bin"

"$QEMU" -M virt -m 256M -smp 1 -machine "dumpdtb=$WORK/control-raw.dtb" -nographic >/dev/null 2>&1 || die "QEMU control-DTB dump failed"
[ -s "$WORK/control-raw.dtb" ] || die "QEMU emitted no control DTB"
"$DTC" -I dtb -O dts -o "$WORK/control-normalized.dts" "$WORK/control-raw.dtb" >/dev/null 2>&1 || die "control DTB decompile failed"
sed -i '/^[[:space:]]*rng-seed[[:space:]]*=/d;/^[[:space:]]*kaslr-seed[[:space:]]*=/d' "$WORK/control-normalized.dts"
! grep -qE 'rng-seed|kaslr-seed' "$WORK/control-normalized.dts" || die "control seed survived normalization"
"$DTC" -I dts -O dtb -o "$IMAGES/control-nokey.dtb" "$WORK/control-normalized.dts" >/dev/null 2>&1 || die "no-key DTB compile failed"
chmod 0644 "$IMAGES/control-nokey.dtb"
! "$DTC" -I dtb -O dts "$IMAGES/control-nokey.dtb" 2>/dev/null | grep -qE 'key-dev|rng-seed|kaslr-seed' || die "no-key DTB is not keyless and normalized"
cp -- "$IMAGES/control-nokey.dtb" "$IMAGES/control.dtb"
chmod 0644 "$IMAGES/control.dtb"
CONTROL_BEFORE=$(sha256sum "$IMAGES/control.dtb" | cut -d' ' -f1)

render_fit(){
 version=$1
 sed -e "s|/incbin/(\"kernel.bin\")|/incbin/(\"kernel-v${version}.bin\")|" \
     -e "s|/incbin/(\"antirollback-v1.txt\")|/incbin/(\"antirollback-v${version}.txt\")|" \
     -e "s|signed boot v1|signed boot v${version}|g" \
     -e "s|firmware-version=<1>|firmware-version=<${version}>|" \
     "$ITS" > "$WORK/v${version}.its"
 sed "s/\${FWVER}/${version}/" "$ANTI" > "$WORK/antirollback-v${version}.txt"
}
render_fit 1
render_fit 2
(
 cd "$WORK"
 TZ=UTC0 SOURCE_DATE_EPOCH="$MKIMAGE_SOURCE_DATE_EPOCH" "$MKIMAGE" -f v1.its -k keys -K "$IMAGES/control.dtb" -r "$IMAGES/kernel-v1.itb" >/dev/null
 TZ=UTC0 SOURCE_DATE_EPOCH="$MKIMAGE_SOURCE_DATE_EPOCH" "$MKIMAGE" -f v2.its -k keys -r "$IMAGES/kernel-v2.itb" >/dev/null
)
CONTROL_AFTER=$(sha256sum "$IMAGES/control.dtb" | cut -d' ' -f1)
[ "$CONTROL_BEFORE" != "$CONTROL_AFTER" ] || die "mkimage -K did not change control DTB"
"$DTC" -I dtb -O dts "$IMAGES/control.dtb" 2>/dev/null | grep -q 'key-dev' || die "dev key was not injected"
! "$DTC" -I dtb -O dts "$IMAGES/control.dtb" 2>/dev/null | grep -q 'attacker' || die "attacker key reached control DTB"

sed -e 's|/incbin/("kernel.bin")|/incbin/("kernel-v1.bin")|' "$ITS" > "$WORK/wrongkey.its"
mkdir "$WORK/wrongkey"
install -m 0644 "$KEYS/attacker.key" "$WORK/wrongkey/dev.key"
install -m 0644 "$KEYS/attacker.crt" "$WORK/wrongkey/dev.crt"
( cd "$WORK" && TZ=UTC0 SOURCE_DATE_EPOCH="$MKIMAGE_SOURCE_DATE_EPOCH" "$MKIMAGE" -f wrongkey.its -k wrongkey -r "$IMAGES/kernel-wrongkey.itb" >/dev/null )
sed -e 's|/incbin/("kernel.bin")|/incbin/("kernel-v1.bin")|' \
    -e 's|signature { algo="sha256,rsa2048"; key-name-hint="dev"; sign-images="kernel","fdt","bootscript"; };||' \
    -e 's|description="signed boot v1"|description="unsigned boot"|' \
    "$ITS" > "$WORK/unsigned.its"
( cd "$WORK" && TZ=UTC0 SOURCE_DATE_EPOCH="$MKIMAGE_SOURCE_DATE_EPOCH" "$MKIMAGE" -f unsigned.its "$IMAGES/kernel-unsigned.itb" >/dev/null )
cp -- "$IMAGES/kernel-v1.itb" "$IMAGES/kernel-v1-forgedver.itb"
python3 - "$IMAGES/kernel-v1-forgedver.itb" <<'PY'
import sys
path = sys.argv[1]
data = bytearray(open(path, "rb").read())
needle = b"setenv fw_version 1"
if data.count(needle) != 1:
    raise SystemExit("forged-version marker is not unique")
pos = data.find(needle) + len(needle) - 1
data[pos] = ord("9")
open(path, "wb").write(data)
PY

TZ=UTC0 SOURCE_DATE_EPOCH="$MKIMAGE_SOURCE_DATE_EPOCH" "$MKIMAGE" -A riscv -O linux -T kernel -C none -a 0x88000000 -e 0x88000000 \
 -n 'unsigned legacy kernel' -d "$PAYLOAD/kernel-v1.bin" "$IMAGES/kernel-legacy.uImage" >/dev/null
[ -s "$IMAGES/kernel-legacy.uImage" ] || die "legacy uImage missing"
printf 'rollback_min=0\n' > "$WORK/uboot.env"
SOURCE_DATE_EPOCH="$FAT_SOURCE_DATE_EPOCH" "$MKENVIMAGE" -s 0x20000 -o "$WORK/uboot.env.bin" "$WORK/uboot.env" >/dev/null
# Smallest deterministic geometry holding the 128 KiB env: 1 cylinder, 16 heads, 32 sectors (FAT12).
truncate -s 262144 "$IMAGES/env.img"
TZ="$FAT_TZ" SOURCE_DATE_EPOCH="$FAT_SOURCE_DATE_EPOCH" mformat -i "$IMAGES/env.img" -v ENVDISK -N 0x53425431 -t 1 -h 16 -n 32 -c 1 :: >/dev/null
TZ="$FAT_TZ" SOURCE_DATE_EPOCH="$FAT_SOURCE_DATE_EPOCH" mcopy -i "$IMAGES/env.img" "$WORK/uboot.env.bin" ::uboot.env >/dev/null

python3 - "$IMAGES/env.img" "$WORK/uboot.env.bin" <<'PY'
import datetime
import os
import struct
import sys

image_path, payload_path = sys.argv[1:]
image = open(image_path, "rb").read()
payload = open(payload_path, "rb").read()

def fail(message):
    raise SystemExit("build-demo-images: FAIL: " + message)

def u16(offset):
    return struct.unpack_from("<H", image, offset)[0]

def u32(offset):
    return struct.unpack_from("<I", image, offset)[0]

if len(image) != 262144:
    fail("environment image size is not 262144 bytes")
if u16(11) != 512 or image[13] != 1 or u16(14) != 1 or image[16] != 2:
    fail("environment BPB sector/FAT geometry drift")
if u16(17) != 112 or u16(19) != 512 or u16(22) != 2 or u16(24) != 32 or u16(26) != 16:
    fail("environment BPB root/geometry fields drift")
if u32(39) != 0x53425431 or image[43:54] != b"ENVDISK    " or image[54:62] != b"FAT12   ":
    fail("environment serial/label/filesystem type drift")
root_sectors = (u16(17) * 32 + u16(11) - 1) // u16(11)
data_sectors = u16(19) - (u16(14) + image[16] * u16(22) + root_sectors)
if data_sectors != 500 or data_sectors // image[13] >= 4085:
    fail("environment is not the expected 500-cluster FAT12 geometry")

instant = datetime.datetime.fromtimestamp(1786203076, datetime.timezone.utc)
fat_date = ((instant.year - 1980) << 9) | (instant.month << 5) | instant.day
fat_time = (instant.hour << 11) | (instant.minute << 5) | (instant.second // 2)
root_offset = (u16(14) + image[16] * u16(22)) * u16(11)
entries = []
for index in range(u16(17)):
    entry = image[root_offset + index * 32:root_offset + (index + 1) * 32]
    if not entry or entry[0] == 0:
        break
    if entry[0] == 0xE5 or entry[11] == 0x0F:
        fail("environment root contains deleted/long-name entries")
    name = entry[:11]
    if name not in (b"ENVDISK    ", b"UBOOT   ENV"):
        fail("environment root contains an unexpected entry")
    entries.append(entry)
if len(entries) != 2:
    fail("environment root entry count drift")
for entry in entries:
    if entry[11] == 0x08:
        if entry[:11] != b"ENVDISK    ":
            fail("volume-label entry name/attribute drift")
    elif entry[11] == 0x20:
        if entry[:11] != b"UBOOT   ENV" or struct.unpack_from("<I", entry, 28)[0] != 131072:
            fail("UBOOT.ENV root entry name/size drift")
    else:
        fail("environment root entry attribute drift")
    if entry[13] != 0 or u16(root_offset + entries.index(entry) * 32 + 14) != fat_time:
        fail("environment creation timestamp drift")
    if u16(root_offset + entries.index(entry) * 32 + 16) != fat_date:
        fail("environment creation date drift")
    if u16(root_offset + entries.index(entry) * 32 + 18) != fat_date:
        fail("environment access date drift")
    if u16(root_offset + entries.index(entry) * 32 + 22) != fat_time:
        fail("environment write timestamp drift")
    if u16(root_offset + entries.index(entry) * 32 + 24) != fat_date:
        fail("environment write date drift")
if len(payload) != 131072:
    fail("mkenvimage output size is not 131072 bytes")
PY
TZ="$FAT_TZ" SOURCE_DATE_EPOCH="$FAT_SOURCE_DATE_EPOCH" mcopy -i "$IMAGES/env.img" ::uboot.env "$WORK/uboot.env.roundtrip" >/dev/null
cmp -s "$WORK/uboot.env.bin" "$WORK/uboot.env.roundtrip" || die "environment payload roundtrip changed bytes"
[ "$(stat -c %s "$WORK/uboot.env.roundtrip")" -eq 131072 ] || die "environment roundtrip size drift"
install -m 0755 "$MKIMAGE" "$IMAGES/mkimage"

for path in control.dtb control-nokey.dtb env.img kernel-legacy.uImage kernel-unsigned.itb \
 kernel-v1-forgedver.itb kernel-v1.itb kernel-v2.itb kernel-wrongkey.itb mkimage \
 u-boot-nosign u-boot-pflash.bin u-boot-signed; do
 [ -f "$IMAGES/$path" ] && [ ! -L "$IMAGES/$path" ] || die "missing generated output: $path"
done
chmod 0644 "$IMAGES/control.dtb" "$IMAGES/control-nokey.dtb" "$IMAGES/env.img" "$IMAGES/kernel-legacy.uImage" \
  "$IMAGES/kernel-unsigned.itb" "$IMAGES/kernel-v1-forgedver.itb" "$IMAGES/kernel-v1.itb" "$IMAGES/kernel-v2.itb" \
  "$IMAGES/kernel-wrongkey.itb" "$IMAGES/u-boot-pflash.bin"
chmod 0755 "$IMAGES/mkimage" "$IMAGES/u-boot-nosign" "$IMAGES/u-boot-signed"
for path in control.dtb control-nokey.dtb env.img kernel-legacy.uImage kernel-unsigned.itb \
 kernel-v1-forgedver.itb kernel-v1.itb kernel-v2.itb kernel-wrongkey.itb u-boot-pflash.bin; do
 [ "$(stat -c %a "$IMAGES/$path")" = 644 ] || die "generated output mode drift: $path"
 [ -f "$IMAGES/$path" ] && [ ! -L "$IMAGES/$path" ] || die "generated output type drift: $path"
done
for path in mkimage u-boot-nosign u-boot-signed; do
 [ "$(stat -c %a "$IMAGES/$path")" = 755 ] || die "generated output mode drift: $path"
 [ -f "$IMAGES/$path" ] && [ ! -L "$IMAGES/$path" ] || die "generated output type drift: $path"
done
[ "$(find "$IMAGES" -mindepth 1 -maxdepth 1 | wc -l)" -eq 13 ] || die "generated output count mismatch before manifest"
sha256sum "$IMAGES"/* | sed "s#  $IMAGES/#  #" | LC_ALL=C sort -k2,2 > "$MANIFEST_STAGE"
[ "$(wc -l < "$MANIFEST_STAGE")" -eq 13 ] || die "manifest row count mismatch"
! grep -qE '  SHA256SUMS$' "$MANIFEST_STAGE" || die "manifest hashes itself"
install -m 0644 "$MANIFEST_STAGE" "$IMAGES/SHA256SUMS"
[ -f "$IMAGES/SHA256SUMS" ] && [ ! -L "$IMAGES/SHA256SUMS" ] || die "generated manifest type drift"
[ "$(stat -c %a "$IMAGES/SHA256SUMS")" = 644 ] || die "generated manifest mode drift"
[ "$(find "$IMAGES" -mindepth 1 -maxdepth 1 | wc -l)" -eq 14 ] || die "manifest output count mismatch"
mv -- "$IMAGES" "$TARGET_IMAGES"
echo "build-demo-images: generated 13 runtime outputs and SHA256SUMS"
