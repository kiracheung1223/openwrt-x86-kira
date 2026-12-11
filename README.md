# openwrt-x86-kira

OpenWrt images for x86_64 soft routers, branded "by kira". Formerly `openwrt-clone-image`; the old GitHub URL redirects here.

**Updated:** 2026-12-11 03:05 Beijing time (UTC+8) — see [CHANGELOG.md](CHANGELOG.md).

The repo has two kinds of image:

| | Reference-router disk image (v20261204) | Generic x86_64 image (v20261211) |
| --- | --- | --- |
| What | Full-disk image taken from one configured router | Built from the official ImageBuilder with `build.sh` |
| Hardware | Mini PCs like the source box | Any x86_64 PC, mini PC or VM (UEFI or legacy BIOS) |
| Ports | `eth0` WAN, `eth1`–`eth3` LAN | Detected at first boot (`eth0` WAN, all other ports LAN) |
| Login | `root` / `password` (change it) | No password; LuCI asks for one at first login |
| Wi-Fi | 2.4 GHz AP `agent-wifi` / `password` (change it) | 2.4 GHz AP with random SSID suffix and per-box random key; 5 GHz off |
| mihomo core | as installed on the source box | v1, v2 or v3 picked for the CPU at first boot |
| Release asset | `openwrt-25.12.4-x86_64-clone-20261204.img.gz` (published before the rename; the name stays) | `openwrt-25.12.4-x86_64-generic-kira-YYYYMMDD-combined(-efi).img.gz` on the v20261211 release, built by GitHub Actions |

Both have OpenWrt 25.12.4 (the generic image uses the official release kernel, 6.12.87; the reference-router image has 6.18.36), an ext4 root that grows to fill the disk on first boot, and OpenClash
installed but **disabled, with no subscription, node or proxy config**. No SSH keys are authorised.

## Generic x86_64 image

### Build

Releases are built in GitHub Actions (`.github/workflows/release.yml`): pushing a `v*` tag runs `build.sh` on
ubuntu-latest, secret-scans the images (subscription/node links, private keys, tokens, root password, SSH keys,
the reference site's LAN client and upstream addresses, MACs), boot-tests `combined-efi` with OVMF (UEFI) and
`combined` with SeaBIOS in QEMU on the serial console, and only then publishes the release with both images, their
`.sha256` and `release-notes/<tag>.md` as the text. A failed step publishes nothing; the serial logs and images stay
in the run's artifacts for 7 days. "Run workflow" with an empty tag builds and tests without releasing.

To build locally instead:

On an x86_64 Linux host with the [ImageBuilder prerequisites](https://openwrt.org/docs/guide-user/additional-software/imagebuilder)
plus `curl`, `zstd` and `python3`:

```sh
./build.sh
```

It downloads the official OpenWrt 25.12.4 x86/64 ImageBuilder, the OpenClash 0.48.002 package and the mihomo
v1.19.34 `amd64-compatible`, `amd64-v2` and `amd64-v3` cores, checks every download against its published SHA-256
(OpenWrt `sha256sums`, GitHub asset digests) and stops on a mismatch. Output in `out/`:

- `openwrt-25.12.4-x86_64-generic-kira-YYYYMMDD-combined-efi.img.gz`: GPT, boots on **UEFI and legacy BIOS**. Use this one.
- `openwrt-25.12.4-x86_64-generic-kira-YYYYMMDD-combined.img.gz`: MBR, legacy BIOS only, for old boards and some hypervisors.
- a `.sha256` for each image and the package `.manifest`.

Versions can be overridden: `OPENWRT_VERSION`, `OPENCLASH_VERSION`, `MIHOMO_VERSION`, `ROOTFS_MB` (default 1024).

### Flash

```sh
sha256sum -c openwrt-25.12.4-x86_64-generic-kira-YYYYMMDD-combined-efi.img.gz.sha256
gunzip -c openwrt-25.12.4-x86_64-generic-kira-YYYYMMDD-combined-efi.img.gz | sudo dd of=/dev/sdX bs=4M conv=fsync
```

Or write the `.img.gz` with balenaEtcher/Rufus, or boot a live Linux USB on the target box and `dd` to its internal
disk (`/dev/nvme0n1`, `/dev/sda`, `/dev/mmcblk0`). This erases the whole disk. For a VM, convert with
`qemu-img convert -O qcow2` (PVE: `qm importdisk`).

### BIOS / UEFI

- **Secure Boot must be off.** OpenWrt's GRUB is not signed.
- UEFI: boot "UEFI OS" / the disk's EFI entry. Legacy/CSM also works with the `combined-efi` image.
- Disable "fast boot" if the NIC or USB keyboard is missing until the OS loads.
- Set "Restore on AC power loss" to Power On so the router comes back after an outage.
- PVE/QEMU: OVMF (UEFI) or SeaBIOS both work; ESXi: EFI firmware with Secure Boot off.

### What happens on the first boot

The scripts run once from `/etc/uci-defaults` (in name order), log to `/root/firstboot-*.log`, and delete themselves:

1. `93-nic-autoassign` lists the wired ports in kernel order. With two or more ports, `eth0` is WAN (DHCP and
   DHCPv6) and all others are bridged into LAN at `192.168.5.1/24`; with one port, it is LAN so LuCI stays reachable.
   To choose differently, put `WAN=eth2` (or `WAN=` for none) and/or `LAN_IP=192.168.10.1` in `/etc/nic-layout`
   before the first boot. Ports and their drivers are logged to `/root/firstboot-nic.log`.
2. `94-wifi-setup` turns a detected Wi-Fi card into a 2.4 GHz access point on the LAN; 5 GHz stays off
   ([Wi-Fi](#wi-fi) below).
3. `95-firstboot-resize` grows the root partition and its ext4 to fill the disk (details below).
4. `96-openclash-install` installs the bundled OpenClash package offline, puts the oc-kira overwrite script and rule
   list in `/etc/openclash/custom/`, and applies the reference settings: fake-ip, rule mode, router traffic proxied,
   encrypted DNS only (plain UDP nameservers off, dnsmasq `filter_aaaa=1`), sniffer on, IPv6 and QUIC off,
   OpenClash's own auto-update off. OpenClash stays disabled.
5. `97-mihomo-core-select` picks the mihomo core for this CPU (next section).
6. `98-system-defaults` sets Asia/Shanghai time, Chinese NTP servers, LuCI in Chinese, and "by kira" in the version.
   It also makes `wan`/`wan6` ignore the DNS servers the upstream pushes (`peerdns=0`) and sets `223.5.5.5`
   `119.29.29.29` instead. With OpenClash on, dnsmasq forwards only to the core; these are the fallback while
   OpenClash is off or reverted. Undo: `uci -q delete network.wan.dns; uci set network.wan.peerdns=1; uci commit network; ifup wan`.

### mihomo core: v1 / v2 / v3

The image carries all three cores and keeps the highest one the CPU supports:

| Level | Required CPU flags | Examples |
| --- | --- | --- |
| v3 | v2 + `avx avx2 bmi1 bmi2 f16c fma abm movbe` | Pentium Gold 8505, N100/N150/N305, Core i3+ since Haswell, Ryzen |
| v2 | `cx16 lahf_lm popcnt sse4_1 sse4_2 ssse3` | Celeron J4125/J4105, N5105/N5095, J1900, Atom C3000 |
| v1 | anything else | very old or unusual CPUs, some hypervisors with a minimal CPU model |

Each candidate is test-run before it is installed; if it doesn't start, the next lower level is tried. The choice is
written to `openclash.config.core_version` (`linux-amd64-v3`, `-v2` or `-v1`) and logged to `/root/firstboot-core.log`.
Check with `cat /root/firstboot-core.log` or `/etc/openclash/core/clash_meta -v`.

In a VM, pass the host CPU through (PVE: CPU type `host`), or the guest may only see v1 flags.

### NIC drivers

| Chip | Driver (package) | Typical boards |
| --- | --- | --- |
| Intel i225-V / i226-V 2.5G | `igc` (kmod-igc) | J4125/N5105/N100 multi-port mini PCs |
| Intel i210 / i211 / i350 | `igb` (kmod-igb) | older J4125/J1900 boxes, server cards |
| Intel I217/I218/I219 onboard | `e1000e` (kmod-e1000e) | Core/Pentium desktops and NUCs |
| Intel 82540 (emulated) | `e1000` (kmod-e1000) | QEMU/ESXi default NIC |
| Intel X520/X540/X550, X710 10G | `ixgbe`, `i40e` | 10G PCIe cards |
| Realtek RTL8111/8168, RTL8125/8126 | `r8169` + firmware (in-kernel; the vendor `kmod-r8125`/`r8126`/`r8168` claim the same IDs and are not included) | budget boards, 2.5G Realtek boxes |
| Broadcom, Aquantia | `tg3`, `bnx2`, `atlantic` | HP/Dell desktops, 5G/10G cards |
| virtio, vmxnet3 | `virtio-net` (built into the kernel), `vmxnet3` | PVE/QEMU/KVM, ESXi |
| USB: RTL8152/8153, AX88179 | `usb-net-rtl8152`, `usb-net-asix-ax88179` | USB 1G/2.5G adapters |

Wi-Fi cards: see [Wi-Fi](#wi-fi) below.
Packages marked optional in `packages-x86.txt` are skipped (and the build says so) if 25.12.4's feeds don't carry them.

### Wi-Fi

Drivers and firmware for the cards found in x86 mini PCs are built in, with `wpad-openssl` (WPA2/WPA3), `iw` and
`wireless-regdb`:

| Vendor | Cards | Driver / firmware |
| --- | --- | --- |
| Intel | **AX200**, AX201, AX210/AX211, 9260/9560, 8260/8265, 7265/7265D | `iwlwifi` + `iwlwifi-firmware-*` |
| MediaTek | MT7921 / MT7922 (AMD RZ608/RZ616), MT7915 / MT7916 | `mt7921e`, `mt7915e` + firmware |
| Realtek | RTL8852AE/BE/CE (rtw89), RTL8822BE/CE, RTL8821CE (rtw88) | `rtw89-*`, `rtw88-*` |
| Qualcomm Atheros | AR9xxx, QCA988x/9888/9984/6174, QCN9074/WCN6855 | `ath9k`, `ath10k`, `ath11k` + firmware |

**Default: 2.4 GHz access point on, 5 GHz off.** On the first boot `94-wifi-setup` configures every detected card:

- country `CN` on every radio;
- the 2.4 GHz radio is **enabled** as an AP bridged into the LAN: channel 6 on Intel cards (their firmware refuses
  automatic channel selection), auto on others; HE20 on Wi-Fi 6 cards, otherwise HT20. A single-radio dual-band card
  that came up on 5 GHz is switched to 2.4 GHz;
- 5 GHz (and 6 GHz) radios are **disabled**, with the same SSID and key already filled in;
- SSID `OpenWrt-kira-XXXX` (`XXXX` = the last four hex digits of the card's MAC), WPA2-PSK, and a **random
  16-character key generated on the box at first boot**. Nothing is shared between installs and no real SSID or
  password is in the image.

Read the key from LuCI (Network → Wireless → Edit) or `cat /root/wifi-initial.txt` (root only) over a LAN cable, then
**change the SSID and key** and delete that file. The log is `/root/firstboot-wifi.log`. A card that isn't on its
defaults (e.g. a config kept across sysupgrade) is left alone.

Why on: the 2.4 GHz AP is WPA2 with a per-box random key, so it's usable out of the box without being open. Why not
5 GHz: the target cards (Intel) can't host a 5 GHz AP, and on a single-radio card 2.4 GHz and 5 GHz can't run at once.
To turn Wi-Fi off entirely: `uci set wireless.radio0.disabled=1; uci commit wireless; wifi`.

**Intel AX200/AX210 (and 7265/8265/9260) limits.** Intel's LAR (location-aware regulatory) firmware ignores the
configured country and only allows initiating radiation on 5 GHz after it has seen other access points, so OpenWrt
can't run a 5 GHz AP on these cards (hostapd fails with "no IR" channel errors). In practice they are **2.4 GHz AP
only** (up to 20/40 MHz; HE20 on AX200/AX210). They work fine as 5 GHz *clients* (station mode, e.g. as a WAN uplink).
For a 5 GHz/6 GHz AP use a MediaTek MT7915/MT7916 or Qualcomm ath10k/ath11k card.

**Turning on 5 GHz by hand** (cards that support a 5 GHz AP, e.g. MT7915/MT7916, ath10k):

```sh
uci show wireless | grep -E "=wifi-device|\.band="     # find the 5g radio, e.g. radio1
uci set wireless.radio1.disabled=0
uci set wireless.radio1.channel=36                     # CN: 36-48 or 149-165
uci set wireless.radio1.htmode=HE80                    # VHT80 on Wi-Fi 5 cards
uci commit wireless && wifi
```

On a single-radio dual-band card (Intel, MT7921/7922, RTL8852) there is one radio: `uci set wireless.radio0.band=5g`
plus channel/htmode as above moves it from 2.4 to 5 GHz (Intel cards will refuse to start the AP, see above).

### Automatic expansion on first boot

On the first boot the image grows the root partition and its ext4 filesystem to fill the disk it was written to,
online and without an extra reboot. A one-shot script (`/etc/uci-defaults/95-firstboot-resize`, also in this repo)
finds the root disk from the kernel's root PARTUUID, moves the backup GPT to the end of the disk (GPT image), grows
the root partition to 100%, and runs `resize2fs`. It logs to `/root/firstboot-resize.log` and deletes itself after
success. The PARTUUID is unchanged, and on a disk that is already full it does nothing. If the kernel can't re-read
the table online it reboots once.

The reference-router image was tested in QEMU (UEFI) on 30, 64 and 128 GB disks: `/` came up at 29.5, 62.9 and 125.9 GiB.

### After the first boot

1. Open `http://192.168.5.1`, set the root password, set up WAN (PPPoE etc.) under Network → Interfaces, and change
   the Wi-Fi SSID and key under Network → Wireless (then `rm /root/wifi-initial.txt`).
2. Add your subscription in OpenClash (it is never part of the image), then enable OpenClash.
3. Optional maintenance jobs: `sh /usr/share/oc-kira/install.sh` (`WITH_REBOOT=0` skips the reboot). It installs
   - `oc-healthcheck --cron` every 10 min: restarts OpenClash after 3 critical failures (at most hourly), repairs a
     half torn-down OpenClash (`--heal`), and never restarts it while the WAN is down (one `WAN DOWN` log line) or
     the clock is unset; logs a LAN/WAN subnet overlap as `ERROR` (`LAN_CONFLICT_FALLBACK` to auto-move the LAN, off);
   - `oc-postboot`: post-boot check (waits up to 30 min more for a dead WAN instead of restarting OpenClash, retries
     NTP after the core is up, refreshes GEO data older than 10 days after a PASS) and `/root/oc-boot-history.log`;
   - `oc-ai-guard`: AI domains answer NXDOMAIN while OpenClash is enabled but its core is down, so AI traffic never
     leaves over the local line;
   - `oc-sub-update`: safe manual subscription update (detached; repairs OpenClash if the update is killed);
   - `oc-geo-update` Wed 04:30 and `oc-weekly-reboot` Fri 03:00, both skipped while another update runs (the
     reboot also when uptime < 6 h or the clock is unset).

   Settings: `/etc/oc-healthcheck.conf` (optional). Log: `/root/oc-healthcheck.log`. Safe OpenClash/mihomo updates
   (Sat 03:00, keeps the v1/v2/v3 level): `install -m 755 /usr/share/oc-kira/openclash-autoupdate /usr/bin/ &&
   echo '0 3 * * 6 /usr/bin/openclash-autoupdate' >> /etc/crontabs/root && /etc/init.d/cron restart`.
4. Check: `sh /usr/share/oc-kira/verify.sh`.

## Notes on known hardware

- **Celeron J4125 (v2).** Gets the v2 core. Common NICs are i211 (igb), i225-V (igc) or RTL8111 (r8169). Early
  i225-V revisions (B1/B2) can drop the link at 2.5G: if the log shows `igc ... NIC Link is Down` repeatedly, force
  1G on the switch side or use a port wired to a 1G device. Intel 7265/AX200 cards are 2.4 GHz AP only.
- **Celeron N5105 / N5095 (v2).** Gets the v2 core. On i226-V boxes, Energy-Efficient Ethernet and PCIe ASPM can
  cause link drops or freezes: `ethtool --set-eee eth0 eee off` (per port; add to `/etc/rc.local` to keep it), and
  turn ASPM off in the BIOS if it persists. Keep the BIOS updated; early N5105 BIOSes are behind many freezes.
- **Pentium Gold 8505 (v3).** Gets the v3 core. Usually i226-V (igc). **If your 8505 box already runs a
  vendor-specific OpenWrt build that you rely on, do not flash this generic image over it**: back up that disk first
  (or use a second disk), because its custom drivers/config are not in this image.
- **N100 / N150 / N305 (v3).** Gets the v3 core; i226-V (igc) or RTL8125 (r8169) on most boards.
- **eMMC boards.** The disk shows as `/dev/mmcblk0`; expansion works the same way.
- **Virtual machines.** virtio-net (PVE/KVM), vmxnet3 (ESXi) and e1000 are included. Add at least two NICs if the
  VM is the router; with one NIC it comes up as LAN only.

## Reference-router disk image (v20261204)

Full-disk image of the reference router, flashable as is. The project was called openwrt-clone-image when this release was published, so its asset keeps the `clone` name.

- **Firmware:** OpenWrt 25.12.4 (r32933-4ccb782af7 by kira), kernel 6.18.36, x86/64, UEFI boot, ext4 root
- **Source hardware:** x86_64 mini PC with NVMe disk and an Intel Wireless-AC 7265 (7265D) card
- **Image size:** 1.53 GiB raw, about 341 MiB gzipped
- **Ports:** `eth0` is WAN (DHCP); `eth1`–`eth3` are LAN

| Setting | Value |
| --- | --- |
| LAN address | `192.168.5.1/24` |
| LuCI / SSH login | `root` / `password` |
| Wi-Fi | SSID `agent-wifi`, WPA2-PSK (CCMP), key `password`, 2.4 GHz, auto channel, HT20 |

Change both passwords after the first boot.

```sh
shasum -a 256 -c openwrt-25.12.4-x86_64-clone-20261204.img.gz.sha256
gunzip -c openwrt-25.12.4-x86_64-clone-20261204.img.gz | sudo dd of=/dev/sdX bs=4M conv=fsync
```

Replace `/dev/sdX` with the target disk (on macOS, `/dev/rdiskN` and `bs=4m`, after `diskutil unmountDisk`).
This erases the whole disk.
