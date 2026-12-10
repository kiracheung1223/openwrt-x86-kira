#!/bin/sh
# verify.sh - read-only verification of the oc-kira OpenClash setup. Changes nothing.
# Usage:  sh verify.sh                          (on the router)
#         sh verify.sh --router 192.168.1.1 [--key ~/.ssh/id_ed25519] [--user root]   (from a controlling machine)
#         add --no-traffic to skip the live rule-match tests
# Exit:   0 all PASS (WARNs allowed), 1 at least one FAIL

ROUTER= KEY= SSH_USER=root TRAFFIC=1 LOCAL=0
while [ $# -gt 0 ]; do
    case "$1" in
        --router) ROUTER=$2; shift ;;
        --key) KEY=$2; shift ;;
        --user) SSH_USER=$2; shift ;;
        --no-traffic) TRAFFIC=0 ;;
        --local) LOCAL=1 ;;
        -h|--help) sed -n 2,6p "$0"; exit 0 ;;
    esac
    shift
done

if [ "$LOCAL" = 0 ] && { [ -n "$ROUTER" ] || [ ! -f /etc/openwrt_release ]; }; then
    [ -n "$ROUTER" ] || { echo "not on OpenWrt: pass --router IP" >&2; exit 2; }
    set -- -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new
    [ -n "$KEY" ] && set -- "$@" -i "$KEY"
    a=--local; [ "$TRAFFIC" = 0 ] && a="$a --no-traffic"
    exec ssh "$@" "$SSH_USER@$ROUTER" "sh -s -- $a" <"$0"
fi

PATH=/usr/sbin:/usr/bin:/sbin:/bin
CONF=/etc/openclash/custom/oc-kira.conf
[ -f "$CONF" ] && . "$CONF"
US_GROUP=${OCK_US_GROUP:-🇺🇸 美国自动}
AI_GROUP=${OCK_AI_GROUP:-🤖 AI 美国}
NF_GROUP=${OCK_NF_GROUP:-🇭🇰 奈飞香港优选}
CC=${OCK_EXPECT_COUNTRY:-US}
NF_REGION=${OCK_NF_REGION:-hk}
PORT=$(uci -q get openclash.config.cn_port); PORT=${PORT:-9090}
SECRET=$(uci -q get openclash.config.dashboard_password)
NFAIL=0 NWARN=0

res() { # res PASS|WARN|FAIL "check" "detail"
    printf '%-4s %-28s %s\n' "$1" "$2" "$3"
    case "$1" in FAIL) NFAIL=$((NFAIL + 1)) ;; WARN) NWARN=$((NWARN + 1)) ;; esac
}
api() { curl -s -m "${2:-8}" -H "Authorization: Bearer $SECRET" "http://127.0.0.1:$PORT$1"; }
urlenc() { printf %s "$1" | hexdump -v -e '/1 "%02x"' | sed 's/\(..\)/%\1/g'; }

echo "== oc-kira verify on $(uci -q get system.@system[0].hostname) $(date '+%F %T %Z') =="

# --- system / core ---
. /etc/openwrt_release 2>/dev/null
res INFO "openwrt" "${DISTRIB_DESCRIPTION:-?} $(uname -m)"
[ "$(uci -q get openclash.config.enable)" = 1 ] && pidof clash >/dev/null && res PASS "openclash running" "pid $(pidof clash)" ||
    res FAIL "openclash running" "enable=$(uci -q get openclash.config.enable) pid=$(pidof clash)"
CORE=/etc/openclash/core/clash_meta
cv=$("$CORE" -v 2>/dev/null | head -1)
variant=$(uci -q get openclash.config.core_version)
if [ "$(uname -m)" = x86_64 ]; then
    if grep -qw avx2 /proc/cpuinfo; then avx=yes; else avx=no; fi
    case "$variant$cv" in
        *v3*) [ "$avx" = no ] && res FAIL "core variant" "v3 core on a CPU without AVX2 ($variant)" || res PASS "core variant" "$variant (avx2=$avx)" ;;
        *v2*) grep -qw sse4_2 /proc/cpuinfo && res PASS "core variant" "$variant (sse4_2=yes, avx2=$avx)" || res FAIL "core variant" "v2 core on a CPU without SSE4.2 ($variant)" ;;
        *) res PASS "core variant" "${variant:-?} (avx2=$avx) ${cv%% with*}" ;;
    esac
elif [ -z "$cv" ]; then
    res FAIL "core variant" "core does not run on $(uname -m) ($DISTRIB_ARCH, uci $variant): wrong architecture or broken binary"
else
    case "$variant" in
        *amd64*|*386*) res FAIL "core variant" "uci core_version=$variant on $DISTRIB_ARCH; OpenClash would download the wrong core" ;;
        *) res PASS "core variant" "$variant on $DISTRIB_ARCH ${cv%% with*}" ;;
    esac
fi
ovl=/overlay; [ -d "$ovl" ] || ovl=/
ofree=$(df -k "$ovl" 2>/dev/null | awk 'NR == 2 { print $4 }')
if [ -n "$ofree" ] && [ "$ofree" -lt "${OCK_MIN_FREE_KB:-20480}" ]; then
    res WARN "overlay space" "$((ofree / 1024))MB free on $ovl; core/rule updates and backups need room"
fi
ver=$(api /version)
[ -n "$ver" ] && res PASS "api" "$ver" || res FAIL "api" "no answer on 127.0.0.1:$PORT"
MIN_CORE=${OCK_MIN_CORE:-1.19.33}
cver=$(echo "$ver" | sed -n 's/.*"version":"\([^"]*\)".*/\1/p'); cver=${cver:-$(echo "$cv" | awk '{ print $3 }')}
case "$cver" in
    v[0-9]*) if [ "$(echo "${cver#v} $MIN_CORE" | awk '{ split($1, a, "."); split($2, b, "."); for (i = 1; i <= 3; i++) { if (a[i] + 0 != b[i] + 0) { print (a[i] + 0 < b[i] + 0); exit } } print 0 }')" = 1 ]
             then res WARN "core version" "$cver is older than $MIN_CORE (known fixes missing); run openclash-autoupdate"
             else res PASS "core version" "$cver (>= $MIN_CORE)"; fi ;;
    "") ;;
    *) res WARN "core version" "$cver is a pre-release build; openclash-autoupdate (CORE_CHANNEL=stable) replaces it" ;;
esac
for g in "$US_GROUP" "$AI_GROUP" "$NF_GROUP"; do
    fx=$(api "/proxies/$(urlenc "$g")" | jsonfilter -e '@.fixed' 2>/dev/null)
    [ -n "$fx" ] && res WARN "group pinned" "$g is fixed to $fx (manual pick; oc-healthcheck unpins it on the next soft failure)"
done

# --- generated config ---
CFG_SRC=$(uci -q get openclash.config.config_path)
RUN="/etc/openclash/${CFG_SRC##*/}"
if [ -f "$RUN" ] && command -v ruby >/dev/null; then
    RB=/tmp/oc-kira-verify.rb
    cat >"$RB" <<'EOF'
require "yaml"
c = YAML.load_file(ARGV[0]); us, ai, nf = ARGV[1], ARGV[2], ARGV[3]
d = c["dns"] || {}; r = c["rules"] || []; g = (c["proxy-groups"] || []).map { |x| [x["name"], x] }.to_h
out = ->(s, n, m) { puts [s, n, m].join("\t") }
plain = (d["nameserver"] || []).reject { |n| n.to_s =~ %r{^(https|tls|quic)://} }
out.(plain.empty? ? "PASS" : "FAIL", "dns.nameserver encrypted", (d["nameserver"] || []).join(" "))
dn = (d["default-nameserver"] || []).reject { |n| n.to_s =~ %r{^(https|tls|quic)://} }
out.(dn.empty? ? "PASS" : "WARN", "dns.default-nameserver", (d["default-nameserver"] || []).join(" "))
out.(c["ipv6"] == false && d["ipv6"] == false ? "PASS" : "WARN", "ipv6 off", "ipv6=#{c["ipv6"].inspect} dns.ipv6=#{d["ipv6"].inspect}")
out.((c["sniffer"] || {})["enable"] ? "PASS" : "WARN", "sniffer", (c["sniffer"] || {})["enable"].inspect)
out.(d["enhanced-mode"] == "fake-ip" ? "PASS" : "WARN", "dns mode", d["enhanced-mode"].to_s)
{ us => "url-test", ai => "fallback", nf => "url-test" }.each { |n, t|
   x = g[n]; out.(x && x["type"] == t ? "PASS" : "FAIL", "group #{t}", "#{n}: " + (x ? "#{x["proxies"].size} nodes" : "missing")) }
pinned = (File.readlines("/etc/openclash/custom/openclash_custom_rules.list") rescue []).map(&:strip).select { |l| l.start_with?("- ") }.map { |l| l[2..-1].strip }
ra = r.drop_while { |x| pinned.include?(x.to_s) }
out.(ra.first(4).all? { |x| x =~ /RULE-SET,(meta-ai-noncn|meta-openai|meta-anthropic|ai-extra)/ || x.include?(ai) } ? "PASS" : "FAIL", "AI rules first", ra.first.to_s + (r.size > ra.size ? " (after #{r.size - ra.size} pinned custom rules)" : ""))
out.(r.any? { |x| x.include?("AND,((NETWORK,UDP),(DST-PORT,443),(RULE-SET,meta-openai))") } ? "PASS" : "WARN", "AI QUIC reject", "")
%w[cnd-tencent cnd-douyin cnd-bilibili cnd-tracker].each { |s|
   out.(r.include?("RULE-SET,#{s},DIRECT") ? "PASS" : "WARN", "rule #{s}", "") }
out.(r.include?("GEOIP,CN,DIRECT,no-resolve") ? "PASS" : "WARN", "CN IP-literal catch", "")
out.(r.any? { |x| x.start_with?("DST-PORT,6881") } ? "PASS" : "WARN", "BT port rules", "")
out.(r.last.to_s.start_with?("MATCH,") ? "PASS" : "FAIL", "MATCH last", r.last.to_s)
ix = r.index { |x| x.include?("RULE-SET,meta-openai,") }; ic = r.index("RULE-SET,cnd-tencent,DIRECT")
out.(ix && ic && ix < ic ? "PASS" : "WARN", "order AI < CN", "#{ix.inspect} < #{ic.inspect}")
EOF
    ruby "$RB" "$RUN" "$US_GROUP" "$AI_GROUP" "$NF_GROUP" 2>&1 | while IFS="$(printf '\t')" read -r s n m; do printf '%-4s %-28s %s\n' "$s" "$n" "$m"; done
    NFAIL=$((NFAIL + $(ruby "$RB" "$RUN" "$US_GROUP" "$AI_GROUP" "$NF_GROUP" 2>/dev/null | grep -c '^FAIL')))
    rm -f "$RB"
else
    res FAIL "running config" "$RUN missing or no ruby"
fi

# --- UCI state ---
udp_on=0
for s in $(uci -q show openclash | sed -n "s/^openclash\.\(@dns_servers\[[0-9]*\]\)\.group='nameserver'$/\1/p"); do
    [ "$(uci -q get openclash.$s.type)" = udp ] && [ "$(uci -q get openclash.$s.enabled)" = 1 ] && udp_on=$((udp_on + 1))
done
[ "$udp_on" = 0 ] && res PASS "uci nameserver no plain UDP" "" || res WARN "uci nameserver no plain UDP" "$udp_on enabled UDP entries"
[ "$(uci -q get openclash.config.enable_meta_sniffer)" = 1 ] && res PASS "uci sniffer" "" || res WARN "uci sniffer" "enable_meta_sniffer!=1"
[ "$(uci -q get dhcp.@dnsmasq[0].filter_aaaa)" = 1 ] && res PASS "dnsmasq filter_aaaa" "" || res WARN "dnsmasq filter_aaaa" "AAAA answers reach clients"
case "$(uci -q get luci.main.lang)" in zh_cn|auto)
    if [ -f /www/luci-static/resources/luci.js ]; then
        [ -f /usr/lib/lua/luci/i18n/base.zh-cn.lmo ] && res PASS "LuCI zh-cn" "" ||
            res WARN "LuCI zh-cn" "luci.main.lang=$(uci -q get luci.main.lang) but luci-i18n-base-zh-cn missing: menus show English (apply.sh installs it)"
    fi ;;
esac
for o in china_ip_route enable_respect_rules stream_auto_select; do
    val=$(uci -q get openclash.config.$o); [ "${val:-0}" = 0 ] || res WARN "uci $o" "=$val (expected off)"
done

# --- DNS real answers through the nameserver path ---
for d in baidu.com www.xiaohongshu.com; do
    a=$(api "/dns/query?name=$d&type=A" | grep -o '"data":"[0-9.]*"' | head -1 | cut -d'"' -f4)
    case "$a" in 198.18.*|"") res FAIL "dns real answer $d" "${a:-none}" ;; *) res PASS "dns real answer $d" "$a" ;; esac
done
CN_IP=$(api "/dns/query?name=baidu.com&type=A" | grep -o '"data":"[0-9.]*"' | head -1 | cut -d'"' -f4)

# --- live traffic (router self traffic goes through the core when router_self_proxy=1) ---
if [ "$TRAFFIC" = 1 ]; then
    [ "$(uci -q get openclash.config.router_self_proxy)" = 1 ] || res WARN "router_self_proxy" "off: router traffic is not proxied, results below are not meaningful"
    L=/tmp/oc-kira-verify.log
    curl -s -N -m 16 -H "Authorization: Bearer $SECRET" "http://127.0.0.1:$PORT/logs?level=info" >"$L" 2>/dev/null &
    sleep 1
    for u in https://www.xiaohongshu.com/ https://www.douyin.com/ https://www.bilibili.com/ https://res.wx.qq.com/ \
             "https://$CN_IP/" http://tracker.opentrackr.org:1337/announce http://1.1.1.1:6881/; do
        (curl -sk -m 6 -o /dev/null "$u" &)
    done
    # 80018499 is a Netflix original, 70143836 (Breaking Bad) a licensed title: 200 for both = full catalog,
    # 404 for the licensed one = originals only; a single reset/timeout is retried once
    nf_get() { curl -sL -m 12 -o /dev/null -w '%{http_code} %{url_effective}' "https://www.netflix.com/title/$1"; }
    nfo=$(nf_get 80018499); case "$nfo" in 000*) sleep 3; nfo=$(nf_get 80018499) ;; esac
    nfl=$(nf_get 70143836)
    ailoc=$(curl -s -m 10 https://chatgpt.com/cdn-cgi/trace | sed -n 's/^loc=//p')
    ipme=$(curl -s -m 10 https://ip.me)
    ipcc=$(curl -s -m 10 https://ipinfo.io/country)
    sleep 8
    case "$nfo" in
        000*) res WARN "netflix region" "no response from www.netflix.com twice (node reset/timeout; check it plays on a client)" ;;
        "200 "*"/$NF_REGION"*)
            case "$nfl" in
                "200 "*) res PASS "netflix region" "$NF_REGION full catalog (${nfo#* })" ;;
                "404 "*) res WARN "netflix region" "$NF_REGION originals only: licensed titles 404 on this node" ;;
                *) res WARN "netflix region" "$NF_REGION originals ok, licensed title check inconclusive (${nfl:-none})" ;;
            esac ;;
        "404 "*) res FAIL "netflix region" "originals 404: node not unlocked for Netflix" ;;
        *) res FAIL "netflix region" "${nfo:-none} (want /$NF_REGION)" ;;
    esac
    [ "$ailoc" = "$CC" ] && res PASS "AI trace loc" "$ailoc" || res FAIL "AI trace loc" "${ailoc:-none}"
    [ "$ipcc" = "$CC" ] && res PASS "exit country" "ip.me=$ipme ipinfo=$ipcc" || res FAIL "exit country" "ip.me=$ipme ipinfo=$ipcc"
    # payload forms: "src --> host:port match RULE using TARGET[node]" and "dial TARGET (match RULE) src --> host:port error: ..."
    # ("-->" arrives JSON-escaped as "--\u003e")
    for pair in "www.xiaohongshu.com:443|DIRECT" "www.douyin.com:443|DIRECT" "www.bilibili.com:443|DIRECT" "res.wx.qq.com:443|DIRECT" \
                "$CN_IP:443|DIRECT" "tracker.opentrackr.org:1337|DIRECT" "1.1.1.1:6881|DIRECT" "chatgpt.com:443|$AI_GROUP"; do
        h=${pair%%|*} want=${pair#*|}
        got=$(grep -F -- "e $h" "$L" | sed -n 's/.*"payload":"\([^"]*\)".*/\1/p' | sed 's/--\\u003e/-->/' | head -1)
        case "$got" in
            *"using $want"*|*"dial $want "*|*"[$want]"*) res PASS "route $h" "$(echo "$got" | grep -o '\(match\|dial\) .*' | cut -c1-90)" ;;
            "")
                hn=${h%:*}; ip=$hn
                case "$hn" in *[!0-9.]*) ip=$(nslookup "$hn" 127.0.0.1 2>/dev/null | awk '/^Address/ && $NF !~ /:/ { a = $NF } END { print a }') ;; esac
                if [ "$want" = DIRECT ] && [ "$(uci -q get openclash.config.china_ip_route)" = 1 ] && [ -n "$ip" ] &&
                    nft get element inet fw4 china_ip_route "{ $ip }" >/dev/null 2>&1; then
                    res PASS "route $h" "DIRECT by firewall bypass ($ip in china_ip_route, never reaches the core)"
                else res WARN "route $h" "no log line (connection too short or log level)"; fi ;;
            *) res FAIL "route $h" "$got (want $want)" ;;
        esac
    done
    rm -f "$L"
fi

# --- maintenance ---
if [ -x /usr/bin/oc-healthcheck ]; then
    hc=$(/usr/bin/oc-healthcheck --check 2>&1); [ $? = 0 ] && res PASS "oc-healthcheck --check" "$hc" || res FAIL "oc-healthcheck --check" "$hc"
else
    res WARN "oc-healthcheck" "not installed"
fi
for c in "/usr/bin/openclash-autoupdate" "/usr/bin/oc-healthcheck --cron" "/usr/bin/oc-geo-update" "/usr/bin/oc-weekly-reboot"; do
    l=$(grep -F "$c" /etc/crontabs/root 2>/dev/null | head -1)
    if [ -n "$l" ]; then res PASS "cron ${c##*/}" "$l"
    elif [ "${c##*/}" = oc-weekly-reboot ] && o=$(cat /etc/crontabs/root /tmp/gl_crontabs/crontabs.d/* 2>/dev/null | grep -vE '^[[:space:]]*#' | grep -w reboot | head -1) && [ -n "$o" ]; then
        res INFO "cron reboot" "site reboot job kept: $o"
    else res WARN "cron ${c##*/}" "absent"; fi
done
[ -x /etc/init.d/oc-postboot ] && /etc/init.d/oc-postboot enabled && res PASS "oc-postboot enabled" "" || res WARN "oc-postboot enabled" "no"
if [ -x /etc/init.d/oc-ai-guard ] && /etc/init.d/oc-ai-guard enabled && pgrep -f "oc-healthcheck --guard" >/dev/null; then
    res PASS "AI fail-closed guard" "running"
else res WARN "AI fail-closed guard" "not installed/enabled/running"; fi
blk=$(ls /tmp/dnsmasq*.d/oc-ai-block.conf 2>/dev/null | head -1)
if [ -n "$blk" ]; then
    pidof clash >/dev/null && [ -n "$ver" ] && res FAIL "AI block lifted" "$blk present while the core is healthy" ||
        res WARN "AI block lifted" "$blk present (core down: fail-closed active)"
else res PASS "AI block lifted" "no block file"; fi
# an interrupted subscription update (openclash.sh "reload revert" without its "restore") leaves these off
if pidof clash >/dev/null && [ "$(uci -q get openclash.config.enable)" = 1 ]; then
    tk=""; dp=$(uci -q get openclash.config.dns_port)
    { nft list ruleset 2>/dev/null | grep -q 'jump openclash' ||
        { iptables -t nat -S 2>/dev/null; iptables -t mangle -S 2>/dev/null; } | grep -q -- '-j openclash'; } || tk="$tk firewall"
    [ "$(uci -q get openclash.config.enable_redirect_dns)" = 1 ] &&
        ! grep -qs "^server=127.0.0.1#${dp:-7874}\$" /var/etc/dnsmasq.conf.* && tk="$tk dnsmasq"
    for p in $(pgrep -f openclash_watchdog); do grep -qs '^State:[[:space:]]*T' "/proc/$p/status" && tk="$tk watchdog-stopped"; done
    if [ -z "$tk" ]; then res PASS "OpenClash takeover" "firewall, dnsmasq, watchdog"
    elif pgrep -f /usr/share/openclash/openclash.sh >/dev/null; then res WARN "OpenClash takeover" "missing:$tk (subscription update running)"
    else res FAIL "OpenClash takeover" "missing:$tk: half torn down, run oc-healthcheck --heal"; fi
fi
[ -x /usr/bin/oc-healthcheck ] && { [ -x /usr/bin/oc-sub-update ] && res PASS "oc-sub-update" "installed" ||
    res WARN "oc-sub-update" "not installed: update subscriptions only from LuCI or a detached job"; }
grep -q "BOOT RESULT" /root/oc-healthcheck.log 2>/dev/null && res INFO "last boot check" "$(grep "BOOT RESULT" /root/oc-healthcheck.log | tail -1 | cut -c1-120)"
for s in homeproxy nikki sing-box mosdns passwall passwall2 shadowsocksr v2raya; do
    [ -x /etc/init.d/$s ] && /etc/init.d/$s enabled && res WARN "conflicting service" "$s autostart enabled$(ps w | grep -v grep | grep -qE "/(tmp|var)/etc/$s/" && echo ' (running, left for the user)')"
done
echo "== $NFAIL FAIL, $NWARN WARN =="
[ "$NFAIL" = 0 ]
