// Clash Verge Rev (Mihomo) 精简版全局扩展脚本：仅保留「Claude / Anthropic 单节点锁死 + 防泄露」
// 适合只需要稳定使用 Claude 网页 / API / Claude Code，不需要 Steam/CS2 等扩展规则的用户。

var CLAUDE_PIN_NODE = "YOUR_TOKYO_NODE"; // 替换为你的单一固定物理节点名

function main(config, profileName) {
  // 1. 禁用 IPv6 防止出口漂移/泄露
  config.ipv6 = false;
  if (!Array.isArray(config.rules)) {
    config.rules = [];
  }

  // 2. 规范化订阅自带的 GEOIP,CN,DIRECT，补齐 no-resolve
  for (var g = 0; g < config.rules.length; g++) {
    if (/^GEOIP,\s*CN,\s*DIRECT$/i.test(String(config.rules[g]).trim())) {
      config.rules[g] = "GEOIP,CN,DIRECT,no-resolve";
    }
  }

  // 3. 优先匹配固定物理节点，找不到时回退到首个 select 组
  var target = null;
  if (Array.isArray(config.proxies)) {
    for (var i = 0; i < config.proxies.length; i++) {
      if (config.proxies[i] && config.proxies[i].name === CLAUDE_PIN_NODE) {
        target = CLAUDE_PIN_NODE;
        break;
      }
    }
  }
  if (!target && Array.isArray(config["proxy-groups"])) {
    for (var j = 0; j < config["proxy-groups"].length; j++) {
      var grp = config["proxy-groups"][j];
      if (grp && grp.type === "select" && grp.name) {
        target = grp.name;
        break;
      }
    }
  }

  // 4. 置顶注入 Claude / Anthropic 核心域名与 DoH 路由规则
  if (target) {
    var pinRules = [
      "DOMAIN-SUFFIX,anthropic.com," + target,
      "DOMAIN-SUFFIX,claude.ai," + target,
      "DOMAIN-SUFFIX,claude.com," + target,
      "DOMAIN-SUFFIX,claudeusercontent.com," + target,
      "DOMAIN-SUFFIX,clau.de," + target,
      "DOMAIN-SUFFIX,anthropic.statuspage.io," + target,
      "DOMAIN-SUFFIX,servd-anthropic-website.b-cdn.net," + target,
      "DOMAIN-SUFFIX,statsigapi.net," + target,
      "DOMAIN,o1158394.ingest.sentry.io," + target,
      "DOMAIN,challenges.cloudflare.com," + target,
      "IP-CIDR,1.1.1.1/32," + target + ",no-resolve",
      "IP-CIDR,8.8.8.8/32," + target + ",no-resolve",
      "IP-CIDR,223.5.5.5/32,DIRECT,no-resolve",
      "IP-CIDR,119.29.29.29/32,DIRECT,no-resolve"
    ];

    var existing = {};
    for (var k = 0; k < config.rules.length; k++) {
      existing[String(config.rules[k]).trim().toUpperCase()] = true;
    }
    var toPrepend = pinRules.filter(function (r) {
      return !existing[r.toUpperCase()];
    });
    config.rules = toPrepend.concat(config.rules);
  }

  // 5. DNS 防泄露 + 清除 WebRTC STUN 绕过
  if (!config.dns || typeof config.dns !== "object") {
    config.dns = {};
  }
  var cnDns = ["223.5.5.5", "119.29.29.29"];
  config.dns.enable = true;
  config.dns.ipv6 = false;
  config.dns["enhanced-mode"] = "fake-ip";
  config.dns["fake-ip-range"] = "198.18.0.1/16";
  delete config.dns["fake-ip-range6"];
  config.dns["respect-rules"] = true;
  config.dns["default-nameserver"] = cnDns.slice();
  config.dns["proxy-server-nameserver"] = cnDns.slice();
  config.dns["direct-nameserver"] = cnDns.slice();
  config.dns.nameserver = [
    "https://1.1.1.1/dns-query",
    "https://8.8.8.8/dns-query"
  ];
  config.dns.fallback = [];

  if (!Array.isArray(config.dns["fake-ip-filter"])) {
    config.dns["fake-ip-filter"] = [];
  }
  config.dns["fake-ip-filter"] = config.dns["fake-ip-filter"].filter(function (item) {
    return String(item).trim().toLowerCase().indexOf("+.stun.") !== 0;
  });

  if (!config.dns["nameserver-policy"] || typeof config.dns["nameserver-policy"] !== "object") {
    config.dns["nameserver-policy"] = {};
  }
  config.dns["nameserver-policy"]["geosite:cn"] = cnDns.slice();
  config.dns["nameserver-policy"]["geosite:private"] = cnDns.slice();
  config.dns["nameserver-policy"]["+.cn"] = cnDns.slice();

  return config;
}
