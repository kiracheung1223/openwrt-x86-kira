# Changelog

Times are Beijing time (UTC+8).

## v20261211 — 2026-12-11 03:05

Maintenance and DNS updates from the reference router (deployed there on 2026-12-10 22:00). First release built by GitHub Actions; see [release-notes/v20261211.md](release-notes/v20261211.md).

- `.github/workflows/release.yml`: on a `v*` tag, `build.sh` on ubuntu-latest, image secret scan
  (`.github/scripts/scan-image.sh`), QEMU boot tests of `combined-efi` (OVMF) and `combined` (SeaBIOS) with first-boot checks
  (`.github/scripts/boot-test.py`), then the GitHub release; nothing is published if a step fails.
- Project renamed from openwrt-clone-image to **openwrt-x86-kira** (repo `kiracheung1223/openwrt-x86-kira`; GitHub redirects the old URL and clones). The published v20261204 asset keeps its `clone` file name.
- `oc-kira/oc-healthcheck`: WAN-aware boot and cron checks (`WAN DOWN` logged once, no OpenClash restart while the
  line is down, boot keeps checking every 60 s for 30 min), LAN/WAN subnet conflict logged as ERROR (optional
  `LAN_CONFLICT_FALLBACK`, off), NTP retried after the core is up and HTTPS checks paused while the clock is unset,
  GEO data refreshed after a boot when older than 10 days. New settings: `WAN_PROBE_IPS`, `BOOT_WAN_CHECKS`,
  `BOOT_WAN_INTERVAL`, `LAN_CONFLICT_FALLBACK`, `GEO_CATCHUP_DAYS`, `WAN_IFACE`/`LAN_IFACE`.
- `98-system-defaults`: `wan`/`wan6` `peerdns=0` with `dns 223.5.5.5 119.29.29.29`, so the upstream's DNS is never
  used and dnsmasq has a fixed fallback while OpenClash is off or reverted.
- `95-firstboot-resize`: when the online `resize2fs` of the mounted root fails ("Invalid argument While checking for
  on-line resizing support", seen in the CI boot test), the root filesystem is grown through a loop device and the
  router reboots once, as in the OpenWrt wiki's expand_root; a second failure gives up and keeps the image size.
  New package `losetup`.
- README: what `install.sh` installs (health check, post-boot check, AI fail-closed guard, `oc-sub-update`, geo
  update and weekly reboot with their skip rules) and the WAN DNS default.

## v20261210 — 2026-12-10 21:55

Generic x86_64 image, built from the official ImageBuilder. **Build system only: no image was built or uploaded for
this tag** (see [release-notes/v20261210.md](release-notes/v20261210.md)).

- `build.sh`: OpenWrt 25.12.4 x86/64 ImageBuilder, `generic` profile, `combined-efi` (GPT, UEFI + legacy BIOS) and
  `combined` (MBR) ext4 images with `.sha256`; every download checked against its published SHA-256.
- `packages-x86.txt`: Intel igc/igb/e1000e/e1000/ixgbe/i40e, Realtek r8169 + firmware, Broadcom, Aquantia, vmxnet3,
  USB RTL8152/AX88179 NICs; NVMe/AHCI/eMMC/USB storage; CPU microcode; OpenClash dependencies with `dnsmasq-full`;
  LuCI in Chinese.
- Wi-Fi out of the box: Intel AX200/AX201/AX210/9xxx/8265/7265 (iwlwifi), MediaTek MT7921/MT7922/MT7915/MT7916,
  Realtek rtw89 (RTL8852AE/BE/CE) and rtw88 (RTL8822BE/CE, RTL8821CE), Qualcomm ath9k/ath10k/ath11k, with
  `wpad-openssl`, `iw`, `wireless-regdb`. `94-wifi-setup`: country CN, 2.4 GHz AP enabled on the LAN, 5/6 GHz radios
  disabled; SSID `OpenWrt-kira-<MAC suffix>`, random per-box WPA2 key in `/root/wifi-initial.txt`.
- Package list checked against the 25.12.4 feeds: dropped `kmod-virtio-net` (built into the kernel) and the vendor
  Realtek `kmod-r8125/r8126/r8168` (they claim the same PCI IDs as `r8169`); added `kmod-sdhci`.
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
- Release: `openwrt-25.12.4-x86_64-clone-20261204.img.gz` + `.sha256` (reference-router disk image with auto-expansion; asset name from before the rename to openwrt-x86-kira).

## v20261129 — 2026-11-29

- First disk image of the reference router (OpenWrt 25.12.4, UEFI, ext4) and README.
