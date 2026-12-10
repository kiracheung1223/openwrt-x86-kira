#!/bin/sh
# OpenClash custom overwrite (installed as /etc/openclash/custom/openclash_custom_overwrite.sh).
# Called by /etc/init.d/openclash with the generated config path as $1, after OpenClash's own edits,
# on every start and subscription update. All site-specific values live in oc-kira.conf.
. /usr/share/openclash/log.sh 2>/dev/null

LOG_TIP "Start Running Custom Overwrite Scripts..." 2>/dev/null
LOGTIME=$(echo $(date "+%Y-%m-%d %H:%M:%S"))
LOG_FILE="/tmp/openclash.log"
CONFIG_FILE="$1"

CONF=${OCK_CONF:-/etc/openclash/custom/oc-kira.conf}
[ -f "$CONF" ] && . "$CONF"
for k in $(set | sed -n "s/^\(OCK_[A-Z0-9_]*\)=.*/\1/p"); do export "$k"; done

# the site's previous overwrite, preserved by apply.sh; runs first so the AI rules below still end up on top
LOCAL_OW=/etc/openclash/custom/openclash_custom_overwrite.local.sh
if [ -f "$LOCAL_OW" ]; then
   sh "$LOCAL_OW" "$CONFIG_FILE" >> $LOG_FILE 2>&1 || echo "$LOGTIME [error] $LOCAL_OW failed (rc=$?)" >> $LOG_FILE
fi

# Groups: US url-test (default exit), AI fallback (US, ordered), Netflix HK url-test.
# Rules: AI first (QUIC rejected), then CN apps / BT-PT DIRECT, CN IP literals DIRECT, geosite cn before the final GEOIP/MATCH.
# DNS: encrypted only (the upstream may hijack UDP/53), CN DoH for CN sets, AI resolved through the AI group; IPv6 off.
ruby -ryaml -rYAML -I "/usr/share/openclash" -E UTF-8 -e '
cfg = ARGV[0]; logtime = ARGV[1]
def env(k, d) x = ENV[k].to_s; x.empty? ? d : x end
def on?(k, d = "1") env(k, d) == "1" end
def rx(k, d) Regexp.new(env(k, d), Regexp::IGNORECASE) end
begin
   v = YAML.load_file(cfg)
   notes = []
   junk = rx("OCK_EXCLUDE_RE", "套餐|订阅|到期|重置|剩余|流量|官网|过期|expire|traffic")
   names = (v["proxies"] || []).map { |p| p["name"].to_s }.reject { |n| n =~ junk }
   groups = (v["proxy-groups"] ||= [])
   rules = (v["rules"] ||= [])
   rp = (v["rule-providers"] ||= {})
   dns = (v["dns"] ||= {})
   pol = (dns["nameserver-policy"] ||= {})
   cn_doh = env("OCK_CN_DOH", "https://doh.pub/dns-query https://dns.alidns.com/dns-query").split
   meta = env("OCK_META_URL", "https://testingcf.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@meta/geo/geosite/")
   add_rp = lambda { |k, f| rp[k] = { "type" => "http", "behavior" => "domain", "format" => "mrs", "url" => meta + f + ".mrs",
      "path" => "./rule_provider/" + k + ".mrs", "interval" => 86400, "proxy" => "DIRECT" } }

   if on?("OCK_DNS")
      dns["default-nameserver"] = env("OCK_BOOT_DOH", "https://223.5.5.5/dns-query https://1.12.12.12/dns-query").split
      dns["nameserver"] = cn_doh.dup
      env("OCK_DIRECT_DOMAINS", "xiaohongshu.com xhscdn.com xhscdn.net xhslink.com xiaohongshu.net xhs.cn fengkongcloud.com").split.each { |d|
         pol["+." + d] = cn_doh.dup }
      notes << "DoH"
   end

   nf_name = env("OCK_NF_GROUP", "🇭🇰 奈飞香港优选")
   nf_match = rx("OCK_NF_MATCH", "奈飞|Netflix")
   if on?("OCK_NF")
      hk = names.select { |n| n =~ rx("OCK_HK_RE", "香港|🇭🇰|\\bHK\\b|Hong ?Kong") }
      nf = groups.find { |g| g["name"].to_s =~ nf_match && g["name"] != nf_name }
      if nf && !hk.empty?
         groups.reject! { |g| g["name"] == nf_name }
         groups.insert(groups.index(nf) + 1, { "name" => nf_name, "type" => "url-test", "proxies" => hk,
            "url" => env("OCK_NF_URL", "https://www.netflix.com/title/80018499"), "interval" => env("OCK_NF_INTERVAL", "180").to_i,
            "tolerance" => env("OCK_NF_TOLERANCE", "80").to_i, "lazy" => false })
         nf["proxies"] = [nf_name] + (nf["proxies"] || []).reject { |x| x == nf_name }
         notes << "Netflix HK(" + hk.size.to_s + ")"
      else
         puts logtime + " [warning] custom overwrite: Netflix HK skipped (group=" + (nf ? nf["name"] : "none") + ", hk=" + hk.size.to_s + ")"
      end
   end

   us_name = env("OCK_US_GROUP", "🇺🇸 美国自动")
   ai_name = env("OCK_AI_GROUP", "🤖 AI 美国")
   us = names.select { |n| n =~ rx("OCK_US_RE", "美国|🇺🇸|🇺🇲|\\bUS\\b|\\bUSA\\b|United ?States") }
   if on?("OCK_US") && !us.empty?
      groups.reject! { |g| [us_name, ai_name].include?(g["name"]) }
      # fallback sticks to the first healthy node: order by exit quality (non-hosting ASN first), unknown nodes last
      order = env("OCK_AI_ORDER", "").split(",").map(&:strip).reject(&:empty?)
      ai_nodes = us.each_with_index.sort_by { |n, i| [order.index { |k| n.include?(k) } || order.size, i] }.map(&:first)
      if on?("OCK_AI")
         groups.unshift({ "name" => ai_name, "type" => "fallback", "proxies" => ai_nodes, "url" => env("OCK_AI_URL", "https://api.openai.com/v1/models"),
            "expected-status" => env("OCK_AI_EXPECT", "401"), "interval" => env("OCK_AI_INTERVAL", "300").to_i, "timeout" => env("OCK_AI_TIMEOUT", "4000").to_i, "lazy" => false, "max-failed-times" => 3 })
      end
      groups.unshift({ "name" => us_name, "type" => "url-test", "proxies" => us.dup, "url" => "https://www.gstatic.com/generate_204",
         "expected-status" => "204", "interval" => env("OCK_US_INTERVAL", "180").to_i, "tolerance" => env("OCK_US_TOLERANCE", "100").to_i,
         "timeout" => env("OCK_US_TIMEOUT", "3000").to_i, "lazy" => false, "max-failed-times" => 3 })
      main_re = rx("OCK_MAIN_RE", "节点选择|^Proxy$|^PROXY$")
      main = groups.find { |g| g["name"].to_s =~ main_re }
      ai_grp_re = rx("OCK_AI_GROUP_RE", "ChatGPT|Claude|Gemini|Copilot|OpenAI|AI")
      groups.each { |g|
         next if g["type"] != "select" || g["name"].to_s =~ nf_match || g["name"] == nf_name
         pr = (g["proxies"] ||= [])
         next unless g["name"].to_s =~ main_re || (main && pr.first == main["name"])
         target = (on?("OCK_AI") && g["name"].to_s =~ ai_grp_re) ? ai_name : us_name
         g["proxies"] = [target] + pr.reject { |x| x == target }
      }
      notes << "US auto(" + us.size.to_s + ")"
      if on?("OCK_AI")
         sets = %w[meta-ai-noncn meta-openai meta-anthropic ai-extra]
         { "meta-ai-noncn" => "category-ai-!cn", "meta-openai" => "openai", "meta-anthropic" => "anthropic" }.each { |k, f| add_rp.call(k, f) }
         rp["ai-extra"] = { "type" => "inline", "behavior" => "domain", "payload" => env("OCK_AI_DOMAINS",
            "openai.com chatgpt.com oaistatic.com oaiusercontent.com anthropic.com claude.ai claudeusercontent.com " \
            "aistudio.google.com generativelanguage.googleapis.com bard.google.com gemini.google.com makersuite.google.com " \
            "copilot.microsoft.com bing.com perplexity.ai x.ai grok.com cursor.com cursor.sh cursorapi.com " \
            "githubcopilot.com copilot-proxy.githubusercontent.com midjourney.com poe.com huggingface.co hf.co").split.map { |d| "+." + d } }
         # QUIC is rejected so clients fall back to TCP through the proxy
         ai_rules = (on?("OCK_AI_QUIC_BLOCK") ? sets.map { |s| "AND,((NETWORK,UDP),(DST-PORT,443),(RULE-SET," + s + ")),REJECT" } : []) +
            sets.map { |s| "RULE-SET," + s + "," + ai_name }
         rules.reject! { |r| r.to_s.end_with?("," + ai_name) || sets.any? { |s| r.to_s.include?("RULE-SET," + s + ")") } }
         rules.unshift(*ai_rules)
         # rules the site pinned to a node or group in openclash_custom_rules.list stay above the AI rules
         pinned = (File.readlines("/etc/openclash/custom/openclash_custom_rules.list") rescue []).map { |l| l.strip }
            .select { |l| l.start_with?("- ") }.map { |l| l[2..-1].strip }
            .select { |l| l.count(",") >= 2 && l !~ /,(DIRECT|REJECT[-A-Z]*)(,no-resolve)?$/ }
         keep = rules.select { |r| pinned.include?(r.to_s) }
         unless keep.empty?
            rules.reject! { |r| keep.include?(r) }
            rules.unshift(*keep)
            notes << keep.size.to_s + " pinned custom rules kept above AI"
         end
         pol["rule-set:" + sets.join(",")] = env("OCK_AI_DOH", "https://1.1.1.1/dns-query https://8.8.8.8/dns-query").split.map { |u| u + "#" + ai_name }
         notes << "AI fallback(" + ai_nodes.first.to_s + " first)"
      end
   elsif on?("OCK_US")
      puts logtime + " [warning] custom overwrite: US/AI skipped, no node matched OCK_US_RE"
   end

   if on?("OCK_CN_APPS") || on?("OCK_P2P")
      cn_sets = on?("OCK_CN_APPS") ? { "cnd-tencent" => "tencent", "cnd-douyin" => "douyin", "cnd-bilibili" => "bilibili",
         "cnd-biliintl" => "biliintl", "cnd-xunlei" => "xunlei", "cnd-cn" => "cn" } : {}
      p2p_sets = on?("OCK_P2P") ? { "cnd-tracker" => "category-public-tracker", "cnd-pt" => "category-pt" } : {}
      p2p_sets["cnd-xunlei"] = "xunlei" if on?("OCK_P2P")
      cn_sets.merge(p2p_sets).each { |k, f| add_rp.call(k, f) }
      # the MetaCubeX bytedance list includes TikTok and other non-CN services, so ByteDance CDNs are listed explicitly
      extra = []
      extra += %w[weixin.qq.com wechat.com weixinbridge.com wechatlegal.net servicewechat.com wechatpay.com tenpay.com qpic.cn qlogo.cn
         gtimg.cn gtimg.com idqqimg.com douyin.com amemv.com snssdk.com douyinpic.com douyinvod.com douyincdn.com douyinstatic.com
         iesdouyin.com zjcdn.com bytecdn.cn byteimg.com bytedance.com bytegoofy.com bytedns.net bytetcdn.com ibytedtos.com pstatp.com
         toutiao.com ixigua.com volces.com volccdn.com ecombdimg.com yhgfb-cn-static.com bilibili.com hdslb.com hdslb.net bilivideo.com
         bilivideo.cn biliapi.com biliapi.net bilicdn1.com bilicdn2.com biliimg.com b23.tv] if on?("OCK_CN_APPS")
      extra += %w[xunlei.com sandai.net xlbtcdn.com xycdn.com thundercdn.com p2cdn.com 00cdn.com 88cdn.com kanimg.com
         bittorrent.com utorrent.com transmissionbt.com libtorrent.org] if on?("OCK_P2P")
      rp["cnd-extra"] = { "type" => "inline", "behavior" => "domain", "payload" => extra.map { |d| "+." + d } }

      # subscription ad/purification REJECTs for these domains stay above the DIRECT rules;
      # its plain REJECTs of public BT trackers are not kept above, so trackers go DIRECT (never via the provider)
      app_re = /(qq\.com|gtimg|qpic|qlogo|weixin|wechat|tenpay|douyin|amemv|snssdk|pstatp|byte|toutiao|ixigua|zjcdn|bilibili|hdslb|bilivideo|biliapi|xunlei|sandai|tracker)/i
      hoist = rules.select { |r| f = r.to_s.split(","); f.size >= 3 && f[0] =~ /^DOMAIN/ && f[1] =~ app_re && f[2] =~ /广告|净化|拦截|REJECT/ &&
         !(f[2] =~ /^REJECT/ && f[1] =~ /tracker/i) }
      bili = groups.find { |g| g["name"].to_s =~ rx("OCK_BILI_GROUP_RE", "哔哩哔哩|bilibili") }
      bt_ports = env("OCK_BT_PORTS", "6881-6999 51413").split
      new_rules = hoist.dup
      if on?("OCK_CN_APPS")
         new_rules << "RULE-SET,cnd-biliintl," + bili["name"] if bili
         new_rules += %w[cnd-tencent cnd-douyin cnd-bilibili].map { |s| "RULE-SET," + s + ",DIRECT" }
      end
      new_rules += ["RULE-SET,cnd-xunlei,DIRECT", "RULE-SET,cnd-extra,DIRECT"]
      if on?("OCK_P2P")
         new_rules += ["RULE-SET,cnd-tracker,DIRECT", "RULE-SET,cnd-pt,DIRECT", "DOMAIN-REGEX,^(open)?tracker[0-9-]*\\.,DIRECT"]
      end
      if on?("OCK_CN_APPS")
         new_rules += ["DOMAIN-SUFFIX,v.douyin.com,DIRECT", "DOMAIN-REGEX,^upos-.*akam(ai)?\\.akamaized\\.net$,DIRECT"]
      end
      if on?("OCK_P2P")
         new_rules += (bt_ports + env("OCK_TRACKER_PORTS", "6969 1337 2710").split).map { |p| "DST-PORT," + p + ",DIRECT" }
         # DHT/uTP leave from the client listen port; only UDP and never web ports, so ephemeral-port collisions stay proxied
         new_rules += bt_ports.map { |p| "AND,((NETWORK,UDP),(SRC-PORT," + p + "),(NOT,((DST-PORT,80/443)))),DIRECT" }
      end
      if on?("OCK_CN_APPS")
         new_rules += env("OCK_CN_IP_CIDR", "203.205.128.0/17").split.map { |c| "IP-CIDR," + c + ",DIRECT,no-resolve" }
         new_rules << "GEOIP,CN,DIRECT,no-resolve"
      end
      rules.reject! { |r| hoist.include?(r) || r.to_s.include?("RULE-SET,cnd-") || new_rules.include?(r) }
      at = (rules.rindex { |r| r.to_s.include?(ai_name) } || -1) + 1
      rules.insert(at, *new_rules)
      if on?("OCK_CN_APPS")
         geo = rules.index { |r| r.to_s.start_with?("GEOIP,CN,") && !r.to_s.end_with?("no-resolve") } ||
            rules.index { |r| r.to_s.start_with?("MATCH,") } || rules.size
         rules.insert(geo, "RULE-SET,cnd-cn,DIRECT")
      end
      cn_dns = %w[cnd-tencent cnd-douyin cnd-bilibili cnd-xunlei cnd-extra cnd-cn].select { |s| rp.key?(s) }
      pol["rule-set:" + cn_dns.join(",")] = cn_doh.dup unless cn_dns.empty?
      notes << new_rules.size.to_s + " CN/P2P rules (" + hoist.size.to_s + " ad rules kept above)"
   end

   if on?("OCK_SNIFFER") && !(v["sniffer"].is_a?(Hash) && v["sniffer"]["enable"])
      v["sniffer"] = { "enable" => true, "override-destination" => false,
         "sniff" => { "QUIC" => { "ports" => [443] }, "TLS" => { "ports" => [443, 8443] }, "HTTP" => { "ports" => [80, "8080-8880"], "override-destination" => false } },
         "force-domain" => ["+.netflix.com", "+.nflxvideo.net", "+.amazonaws.com", "+.media.dssott.com"],
         "skip-domain" => ["Mijia Cloud", "dlg.io.mi.com", "+.oray.com", "+.sunlogin.net", "+.push.apple.com"] }
      notes << "sniffer"
   end
   if on?("OCK_IPV6_OFF")
      v["ipv6"] = false
      dns["ipv6"] = false
   end
   YAML.dump(v, cfg)
   puts logtime + " [info] custom overwrite (oc-kira): " + notes.join(", ")
rescue Exception => e
   puts logtime + " [error] custom overwrite (oc-kira) failed: " + e.message
end' "$CONFIG_FILE" "$LOGTIME" >> $LOG_FILE 2>&1

exit 0
