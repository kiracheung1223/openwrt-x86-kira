#!/usr/bin/env python3
"""Boot an image in QEMU on the serial console and check the first boot.

  boot-test.py IMAGE.img --firmware uefi|bios --log serial.log [--timeout SECONDS]

Passes when the console comes up, the boot-time init scripts finish, every /etc/uci-defaults script has run (they delete
themselves on success), the firmware says "by kira", the WAN ignores the upstream's DNS, and OpenClash is
installed but disabled. A first-boot partition resize may reboot once; that is followed.
"""
import argparse
import os
import shutil
import sys
import tempfile

import pexpect

CONSOLE = "Please press Enter to activate this console."
PROMPT = r"root@[^:\r\n]+:[^#\r\n]*# "
END = "__BOOTTEST_END__"

CHECKS = r"""
sleep 5; n=0; while ps w | grep -v grep | grep -q 'rc.common .* boot'; do n=$((n+1)); [ $n -gt 120 ] && break; sleep 2; done
echo "R_STILL=$(ps w | grep 'rc.common .* boot' | grep -v grep | sed 's/.*rc.common //' | tr '\n' ';')"
echo "R_UPTIME=$(cut -d' ' -f1 /proc/uptime)"
n=0; while [ -n "$(ls /etc/uci-defaults 2>/dev/null)" ] && [ $n -lt 90 ]; do n=$((n+1)); sleep 2; done
echo "R_RELEASE=$(. /etc/openwrt_release; echo $DISTRIB_DESCRIPTION)"
echo "R_PENDING=$(ls /etc/uci-defaults 2>/dev/null | tr '\n' ' ')"
echo "R_PEERDNS=$(uci -q get network.wan.peerdns)"
echo "R_WANDNS=$(uci -q get network.wan.dns)"
echo "R_OCLASH=$(uci -q get openclash.config.enable)"
echo "R_LAN=$(uci -q get network.lan.ipaddr)"
df -h / | tail -n 1
for f in /root/firstboot-*.log; do echo "--- $f"; tail -n 5 "$f"; done
"""


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("image")
    ap.add_argument("--firmware", choices=["uefi", "bios"], required=True)
    ap.add_argument("--log", required=True)
    ap.add_argument("--timeout", type=int, default=0)
    a = ap.parse_args()

    kvm = os.access("/dev/kvm", os.R_OK | os.W_OK)
    timeout = a.timeout or (300 if kvm else 1500)
    check_timeout = timeout + 600
    cmd = ["qemu-system-x86_64", "-m", "1024", "-smp", "2", "-nographic", "-serial", "mon:stdio",
           "-drive", f"file={a.image},format=raw,if=virtio",
           "-netdev", "user,id=wan", "-device", "virtio-net-pci,netdev=wan",
           "-netdev", "user,id=lan", "-device", "virtio-net-pci,netdev=lan"]
    cmd += ["-enable-kvm", "-cpu", "host"] if kvm else ["-accel", "tcg", "-cpu", "max"]
    tmp = tempfile.mkdtemp()
    if a.firmware == "uefi":
        code = next((p for p in ["/usr/share/OVMF/OVMF_CODE_4M.fd", "/usr/share/OVMF/OVMF_CODE.fd"] if os.path.exists(p)), None)
        varsrc = next((p for p in ["/usr/share/OVMF/OVMF_VARS_4M.fd", "/usr/share/OVMF/OVMF_VARS.fd"] if os.path.exists(p)), None)
        if not code or not varsrc:
            sys.exit("OVMF firmware not found")
        vars_ = os.path.join(tmp, "vars.fd")
        shutil.copy(varsrc, vars_)
        cmd += ["-drive", f"if=pflash,format=raw,readonly=on,file={code}", "-drive", f"if=pflash,format=raw,file={vars_}"]
    print(f"boot-test: {a.firmware}, {'KVM' if kvm else 'TCG'}, timeout {timeout}s", flush=True)

    log = open(a.log, "w", encoding="utf-8", errors="replace")
    child = pexpect.spawn(cmd[0], cmd[1:], encoding="utf-8", codec_errors="replace", timeout=timeout, logfile=log)
    out = None
    try:
        boots = 0
        while out is None:
            i = child.expect([CONSOLE, r"Kernel panic", pexpect.EOF, pexpect.TIMEOUT])
            if i != 0:
                sys.exit(f"FAIL: {['', 'kernel panic', 'QEMU exited', 'no console marker before timeout'][i]}")
            boots += 1
            if boots > 3:
                sys.exit("FAIL: rebooting in a loop")
            print(f"boot-test: console up (boot {boots})", flush=True)
            child.sendline("")
            if child.expect([PROMPT, pexpect.TIMEOUT], timeout=60) != 0:
                sys.exit("FAIL: no shell prompt on the serial console")
            # kernel messages on the console would break the result lines
            child.sendline("dmesg -n 1; cat > /tmp/boottest.sh <<'EOF'")
            for line in CHECKS.strip().splitlines():
                child.sendline(line)
            child.sendline("EOF")
            child.sendline('sh /tmp/boottest.sh; echo __BOOT""TEST_END__')
            i = child.expect([END, CONSOLE, pexpect.EOF, pexpect.TIMEOUT], timeout=check_timeout)
            if i == 0:
                out = child.before
            elif i == 1:
                # first-boot partition resize may reboot once; the marker is already consumed, so handle it here
                print("boot-test: rebooted during first boot (partition resize), following it", flush=True)
                child.sendline("")
                if child.expect([PROMPT, pexpect.TIMEOUT], timeout=60) != 0:
                    sys.exit("FAIL: no shell prompt after the reboot")
                child.sendline("dmesg -n 1; cat > /tmp/boottest.sh <<'EOF'")
                for line in CHECKS.strip().splitlines():
                    child.sendline(line)
                child.sendline("EOF")
                child.sendline('sh /tmp/boottest.sh; echo __BOOT""TEST_END__')
                if child.expect([END, pexpect.EOF, pexpect.TIMEOUT], timeout=check_timeout) != 0:
                    sys.exit("FAIL: checks did not finish after the reboot")
                out = child.before
            else:
                sys.exit(f"FAIL: checks did not finish ({'QEMU exited' if i == 2 else f'timeout {check_timeout}s'})")
    finally:
        child.terminate(force=True)
        log.close()
        shutil.rmtree(tmp, ignore_errors=True)
    res = {}
    for line in out.splitlines():
        line = line.strip()
        if line.startswith("R_") and "=" in line:
            k, v = line.split("=", 1)
            res[k] = v.strip()
    print(out, flush=True)
    errors = []
    if "by kira" not in res.get("R_RELEASE", ""):
        errors.append(f"firmware description: {res.get('R_RELEASE')!r}")
    if res.get("R_PENDING"):
        errors.append(f"uci-defaults scripts still pending: {res['R_PENDING']}")
    if res.get("R_PEERDNS") != "0" or "223.5.5.5" not in res.get("R_WANDNS", ""):
        errors.append(f"WAN DNS: peerdns={res.get('R_PEERDNS')!r} dns={res.get('R_WANDNS')!r}")
    if res.get("R_OCLASH") != "0":
        errors.append(f"OpenClash enable={res.get('R_OCLASH')!r} (expected installed and disabled)")
    if not res.get("R_LAN", "").startswith("192.168.5.1"):
        errors.append(f"LAN address {res.get('R_LAN')!r}")
    if errors:
        sys.exit("FAIL: " + "; ".join(errors))
    print(f"PASS: {a.firmware} boot test", flush=True)


def show_log_tail(path, n=120):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            lines = f.read().splitlines()
    except OSError:
        return
    print(f"----- last {n} lines of {path} -----", flush=True)
    print("\n".join(lines[-n:]), flush=True)


if __name__ == "__main__":
    try:
        main()
    except SystemExit as e:
        if e.code not in (None, 0):
            print(e.code, flush=True)
            show_log_tail(sys.argv[sys.argv.index("--log") + 1])
            sys.exit(1)
        raise
