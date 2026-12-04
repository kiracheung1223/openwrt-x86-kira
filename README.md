# openwrt-clone-image

Flashable clone of an x86_64 OpenWrt soft router, branded "by kira".

## What it is

- **Firmware:** OpenWrt 25.12.4 (r32933-4ccb782af7 by kira), kernel 6.18.36, x86/64, UEFI boot, ext4 root
- **Hardware it was cloned from:** x86_64 mini PC with NVMe disk and an Intel Wireless-AC 7265 (7265D) card
- **Image size:** 1.53 GiB raw, about 341 MiB gzipped
- **Ports:** `eth0` is WAN (DHCP); `eth1`–`eth3` are LAN

## Defaults

| Setting | Value |
| --- | --- |
| LAN address | `192.168.5.1/24` |
| LuCI / SSH login | `root` / `password` |
| Wi-Fi | SSID `agent-wifi`, WPA2-PSK (CCMP), key `password`, 2.4 GHz, auto channel, HT20 |

Change both passwords after the first boot. The Intel 7265 cannot run a 5 GHz access point.

OpenClash and the Mihomo core are installed but disabled, with no subscription or proxy config. No SSH keys are authorised.

## Flashing

Download `openwrt-25.12.4-x86_64-clone-20261204.img.gz` and its `.sha256` from the release, then:

```sh
shasum -a 256 -c openwrt-25.12.4-x86_64-clone-20261204.img.gz.sha256
gunzip -c openwrt-25.12.4-x86_64-clone-20261204.img.gz | sudo dd of=/dev/sdX bs=4M conv=fsync
```

Replace `/dev/sdX` with the target disk (on macOS, `/dev/rdiskN` and `bs=4m`, after `diskutil unmountDisk`). This erases the whole disk.

## Automatic expansion on first boot

On the first boot the image grows the root partition and its ext4 filesystem to fill the disk it was written to, online and without an extra reboot. A one-shot script (`/etc/uci-defaults/95-firstboot-resize`, also in this repo) finds the root disk from the kernel's root PARTUUID, moves the backup GPT to the end of the disk, grows partition 2 to 100%, and runs `resize2fs`. It logs to `/root/firstboot-resize.log` and deletes itself after success. The PARTUUID is unchanged, and on a disk that is already full it does nothing.

Tested in QEMU (UEFI) on 30, 64 and 128 GB disks: `/` came up at 29.5, 62.9 and 125.9 GiB.

