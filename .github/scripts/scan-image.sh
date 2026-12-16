#!/usr/bin/env bash
# scan-image.sh IMAGE.img... : fail if a built image carries secrets or personal data.
# Mounts each image's root filesystem read-only and checks the text files for proxy subscription/node links,
# private keys, authorised SSH keys, API tokens (including this run's GITHUB_TOKEN), a set root password,
# private addresses other than the documented 192.168.5.1 LAN, and MAC addresses. Needs sudo (loop devices).
set -euo pipefail

fail=0
bad() { echo "SECRET-SCAN FAIL [$1]: $2"; fail=1; }

for img in "$@"; do
	echo "== $img"
	loop=$(sudo losetup -Pf --show -r "$img")
	mnt=$(mktemp -d)
	trap 'sudo umount "$mnt" 2>/dev/null; sudo losetup -d "$loop" 2>/dev/null' EXIT
	sudo partprobe "$loop" 2>/dev/null || true
	root=
	for p in "$loop"p*; do
		[ "$(sudo blkid -o value -s TYPE "$p" 2>/dev/null)" = ext4 ] || continue
		sudo mount -o ro "$p" "$mnt"
		if [ -f "$mnt/etc/openwrt_release" ]; then root=$p; break; fi
		sudo umount "$mnt"
	done
	[ -n "$root" ] || { bad "$img" "no OpenWrt root filesystem found"; continue; }

	# text files only (-I); binaries and compressed packages are not configuration
	g() { sudo grep -rIlE "$@" "$mnt/etc" "$mnt/root" "$mnt/usr/share/oc-kira" 2>/dev/null || true; }

	hits=$(g '(^|[^A-Za-z0-9])(vmess|vless|trojan|ssr?|hysteria2?|hy2|tuic|anytls)://[A-Za-z0-9]')
	[ -z "$hits" ] || bad subscription "$hits"
	hits=$(g -- '-----BEGIN ([A-Z]+ )?PRIVATE KEY-----')
	[ -z "$hits" ] || bad private-key "$hits"
	hits=$(g '(ghp|gho|ghs|ghu)_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|xox[bpa]-[A-Za-z0-9-]{10,}|AKIA[0-9A-Z]{16}')
	[ -z "$hits" ] || bad token "$hits"
	if [ -n "${GITHUB_TOKEN:-}" ] && sudo grep -rqF -- "$GITHUB_TOKEN" "$mnt" 2>/dev/null; then bad token "this run's GITHUB_TOKEN found in the image"; fi
	for f in "$mnt"/etc/dropbear/authorized_keys "$mnt"/root/.ssh/authorized_keys; do
		if sudo test -s "$f"; then bad ssh-key "${f#"$mnt"} is not empty"; fi
	done
	if sudo grep -qE '^root:[^:*!]+:' "$mnt/etc/shadow"; then bad password "root has a password set in /etc/shadow"; fi
	for f in dropbear_rsa_host_key dropbear_ed25519_host_key; do
		if sudo test -e "$mnt/etc/dropbear/$f"; then bad host-key "/etc/dropbear/$f baked into the image"; fi
	done
	# private addresses that must not be baked in: 192.168.5.2-254 (only the LAN address 192.168.5.1 is allowed)
	# and 192.168.100.x; PERSONAL_IP_RE (repo variable) adds more, e.g. a public address
	re='\b192\.168\.5\.([2-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-4])\b|\b192\.168\.100\.[0-9]{1,3}\b'
	[ -n "${PERSONAL_IP_RE:-}" ] && re="$re|$PERSONAL_IP_RE"
	hits=$(sudo grep -rIohE "$re" "$mnt/etc/config" "$mnt/etc/uci-defaults" "$mnt/root" "$mnt/usr/share/oc-kira" 2>/dev/null | sort -u || true)
	[ -z "$hits" ] || bad personal-ip "$(echo "$hits" | tr '\n' ' ')"
	# OpenWrt's stock configs carry placeholder MACs (00:11:22:33:44:55/66 in /etc/config examples)
	hits=$(sudo grep -rIohiE '\b([0-9a-f]{2}:){5}[0-9a-f]{2}\b' "$mnt/etc/config" "$mnt/etc/uci-defaults" "$mnt/root" "$mnt/usr/share/oc-kira" 2>/dev/null |
		sort -u | grep -viE '^(00:){5}00$|^(ff:){5}ff$|^00:11:22:33:44:[0-9a-f]{2}$|^aa:bb:cc:dd:ee:ff$|^12:34:56:78:9a:bc$' || true)
	[ -z "$hits" ] || bad mac "$(echo "$hits" | tr '\n' ' ')"

	sudo umount "$mnt"; sudo losetup -d "$loop"; trap - EXIT
	echo "   scanned $root"
done
[ "$fail" = 0 ] && echo "secret scan: clean"
exit "$fail"
