#!/usr/bin/env bash
# Build the generic x86_64 "by kira" image with the official OpenWrt ImageBuilder (Linux x86_64 host).
#   ./build.sh                     # build into ./out
# Needs: the ImageBuilder's host prerequisites (openwrt.org "Using the Image Builder"), plus curl, zstd, python3.
# Environment overrides: OPENWRT_VERSION, OPENCLASH_VERSION, MIHOMO_VERSION, ROOTFS_MB, WORK, OUT, GITHUB_TOKEN
# (only to lift the GitHub API rate limit; it is never written anywhere).
# The image sets no root password and carries no subscription, node, key or token.
set -euo pipefail

OPENWRT_VERSION=${OPENWRT_VERSION:-25.12.4}
# "auto" = take it from the release's sha256sums over HTTPS; pin a value here to build reproducibly offline
OPENWRT_IB_SHA256=${OPENWRT_IB_SHA256:-auto}
OPENCLASH_VERSION=${OPENCLASH_VERSION:-0.48.002}
MIHOMO_VERSION=${MIHOMO_VERSION:-v1.19.34}
ROOTFS_MB=${ROOTFS_MB:-1024}
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-$HERE/work}
OUT=${OUT:-$HERE/out}
STAMP=$(TZ=Asia/Shanghai date +%Y%m%d)
NAME=openwrt-$OPENWRT_VERSION-x86_64-generic-kira-$STAMP

IB_NAME=openwrt-imagebuilder-$OPENWRT_VERSION-x86-64.Linux-x86_64
IB_URL=https://downloads.openwrt.org/releases/$OPENWRT_VERSION/targets/x86/64/$IB_NAME.tar.zst

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
for t in curl zstd gzip sha256sum python3 make tar; do command -v "$t" >/dev/null || die "missing host tool: $t"; done
[ "$(uname -m)" = x86_64 ] || die "the ImageBuilder runs on x86_64 Linux hosts only"

gh_api() {
	local auth=()
	[ -n "${GITHUB_TOKEN:-}" ] && auth=(-H "Authorization: Bearer $GITHUB_TOKEN")
	curl -fsSL "${auth[@]}" -H 'Accept: application/vnd.github+json' "https://api.github.com/$1"
}
# release asset "name" -> "url sha256" (sha256 from GitHub's asset digest)
gh_asset() {
	gh_api "repos/$1/releases/tags/$2" | python3 -c '
import json, sys
want = sys.argv[1]
for a in json.load(sys.stdin)["assets"]:
    if a["name"] == want:
        d = a.get("digest") or ""
        print(a["browser_download_url"], d.split(":", 1)[1] if d.startswith("sha256:") else "")
        break
else:
    sys.exit("asset not found: " + want)
' "$3"
}
fetch() {	# url sha256 dest
	if [ -f "$3" ] && echo "$2  $3" | sha256sum -c --status; then return; fi
	curl -fL --retry 3 -o "$3.part" "$1"
	[ -n "$2" ] || die "no sha256 published for $1; refusing to use it unchecked"
	echo "$2  $3.part" | sha256sum -c --status || die "sha256 mismatch for $1"
	mv -f "$3.part" "$3"
}

mkdir -p "$WORK/dl" "$OUT"

log "ImageBuilder $OPENWRT_VERSION"
if [ "$OPENWRT_IB_SHA256" = auto ]; then
	OPENWRT_IB_SHA256=$(curl -fsSL "https://downloads.openwrt.org/releases/$OPENWRT_VERSION/targets/x86/64/sha256sums" |
		awk -v f="*$IB_NAME.tar.zst" '$2 == f {print $1}')
fi
fetch "$IB_URL" "$OPENWRT_IB_SHA256" "$WORK/dl/$IB_NAME.tar.zst"
if [ ! -d "$WORK/$IB_NAME" ]; then
	tar -C "$WORK" -I zstd -xf "$WORK/dl/$IB_NAME.tar.zst"
fi
IB=$WORK/$IB_NAME

log "OpenClash $OPENCLASH_VERSION and mihomo $MIHOMO_VERSION (compatible / v2 / v3)"
FILES=$WORK/files
rm -rf "$FILES"
mkdir -p "$FILES/etc/uci-defaults" "$FILES/usr/share/oc-kira/pkgs" "$FILES/usr/share/oc-kira/cores"
read -r url sum < <(gh_asset vernesong/OpenClash "v$OPENCLASH_VERSION" "luci-app-openclash-$OPENCLASH_VERSION.apk")
fetch "$url" "$sum" "$WORK/dl/luci-app-openclash-$OPENCLASH_VERSION.apk"
cp "$WORK/dl/luci-app-openclash-$OPENCLASH_VERSION.apk" "$FILES/usr/share/oc-kira/pkgs/"
for lv in v1:compatible v2:v2 v3:v3; do
	asset=mihomo-linux-amd64-${lv#*:}-$MIHOMO_VERSION.gz
	read -r url sum < <(gh_asset MetaCubeX/mihomo "$MIHOMO_VERSION" "$asset")
	fetch "$url" "$sum" "$WORK/dl/$asset"
	cp "$WORK/dl/$asset" "$FILES/usr/share/oc-kira/cores/mihomo-${lv%%:*}.gz"
done

log "files overlay"
for f in 93-nic-autoassign 94-wifi-setup 95-firstboot-resize 96-openclash-install 97-mihomo-core-select 98-system-defaults; do
	install -m 0755 "$HERE/$f" "$FILES/etc/uci-defaults/$f"
done
cp -a "$HERE/oc-kira/." "$FILES/usr/share/oc-kira/"
chmod 0755 "$FILES"/usr/share/oc-kira/{install.sh,oc-*,openclash-autoupdate,verify.sh,openclash_custom_overwrite.sh}

log "package list"
cd "$IB"
PKGS=()
while read -r p; do
	p=${p%%#*}; p=${p//[[:space:]]/}
	[ -n "$p" ] || continue
	if [ "${p:0:1}" = '?' ]; then
		p=${p:1}
		if make -s manifest PROFILE=generic PACKAGES="$p" >/dev/null 2>&1; then PKGS+=("$p"); else echo "  optional package not available, skipped: $p"; fi
	else
		PKGS+=("$p")
	fi
done <"$HERE/packages-x86.txt"

# only the two disk images: combined-efi (GPT, UEFI + legacy BIOS) and combined (MBR, legacy BIOS)
sed -i -e 's/^CONFIG_TARGET_ROOTFS_SQUASHFS=y/# CONFIG_TARGET_ROOTFS_SQUASHFS is not set/' \
	-e 's/^CONFIG_TARGET_ROOTFS_TARGZ=y/# CONFIG_TARGET_ROOTFS_TARGZ is not set/' \
	-e 's/^CONFIG_ISO_IMAGES=y/# CONFIG_ISO_IMAGES is not set/' \
	-e 's/^CONFIG_VMDK_IMAGES=y/# CONFIG_VMDK_IMAGES is not set/' \
	-e 's/^CONFIG_VDI_IMAGES=y/# CONFIG_VDI_IMAGES is not set/' \
	-e 's/^CONFIG_VHDX_IMAGES=y/# CONFIG_VHDX_IMAGES is not set/' \
	-e 's/^CONFIG_QCOW2_IMAGES=y/# CONFIG_QCOW2_IMAGES is not set/' .config

log "make image (rootfs ${ROOTFS_MB} MiB, grown to the whole disk on first boot)"
make image PROFILE=generic PACKAGES="${PKGS[*]}" FILES="$FILES" ROOTFS_PARTSIZE="$ROOTFS_MB" EXTRA_IMAGE_NAME=kira

log "collect"
BIN=$IB/bin/targets/x86/64
for kind in combined-efi combined; do
	src=$(ls "$BIN"/*-ext4-"$kind".img.gz | head -n 1)
	dst=$OUT/$NAME-$kind.img.gz
	cp -f "$src" "$dst"
	(cd "$OUT" && sha256sum "${dst##*/}" >"${dst##*/}.sha256")
done
cp -f "$BIN"/*.manifest "$OUT/$NAME.manifest"
ls -l "$OUT"
