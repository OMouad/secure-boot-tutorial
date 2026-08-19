# Build the local tutorial image from this directory as its Docker context.
FROM debian:trixie-slim@sha256:38a76d01668772e381ad2826d876627c89e7133e2f8a0f5d567306798b0f2a16 AS build-base
# BuildKit is required: the builder stage uses heredoc RUN blocks, which the legacy builder
# silently treats as no-ops. This no-op tmpfs probe makes a legacy build fail fast instead.
RUN --mount=type=tmpfs,target=/buildkit-probe true
RUN printf '%s\n' \
 'deb [check-valid-until=no signed-by=/usr/share/keyrings/debian-archive-keyring.pgp] http://snapshot.debian.org/archive/debian/20260803T000000Z trixie main' \
 'deb [check-valid-until=no signed-by=/usr/share/keyrings/debian-archive-keyring.pgp] http://snapshot.debian.org/archive/debian/20260803T000000Z trixie-updates main' \
 'deb [check-valid-until=no signed-by=/usr/share/keyrings/debian-archive-keyring.pgp] http://snapshot.debian.org/archive/debian-security/20260803T000000Z trixie-security main' \
 > /etc/apt/sources.list \
 && rm -f /etc/apt/sources.list.d/debian.sources \
 && apt-get -o Acquire::Check-Valid-Until=false update \
 && apt-get install -y --no-install-recommends \
    ca-certificates curl bzip2 build-essential gcc-riscv64-linux-gnu binutils-riscv64-linux-gnu \
    bison flex bc libssl-dev pkg-config python3 device-tree-compiler qemu-system-misc mtools \
    patch file openssl \
 && rm -rf /var/lib/apt/lists/*

FROM build-base AS builder
WORKDIR /work/tutorial
COPY src /work/tutorial/src
COPY keys /work/tutorial/keys
RUN <<'SH'
set -eu
fail(){ echo "Docker source build: FAIL: $*" >&2; exit 1; }
env_file=/work/tutorial/src/upstream/u-boot.env
archive=/work/u-boot.tar.bz2
root_name=
url=
sha=
version=
tag=
tag_object=
commit=
seen=0
while IFS= read -r line || [ -n "$line" ]; do
  case "$line" in
    UBOOT_VERSION=*) [ -z "$version" ] || fail duplicate UBOOT_VERSION; version=${line#*=};;
    UBOOT_TAG=*) [ -z "$tag" ] || fail duplicate UBOOT_TAG; tag=${line#*=};;
    UBOOT_TAG_OBJECT=*) [ -z "$tag_object" ] || fail duplicate UBOOT_TAG_OBJECT; tag_object=${line#*=};;
    UBOOT_COMMIT=*) [ -z "$commit" ] || fail duplicate UBOOT_COMMIT; commit=${line#*=};;
    UBOOT_URL=*) [ -z "$url" ] || fail duplicate UBOOT_URL; url=${line#*=};;
    UBOOT_SHA256=*) [ -z "$sha" ] || fail duplicate UBOOT_SHA256; sha=${line#*=};;
    UBOOT_ARCHIVE_ROOT=*) [ -z "$root_name" ] || fail duplicate UBOOT_ARCHIVE_ROOT; root_name=${line#*=};;
    *) fail "unknown or malformed upstream authority line";;
  esac
  case "${line#*=}" in *[[:space:]]*) fail "upstream authority contains whitespace";; esac
  seen=$((seen + 1))
done < "$env_file"
[ "$seen" -eq 7 ] && [ "$version" = 2026.04 ] && [ "$tag" = v2026.04 ] \
 && [ "$tag_object" = 32750a1d473aa4932de6303e62afc5306aee2b1f ] \
 && [ "$commit" = 88dc2788777babfd6322fa655df549a019aa1e69 ] \
 && [ "$url" = https://ftp.denx.de/pub/u-boot/u-boot-2026.04.tar.bz2 ] \
 && [ "$sha" = ac7c04b8b7004923b00a4e5d6699c5df4d21233bac9fda690d8cfbc209fff2fd ] \
 && [ "$root_name" = u-boot-2026.04 ] || fail "incomplete or unexpected upstream authority"
case "$url" in https://ftp.denx.de/pub/u-boot/u-boot-2026.04.tar.bz2) ;; *) fail "unexpected acquisition URL";; esac
[ "${#sha}" -eq 64 ] || fail "invalid archive SHA"
case "$sha" in *[!0-9a-f]*) fail "invalid archive SHA";; esac
curl --fail --show-error --location --proto '=https' --tlsv1.2 "$url" -o "$archive"
printf '%s  %s\n' "$sha" "$archive" | sha256sum -c -
python3 - "$archive" "$root_name" <<'PY'
import posixpath, sys, tarfile
archive, root = sys.argv[1:]
prefix = root + "/"
with tarfile.open(archive, "r:bz2") as tf:
    members = tf.getmembers()
    if not members or not any(m.name == root or m.name == prefix for m in members):
        raise SystemExit("archive has no expected root")
    for m in members:
        name = m.name
        if "\x00" in name or name.startswith("/") or "\\" in name:
            raise SystemExit("archive path has unsafe bytes")
        if name != root and not name.startswith(prefix):
            raise SystemExit("archive member escapes root")
        norm = posixpath.normpath(name)
        if norm != name.rstrip("/") or norm == ".." or norm.startswith("../"):
            raise SystemExit("archive path is not normalized")
        if m.islnk() or m.issym():
            target = posixpath.normpath(posixpath.join(posixpath.dirname(name), m.linkname))
            if target != root and not target.startswith(prefix):
                raise SystemExit("archive link escapes root")
        elif not (m.isdir() or m.isfile()):
            raise SystemExit("archive contains unsupported member type")
PY
mkdir -p /work/source
tar --extract --file "$archive" --directory /work/source --no-same-owner
[ -d "/work/source/$root_name" ] || fail "archive extraction root mismatch"
grep -qx 'VERSION = 2026' "/work/source/$root_name/Makefile" || fail "local source version mismatch"
grep -qx 'PATCHLEVEL = 04' "/work/source/$root_name/Makefile" || fail "local source patchlevel mismatch"
chmod 0755 /work/tutorial/src/scripts/build-uboot.sh /work/tutorial/src/scripts/build-demo-images.sh
/work/tutorial/src/scripts/build-uboot.sh --source "/work/source/$root_name" --output /work/firmware-a --cross riscv64-linux-gnu- --jobs 2
sleep 3
/work/tutorial/src/scripts/build-uboot.sh --source "/work/source/$root_name" --output /work/firmware-b --cross riscv64-linux-gnu- --jobs 2
python3 - /work/firmware-a /work/firmware-b <<'PY'
import os
import stat
import sys

first, second = sys.argv[1:]

def snapshot(root):
    result = {}
    for current, dirs, files in os.walk(root, followlinks=False):
        for name in dirs + files:
            path = os.path.join(current, name)
            info = os.lstat(path)
            rel = os.path.relpath(path, root)
            if stat.S_ISLNK(info.st_mode) or not stat.S_ISREG(info.st_mode):
                raise SystemExit("firmware output contains a symlink/non-regular entry: " + rel)
            result[rel] = (stat.S_IMODE(info.st_mode), open(path, "rb").read())
    return result

left = snapshot(first)
right = snapshot(second)
if set(left) != set(right) or set(left) != {".mkenvimage", "mkimage", "u-boot-nosign", "u-boot-pflash.bin", "u-boot-signed"}:
    raise SystemExit("independent firmware builds do not have the exact five-entry output set")
for path in sorted(left):
    if left[path] != right[path]:
        raise SystemExit("independent firmware builds differ: " + path)
PY
demo_a=/work/images-a
demo_b=/work/images-b
demo_final=/work/images
promoted=0
cleanup_demo(){ status=$?; rm -rf -- "$demo_a" "$demo_b"; [ "$promoted" -eq 1 ] || rm -rf -- "$demo_final"; exit "$status"; }
trap cleanup_demo EXIT
[ ! -e "$demo_a" ] && [ ! -L "$demo_a" ] && [ ! -e "$demo_b" ] && [ ! -L "$demo_b" ] \
 && [ ! -e "$demo_final" ] && [ ! -L "$demo_final" ] || fail "demo output target already exists"
/work/tutorial/src/scripts/build-demo-images.sh --images "$demo_a" --firmware-dir /work/firmware-a --mkimage /work/firmware-a/mkimage --mkenvimage /work/firmware-a/.mkenvimage --qemu qemu-system-riscv64 --dtc dtc
sleep 3
/work/tutorial/src/scripts/build-demo-images.sh --images "$demo_b" --firmware-dir /work/firmware-b --mkimage /work/firmware-b/mkimage --mkenvimage /work/firmware-b/.mkenvimage --qemu qemu-system-riscv64 --dtc dtc
python3 - "$demo_a" "$demo_b" <<'PY'
import os
import stat
import sys

first, second = sys.argv[1:]

def snapshot(root):
    result = {}
    for current, dirs, files in os.walk(root, followlinks=False):
        for name in dirs + files:
            full = os.path.join(current, name)
            info = os.lstat(full)
            rel = os.path.relpath(full, root)
            if stat.S_ISLNK(info.st_mode) or not stat.S_ISREG(info.st_mode):
                raise SystemExit("demo output contains a symlink/non-regular entry: " + rel)
            result[rel] = (stat.S_IMODE(info.st_mode), open(full, "rb").read())
    return result

left = snapshot(first)
right = snapshot(second)
if len(left) != 14 or len(right) != 14:
    raise SystemExit("demo output must contain exactly 14 files including SHA256SUMS")
if set(left) != set(right):
    raise SystemExit("demo output path sets differ")
for path in sorted(left, key=lambda item: (item == "SHA256SUMS", item)):
    if left[path] != right[path]:
        raise SystemExit("demo output differs across generations: " + path)
PY
cmp -s "$demo_a/SHA256SUMS" "$demo_b/SHA256SUMS" || fail "demo SHA256SUMS differs across generations"
rm -rf -- "$demo_b"
mv -- "$demo_a" "$demo_final"
promoted=1
mkdir -p /work/src/configs
cp -p /work/tutorial/src/configs/build-contract.tsv /work/src/configs/build-contract.tsv
/work/tutorial/src/scripts/verify-hashes.sh /work/images >/dev/null
test -x /work/images/mkimage
test ! -e /work/images/u-boot-signed.bin
SH
COPY run /work/tutorial/run
COPY VERSIONS /work/tutorial/VERSIONS
COPY docker/entrypoint.sh /work/tutorial/docker/entrypoint.sh

FROM debian:trixie-slim@sha256:38a76d01668772e381ad2826d876627c89e7133e2f8a0f5d567306798b0f2a16 AS runtime
RUN printf '%s\n' \
 'deb [check-valid-until=no signed-by=/usr/share/keyrings/debian-archive-keyring.pgp] http://snapshot.debian.org/archive/debian/20260803T000000Z trixie main' \
 'deb [check-valid-until=no signed-by=/usr/share/keyrings/debian-archive-keyring.pgp] http://snapshot.debian.org/archive/debian/20260803T000000Z trixie-updates main' \
 'deb [check-valid-until=no signed-by=/usr/share/keyrings/debian-archive-keyring.pgp] http://snapshot.debian.org/archive/debian-security/20260803T000000Z trixie-security main' \
 > /etc/apt/sources.list \
 && rm -f /etc/apt/sources.list.d/debian.sources \
 && apt-get -o Acquire::Check-Valid-Until=false update \
 && apt-get install -y --no-install-recommends \
    bash coreutils ca-certificates openssl qemu-system-misc mtools device-tree-compiler xxd \
 && rm -rf /var/lib/apt/lists/* \
 && useradd --create-home --uid 1000 --shell /bin/bash sbt
WORKDIR /work
COPY --from=builder /work/images /work/images
COPY --from=builder /work/tutorial/run /work/run
COPY --from=builder /work/tutorial/keys /work/keys
COPY --from=builder /work/tutorial/VERSIONS /work/VERSIONS
COPY --from=builder /work/tutorial/src/configs/build-contract.tsv /work/src/configs/build-contract.tsv
COPY --from=builder /work/tutorial/src/upstream/u-boot.env /work/src/upstream/u-boot.env
COPY --from=builder /work/tutorial/src/scripts/verify-hashes.sh /work/src/scripts/verify-hashes.sh
COPY --from=builder /work/tutorial/src/scripts/antirollback.cmd /work/src/scripts/antirollback.cmd
COPY --from=builder /work/tutorial/src/its/kernel.its /work/src/its/kernel.its
COPY --from=builder /work/tutorial/src/payloads/dummy.dts /work/src/payloads/dummy.dts
COPY --from=builder /work/tutorial/src/payloads/kernel-v1.bin /work/src/payloads/kernel-v1.bin
COPY --from=builder /work/tutorial/src/payloads/kernel-v2.bin /work/src/payloads/kernel-v2.bin
COPY --from=builder /work/tutorial/docker/entrypoint.sh /work/docker/entrypoint.sh
RUN chmod 0755 /work/docker/entrypoint.sh /work/run/*.sh /work/src/scripts/verify-hashes.sh \
 && chmod 0644 /work/run/lib.sh \
 && test -z "$(find /work -type d \( -name test -o -name release -o -name .git \) -print -quit)" \
 && test -z "$(find /work -type f \( -name mkenvimage -o -name .mkenvimage -o -name fit_check_sign -o -name '*.tar.bz2' -o -name 'u-boot-signed.bin' \) -print -quit)" \
 && if ldd /work/images/mkimage | grep -q 'not found'; then exit 1; fi
USER sbt
ENTRYPOINT ["/work/docker/entrypoint.sh"]
