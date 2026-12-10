# Changelog

Times are Beijing time (UTC+8).

## v20261210 — 2026-12-10 21:40

Generic x86_64 image, built from the official ImageBuilder. **Build system only: no image was built or uploaded for
this tag** (see [release-notes/v20261210.md](release-notes/v20261210.md)).

- `build.sh`: OpenWrt 25.12.4 x86/64 ImageBuilder, `generic` profile, `combined-efi` (GPT, UEFI + legacy BIOS) and
  `combined` (MBR) ext4 images with `.sha256`; every download checked against its published SHA-256.
- `packages-x86.txt`: Intel igc/igb/e1000e/e1000/ixgbe/i40e, Realtek r8169 (+ optional r8125/r8126/r8168), Broadcom,
  Aquantia, virtio/vmxnet3, USB RTL8152/AX88179 NICs; NVMe/AHCI/eMMC/USB storage; Intel Wi-Fi firmware; CPU microcode;
  OpenClash dependencies with `dnsmasq-full`; LuCI in Chinese.
- `93-nic-autoassign`: first-boot port detection (`eth0` WAN, others LAN; one port = LAN), `/etc/nic-layout` override.
- `96-openclash-install`: offline OpenClash 0.48.002 install with the oc-kira overwrite/rules and reference settings
  (fake-ip, rule, encrypted DNS only, sniffer, IPv6/QUIC off); disabled, no subscription.
- `97-mihomo-core-select`: mihomo v1.19.34 v1/v2/v3 chosen from the CPU flags, test-run, fallback to a lower level.
- `98-system-defaults`: Asia/Shanghai, CN NTP, LuCI zh-cn, "by kira".
- `oc-kira/`: router maintenance scripts (health check with self-heal, interrupt-safe subscription update, geo data,
  weekly reboot, safe OpenClash/mihomo auto-update now aware of `amd64-v2`, verify).
- README: BIOS/UEFI, NIC table, core levels, expansion, notes for J4125, N5105, Pentium 8505, N100, eMMC, VMs.

## v20261204 — 2026-12-04

- `95-firstboot-resize`: grow root partition and ext4 to the whole disk on first boot.
- Release: `openwrt-25.12.4-x86_64-clone-20261204.img.gz` + `.sha256` (clone image with auto-expansion).

## v20261129 — 2026-11-29

- First clone image of the source router (OpenWrt 25.12.4, UEFI, ext4) and README.
