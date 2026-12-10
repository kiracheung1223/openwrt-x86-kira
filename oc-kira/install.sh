#!/bin/sh
# Install the OpenWrt/OpenClash maintenance scripts. Run on the router from the directory holding the files.
# WITH_REBOOT=0 skips (and removes) the Friday 03:00 reboot cron line.
set -e
cd "$(dirname "$0")"

for f in oc-healthcheck oc-geo-update oc-weekly-reboot oc-sub-update; do
    sh -n "$f"
    command cp -f "$f" "/usr/bin/$f.new" && chmod 755 "/usr/bin/$f.new" && command mv -f "/usr/bin/$f.new" "/usr/bin/$f"
done
command cp -f oc-postboot.init /etc/init.d/oc-postboot && chmod 755 /etc/init.d/oc-postboot
/etc/init.d/oc-postboot enable
command cp -f oc-ai-guard.init /etc/init.d/oc-ai-guard && chmod 755 /etc/init.d/oc-ai-guard
/etc/init.d/oc-ai-guard enable
if /etc/init.d/oc-ai-guard running; then /etc/init.d/oc-ai-guard restart; else /etc/init.d/oc-ai-guard start; fi

CRON=/etc/crontabs/root
touch "$CRON"
add_cron() { grep -qF "$2" "$CRON" || echo "$1 $2" >>"$CRON"; }
if [ "${WITH_REBOOT:-1}" = 1 ]; then
    add_cron "0 3 * * 5" "/usr/bin/oc-weekly-reboot"
else
    sed -i "\#/usr/bin/oc-weekly-reboot#d" "$CRON"
fi
add_cron "*/10 * * * *" "/usr/bin/oc-healthcheck --cron"
add_cron "30 4 * * 3" "/usr/bin/oc-geo-update"
/etc/init.d/cron restart

for p in /usr/bin/oc-healthcheck /usr/bin/oc-geo-update /usr/bin/oc-weekly-reboot /usr/bin/oc-sub-update /etc/init.d/oc-postboot /etc/init.d/oc-ai-guard /etc/crontabs/root /root/oc-healthcheck.log; do
    grep -qxF "$p" /etc/sysupgrade.conf || echo "$p" >>/etc/sysupgrade.conf
done
echo "installed; cron:"; grep -E "oc-|openclash-autoupdate" "$CRON"
