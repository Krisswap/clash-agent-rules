// Clash Verge Rev (Mihomo) 全局扩展脚本 — 脱敏发布版
// 功能：
//   1. 强制关闭 IPv6 出口与开启进程识别，规范化 GEOIP,CN,DIRECT,no-resolve
//   2. 将 Claude / Anthropic 全家桶锁死在单一固定物理节点（绕过自动测速/切换组）
//   3. 可选：Steam Web 代理 + CS2 / Steam / 5E / 完美世界国内进程与下载直连
//   4. 可选：局域网 / 腾讯会议进程 / 国内常用站点直连
//   5. DNS 防泄露（海外 DoH 经固定节点 + 国内/游戏域名 nameserver-policy 走国内 DNS + 移除 STUN 绕过）
//
// 使用前请将下方 OPTIONS.claudePinNode 替换为你订阅中真实存在的固定节点名称。

var OPTIONS = {
  // 必填：固定用于 Claude / Anthropic 的单一物理节点名（不要填自动测速组）
  claudePinNode: "YOUR_TOKYO_NODE",

  // 是否启用 Steam 商店代理 + CS2 / 5E / 完美世界国内直连规则
  enableSteamCs2Rules: true,

  // 是否启用国内常用服务与腾讯会议进程直连规则
  enableCnDirectRules: true,

  // 国内直连 DNS 与海外 DoH（海外 DoH 会绑定走固定节点）
  cnDns: ["223.5.5.5", "119.29.29.29"],
  proxyDoh: [
    "https://1.1.1.1/dns-query",
    "https://8.8.8.8/dns-query"
  ]
};

function main(config, profileName) {
  // 0. 强制禁用 Mihomo IPv6 出口与开启进程识别（防止 IPv6 漂移/泄露，同时支持进程分流）
  config.ipv6 = false;
  config["find-process-mode"] = "always";

  if (!Array.isArray(config.rules)) {
    config.rules = [];
  }

  // 规范化订阅自带的 GEOIP,CN,DIRECT：强制补上 no-resolve，避免海外域名触发本地国内 DNS 解析泄露
  for (var g = 0; g < config.rules.length; g++) {
    var gRaw = String(config.rules[g]).trim();
    if (/^GEOIP,\s*CN,\s*DIRECT$/i.test(gRaw)) {
      config.rules[g] = "GEOIP,CN,DIRECT,no-resolve";
    }
  }

  // 自动识别当前订阅的默认代理组名（如 节点选择 / Proxy），用于常规代理规则
  var proxyGroup = null;
  for (var m = 0; m < config.rules.length; m++) {
    var ruleStr = String(config.rules[m]).trim();
    if (ruleStr.toUpperCase().indexOf("MATCH,") === 0) {
      var parts = ruleStr.split(",");
      if (parts.length >= 2 && parts[1].trim() && parts[1].trim().toUpperCase() !== "DIRECT") {
        proxyGroup = parts[1].trim();
      }
      break;
    }
  }
  if (!proxyGroup && Array.isArray(config["proxy-groups"]) && config["proxy-groups"].length > 0) {
    proxyGroup = config["proxy-groups"][0].name;
  }

  // 00. 锁定 Claude / Anthropic 相关域名到单一固定节点（优先直接锁死物理节点，绕过自动切换/测速组）
  var claudeTarget = null;
  var pinName = OPTIONS.claudePinNode;
  if (pinName && Array.isArray(config.proxies)) {
    for (var px = 0; px < config.proxies.length; px++) {
      if (config.proxies[px] && config.proxies[px].name === pinName) {
        claudeTarget = pinName;
        break;
      }
    }
  }
  // 若当前订阅中找不到指定物理节点，则安全回退到第一个手动 select 代理组或默认代理组
  if (!claudeTarget && Array.isArray(config["proxy-groups"])) {
    for (var pg = 0; pg < config["proxy-groups"].length; pg++) {
      var grp = config["proxy-groups"][pg];
      if (grp && grp.type === "select" && grp.name) {
        claudeTarget = grp.name;
        break;
      }
    }
  }
  if (!claudeTarget) {
    claudeTarget = proxyGroup;
  }

  var claudePinRules = [];
  if (claudeTarget) {
    claudePinRules = [
      // Anthropic / Claude 网页登录、API、Claude Code 与认证/风控核心域名锁死单一固定节点
      "DOMAIN-SUFFIX,anthropic.com," + claudeTarget,
      "DOMAIN-SUFFIX,claude.ai," + claudeTarget,
      "DOMAIN-SUFFIX,claude.com," + claudeTarget,
      "DOMAIN-SUFFIX,claudeusercontent.com," + claudeTarget,
      "DOMAIN-SUFFIX,clau.de," + claudeTarget,
      "DOMAIN-SUFFIX,anthropic.statuspage.io," + claudeTarget,
      "DOMAIN-SUFFIX,servd-anthropic-website.b-cdn.net," + claudeTarget,
      "DOMAIN-SUFFIX,statsigapi.net," + claudeTarget,
      "DOMAIN,o1158394.ingest.sentry.io," + claudeTarget,
      "DOMAIN,challenges.cloudflare.com," + claudeTarget,
      // 海外 DoH 服务器强制走同一固定节点，国内 DNS 强制直连，彻底杜绝 DNS 泄露与回环
      "IP-CIDR,1.1.1.1/32," + claudeTarget + ",no-resolve",
      "IP-CIDR,8.8.8.8/32," + claudeTarget + ",no-resolve",
      "IP-CIDR,223.5.5.5/32,DIRECT,no-resolve",
      "IP-CIDR,119.29.29.29/32,DIRECT,no-resolve"
    ];
  }

  // 0A. 被国内宽带 SNI 阻断的 Steam Web API / 商店 / 社区（置于进程直连之前）
  var steamWebProxyRules = [];
  if (OPTIONS.enableSteamCs2Rules && proxyGroup) {
    steamWebProxyRules = [
      "DOMAIN,api.steampowered.com," + proxyGroup,
      "DOMAIN-SUFFIX,store.steampowered.com," + proxyGroup,
      "DOMAIN-SUFFIX,steamcommunity.com," + proxyGroup,
      "DOMAIN-SUFFIX,checkout.steampowered.com," + proxyGroup,
      "DOMAIN-SUFFIX,help.steampowered.com," + proxyGroup,
      "DOMAIN-SUFFIX,login.steampowered.com," + proxyGroup
    ];
  }

  // 0B. CS2 / CSGO / Steam 登录与下载 / 5E / 完美世界 高优先级国内直连规则
  var steamCsgoDirectRules = [];
  if (OPTIONS.enableSteamCs2Rules) {
    steamCsgoDirectRules = [
      // Steam CM 登录节点 / 连通性检测 / 聊天 / 国内下载 CDN
      "DOMAIN-SUFFIX,steamserver.net,DIRECT",
      "DOMAIN-SUFFIX,steamconnecttest.com,DIRECT",
      "DOMAIN-SUFFIX,steam-chat.com,DIRECT",
      "GEOSITE,steam@cn,DIRECT",
      "DOMAIN-SUFFIX,steamcontent.com,DIRECT",
      "DOMAIN-SUFFIX,steamchina.com,DIRECT",
      "DOMAIN-SUFFIX,dl.steam.clngaa.com,DIRECT",
      "DOMAIN-SUFFIX,dl.steam.ksyna.com,DIRECT",
      "DOMAIN-SUFFIX,st.dl.bscstorage.net,DIRECT",
      "DOMAIN-SUFFIX,st.dl.eccdnx.com,DIRECT",
      "DOMAIN-SUFFIX,st.dl.pinyuncloud.com,DIRECT",
      "DOMAIN-SUFFIX,xz.pphimalayanrt.com,DIRECT",
      "DOMAIN-SUFFIX,steampowered.com.8686c.com,DIRECT",
      "DOMAIN-SUFFIX,steamstatic.com.8686c.com,DIRECT",
      "DOMAIN,steamcdn-a.akamaihd.net,DIRECT",

      // CS2 / CSGO 国内对战平台与国服域名（5E / 完美世界）
      "DOMAIN-SUFFIX,wmsj.cn,DIRECT",
      "DOMAIN-SUFFIX,wmsjsteam.com,DIRECT",
      "DOMAIN-SUFFIX,pwrd.com,DIRECT",
      "DOMAIN-SUFFIX,wanmei.com,DIRECT",
      "DOMAIN-SUFFIX,wmpvp.com,DIRECT",
      "DOMAIN-SUFFIX,csgo.com.cn,DIRECT",
      "DOMAIN-SUFFIX,5eplay.com,DIRECT",
      "DOMAIN-SUFFIX,5ewin.com,DIRECT",
      "DOMAIN-SUFFIX,5eplaycdn.com,DIRECT",
      "DOMAIN-SUFFIX,5eplay.cn,DIRECT",
      "DOMAIN-SUFFIX,5egame.com,DIRECT",

      // Valve 官方 IP 段（AS32590：确保 CS2 官匹/SDR UDP 中继与 Steam CM 直连）
      "IP-ASN,32590,DIRECT,no-resolve",

      // CS2 / CS:GO 游戏本体进程与通用安装路径（所有 TCP/UDP 匹配、中继、官匹、社区服国内直连）
      "PROCESS-NAME,cs2.exe,DIRECT",
      "PROCESS-NAME,csgo.exe,DIRECT",
      "PROCESS-NAME,csgo_legacy_app.exe,DIRECT",
      "PROCESS-PATH-REGEX,(?i)^[A-Z]:[\\\\/]SteamLibrary[\\\\/]steamapps[\\\\/]common[\\\\/]Counter-Strike Global Offensive[\\\\/].*,DIRECT",

      // Steam 客户端核心进程（登录 CM、下载、联机走直连；内置浏览器 steamwebhelper 遵循上方域名分流）
      "PROCESS-NAME,steam.exe,DIRECT",
      "PROCESS-NAME,SteamService.exe,DIRECT",
      "PROCESS-NAME,gameoverlayui.exe,DIRECT",
      "PROCESS-NAME,gameoverlayui64.exe,DIRECT",
      "PROCESS-NAME,streaming_client.exe,DIRECT",
      "PROCESS-NAME,steamerrorreporter.exe,DIRECT",
      "PROCESS-NAME,steamerrorreporter64.exe,DIRECT",
      "PROCESS-NAME,steamchina.exe,DIRECT",
      "PROCESS-NAME,x64launcher.exe,DIRECT",
      "PROCESS-NAME,x86launcher.exe,DIRECT",

      // 5E 对战平台与完美世界竞技平台（反作弊与对战全程国内直连）
      "PROCESS-NAME,5EClient.exe,DIRECT",
      "PROCESS-NAME,Bucky64.exe,DIRECT",
      "PROCESS-NAME,steamlauncher.exe,DIRECT",
      "PROCESS-NAME,steamnet_check.exe,DIRECT",
      "PROCESS-NAME,5exray.exe,DIRECT",
      "PROCESS-PATH-REGEX,(?i)^[A-Z]:[\\\\/]5E[\\\\/].*,DIRECT",
      "PROCESS-NAME,pwarena.exe,DIRECT",
      "PROCESS-NAME,PWClient.exe,DIRECT",
      "PROCESS-NAME,PerfectWorldArena.exe,DIRECT",
      "PROCESS-NAME,PAC.exe,DIRECT",
      "PROCESS-NAME,PACService.exe,DIRECT"
    ];
  }

  var directRules = [];
  if (OPTIONS.enableCnDirectRules) {
    directRules = [
      // 1. 局域网与本机地址直连
      "GEOSITE,private,DIRECT",
      "IP-CIDR,127.0.0.0/8,DIRECT,no-resolve",
      "IP-CIDR,10.0.0.0/8,DIRECT,no-resolve",
      "IP-CIDR,172.16.0.0/12,DIRECT,no-resolve",
      "IP-CIDR,192.168.0.0/16,DIRECT,no-resolve",
      "IP-CIDR,100.64.0.0/10,DIRECT,no-resolve",
      "IP-CIDR6,::1/128,DIRECT,no-resolve",
      "IP-CIDR6,fc00::/7,DIRECT,no-resolve",
      "IP-CIDR6,fe80::/10,DIRECT,no-resolve",

      // 2. 抖音与字节国内（含登录、验证码、风控与 CDN）
      "DOMAIN-SUFFIX,douyin.com,DIRECT",
      "DOMAIN-SUFFIX,iesdouyin.com,DIRECT",
      "DOMAIN-SUFFIX,amemv.com,DIRECT",
      "DOMAIN-SUFFIX,douyincdn.com,DIRECT",
      "DOMAIN-SUFFIX,douyinpic.com,DIRECT",
      "DOMAIN-SUFFIX,douyinstatic.com,DIRECT",
      "DOMAIN-SUFFIX,douyinvod.com,DIRECT",
      "DOMAIN-SUFFIX,douyinliving.com,DIRECT",
      "DOMAIN-SUFFIX,douyinec.com,DIRECT",
      "DOMAIN-SUFFIX,douyinpay.com,DIRECT",
      "DOMAIN-SUFFIX,douyinact.com,DIRECT",
      "DOMAIN-SUFFIX,open-douyin.com,DIRECT",
      "DOMAIN-SUFFIX,snssdk.com,DIRECT",
      "DOMAIN-SUFFIX,zijieapi.com,DIRECT",
      "DOMAIN-SUFFIX,bytedance.com,DIRECT",
      "DOMAIN-SUFFIX,bytedance.net,DIRECT",
      "DOMAIN-SUFFIX,bytegoofy.com,DIRECT",
      "DOMAIN-SUFFIX,byteimg.com,DIRECT",
      "DOMAIN-SUFFIX,bytescm.com,DIRECT",
      "DOMAIN-SUFFIX,bytetos.com,DIRECT",
      "DOMAIN-SUFFIX,bytedns.net,DIRECT",
      "DOMAIN-SUFFIX,bytedns1.com,DIRECT",
      "DOMAIN-SUFFIX,bytednsdoc.com,DIRECT",
      "DOMAIN-SUFFIX,byted-static.com,DIRECT",
      "DOMAIN-SUFFIX,bytefcdn.com,DIRECT",
      "DOMAIN-SUFFIX,bytegecko.com,DIRECT",
      "DOMAIN-SUFFIX,byteeffecttos.com,DIRECT",
      "DOMAIN-SUFFIX,byteacctimg.com,DIRECT",
      "DOMAIN-SUFFIX,bytexservice.com,DIRECT",
      "DOMAIN-SUFFIX,bytevcloudapi.com,DIRECT",
      "DOMAIN-SUFFIX,pstatp.com,DIRECT",
      "DOMAIN-SUFFIX,zjcdn.com,DIRECT",
      "DOMAIN-SUFFIX,bdurl.net,DIRECT",
      "DOMAIN-SUFFIX,huoshan.com,DIRECT",
      "DOMAIN-SUFFIX,huoshancdn.com,DIRECT",
      "DOMAIN-SUFFIX,ixigua.com,DIRECT",
      "DOMAIN-SUFFIX,toutiao.com,DIRECT",
      "DOMAIN-SUFFIX,toutiaocdn.com,DIRECT",
      "DOMAIN-SUFFIX,toutiaostatic.com,DIRECT",
      "DOMAIN-SUFFIX,toutiaopage.com,DIRECT",
      "DOMAIN-SUFFIX,volccdn.com,DIRECT",
      "DOMAIN-SUFFIX,volces.com,DIRECT",
      "DOMAIN-SUFFIX,doubao.com,DIRECT",
      "DOMAIN-SUFFIX,jianying.com,DIRECT",

      // 3. 腾讯会议进程与微信/腾讯系（进程直连确保开会 TCP/UDP 音视频全程纯国内）
      "PROCESS-NAME,WeMeetApp.exe,DIRECT",
      "PROCESS-NAME,WMExternal.exe,DIRECT",
      "PROCESS-NAME,TranscodeBridge.exe,DIRECT",
      "PROCESS-NAME,XnnExternal.exe,DIRECT",
      "DOMAIN-SUFFIX,qq.com,DIRECT",
      "DOMAIN-SUFFIX,wechat.com,DIRECT",
      "DOMAIN-SUFFIX,tencent.com,DIRECT",
      "DOMAIN-SUFFIX,qcloud.com,DIRECT",
      "DOMAIN-SUFFIX,myqcloud.com,DIRECT",
      "DOMAIN-SUFFIX,tencent-cloud.net,DIRECT",
      "DOMAIN-SUFFIX,tencentyun.com,DIRECT",
      "DOMAIN-SUFFIX,tencentcloudapi.com,DIRECT",
      "DOMAIN-SUFFIX,qcloudrtc.com,DIRECT",
      "DOMAIN-SUFFIX,spcdntip.com,DIRECT",
      "DOMAIN-SUFFIX,smtcdns.com,DIRECT",
      "DOMAIN-SUFFIX,smtcdns.net,DIRECT",
      "DOMAIN-SUFFIX,gtimg.com,DIRECT",
      "DOMAIN-SUFFIX,tenpay.com,DIRECT",
      "DOMAIN-SUFFIX,weiyun.com,DIRECT",
      "DOMAIN-SUFFIX,qqmail.com,DIRECT",
      "DOMAIN-SUFFIX,weixinbridge.com,DIRECT",
      "DOMAIN-SUFFIX,servicewechat.com,DIRECT",

      // 4. 淘宝 / 天猫 / 支付宝 / 闲鱼 / 阿里系
      "DOMAIN-SUFFIX,taobao.com,DIRECT",
      "DOMAIN-SUFFIX,tmall.com,DIRECT",
      "DOMAIN-SUFFIX,alipay.com,DIRECT",
      "DOMAIN-SUFFIX,alipayobjects.com,DIRECT",
      "DOMAIN-SUFFIX,alibaba.com,DIRECT",
      "DOMAIN-SUFFIX,alicdn.com,DIRECT",
      "DOMAIN-SUFFIX,aliyun.com,DIRECT",
      "DOMAIN-SUFFIX,aliyuncs.com,DIRECT",
      "DOMAIN-SUFFIX,aliyundrive.com,DIRECT",
      "DOMAIN-SUFFIX,alipan.com,DIRECT",
      "DOMAIN-SUFFIX,1688.com,DIRECT",
      "DOMAIN-SUFFIX,amap.com,DIRECT",
      "DOMAIN-SUFFIX,dingtalk.com,DIRECT",
      "DOMAIN-SUFFIX,youku.com,DIRECT",
      "DOMAIN-SUFFIX,ykimg.com,DIRECT",
      "DOMAIN-SUFFIX,ele.me,DIRECT",
      "DOMAIN-SUFFIX,cainiao.com,DIRECT",
      "DOMAIN-SUFFIX,fliggy.com,DIRECT",
      "DOMAIN-SUFFIX,goofish.com,DIRECT",
      "DOMAIN-SUFFIX,mmstat.com,DIRECT",
      "DOMAIN-SUFFIX,taobaocdn.com,DIRECT",

      // 5. 京东 / 拼多多 / 美团 / 携程
      "DOMAIN-SUFFIX,jd.com,DIRECT",
      "DOMAIN-SUFFIX,360buyimg.com,DIRECT",
      "DOMAIN-SUFFIX,jdcloud.com,DIRECT",
      "DOMAIN-SUFFIX,pinduoduo.com,DIRECT",
      "DOMAIN-SUFFIX,yangkeduo.com,DIRECT",
      "DOMAIN-SUFFIX,pddpic.com,DIRECT",
      "DOMAIN-SUFFIX,meituan.com,DIRECT",
      "DOMAIN-SUFFIX,meituan.net,DIRECT",
      "DOMAIN-SUFFIX,dianping.com,DIRECT",
      "DOMAIN-SUFFIX,dpfile.com,DIRECT",
      "DOMAIN-SUFFIX,ctrip.com,DIRECT",

      // 6. B站 / 小红书 / 知乎 / 微博 / 豆瓣 / 快手 / 视频直播
      "DOMAIN-SUFFIX,bilibili.com,DIRECT",
      "DOMAIN-SUFFIX,bilivideo.com,DIRECT",
      "DOMAIN-SUFFIX,hdslb.com,DIRECT",
      "DOMAIN-SUFFIX,biliapi.com,DIRECT",
      "DOMAIN-SUFFIX,biliapi.net,DIRECT",
      "DOMAIN-SUFFIX,acg.tv,DIRECT",
      "DOMAIN-SUFFIX,b23.tv,DIRECT",
      "DOMAIN-SUFFIX,xiaohongshu.com,DIRECT",
      "DOMAIN-SUFFIX,xhscdn.com,DIRECT",
      "DOMAIN-SUFFIX,xhscdn.net,DIRECT",
      "DOMAIN-SUFFIX,zhihu.com,DIRECT",
      "DOMAIN-SUFFIX,zhimg.com,DIRECT",
      "DOMAIN-SUFFIX,weibo.com,DIRECT",
      "DOMAIN-SUFFIX,douban.com,DIRECT",
      "DOMAIN-SUFFIX,doubanio.com,DIRECT",
      "DOMAIN-SUFFIX,kuaishou.com,DIRECT",
      "DOMAIN-SUFFIX,kwimgs.com,DIRECT",
      "DOMAIN-SUFFIX,yximgs.com,DIRECT",
      "DOMAIN-SUFFIX,gifshow.com,DIRECT",
      "DOMAIN-SUFFIX,huya.com,DIRECT",
      "DOMAIN-SUFFIX,douyu.com,DIRECT",
      "DOMAIN-SUFFIX,iqiyi.com,DIRECT",
      "DOMAIN-SUFFIX,qiyipic.com,DIRECT",
      "DOMAIN-SUFFIX,qy.net,DIRECT",
      "DOMAIN-SUFFIX,mgtv.com,DIRECT",
      "DOMAIN-SUFFIX,hitv.com,DIRECT",

      // 7. 百度 / 网易 / 搜狐 / 小米 / 华为 / WPS / 国内 AI 与开发网盘
      "DOMAIN-SUFFIX,baidu.com,DIRECT",
      "DOMAIN-SUFFIX,bdstatic.com,DIRECT",
      "DOMAIN-SUFFIX,bdimg.com,DIRECT",
      "DOMAIN-SUFFIX,bcebos.com,DIRECT",
      "DOMAIN-SUFFIX,baidupcs.com,DIRECT",
      "DOMAIN-SUFFIX,163.com,DIRECT",
      "DOMAIN-SUFFIX,126.com,DIRECT",
      "DOMAIN-SUFFIX,126.net,DIRECT",
      "DOMAIN-SUFFIX,netease.com,DIRECT",
      "DOMAIN-SUFFIX,ydstatic.com,DIRECT",
      "DOMAIN-SUFFIX,youdao.com,DIRECT",
      "DOMAIN-SUFFIX,sohu.com,DIRECT",
      "DOMAIN-SUFFIX,mi.com,DIRECT",
      "DOMAIN-SUFFIX,xiaomi.com,DIRECT",
      "DOMAIN-SUFFIX,miui.com,DIRECT",
      "DOMAIN-SUFFIX,huawei.com,DIRECT",
      "DOMAIN-SUFFIX,huaweicloud.com,DIRECT",
      "DOMAIN-SUFFIX,vmall.com,DIRECT",
      "DOMAIN-SUFFIX,oppo.com,DIRECT",
      "DOMAIN-SUFFIX,wps.com,DIRECT",
      "DOMAIN-SUFFIX,ksyun.com,DIRECT",
      "DOMAIN-SUFFIX,deepseek.com,DIRECT",
      "DOMAIN-SUFFIX,kimi.com,DIRECT",
      "DOMAIN-SUFFIX,minimaxi.com,DIRECT",
      "DOMAIN-SUFFIX,gitee.com,DIRECT",
      "DOMAIN-SUFFIX,csdn.net,DIRECT",
      "DOMAIN-SUFFIX,cnblogs.com,DIRECT",
      "DOMAIN-SUFFIX,oschina.net,DIRECT",
      "DOMAIN-SUFFIX,123pan.com,DIRECT",
      "DOMAIN-SUFFIX,cip.cc,DIRECT",
      "DOMAIN-SUFFIX,ip138.com,DIRECT",
      "DOMAIN-SUFFIX,ipip.net,DIRECT",

      // 8. 全量国内域名库 + 所有 .cn 域名 + 国内 IP 直连（no-resolve 避免海外域名 DNS 泄漏）
      "GEOSITE,cn,DIRECT",
      "DOMAIN-SUFFIX,cn,DIRECT",
      "GEOIP,CN,DIRECT,no-resolve"
    ];
  }

  // 规则去重并按优先级注入
  var existing = {};
  for (var i = 0; i < config.rules.length; i++) {
    existing[String(config.rules[i]).trim().toUpperCase()] = true;
  }

  var topRules = claudePinRules.concat(steamWebProxyRules).concat(steamCsgoDirectRules);
  var toPrepend = [];
  for (var s = 0; s < topRules.length; s++) {
    var skey = topRules[s].trim().toUpperCase();
    if (!existing[skey]) {
      existing[skey] = true;
      toPrepend.push(topRules[s]);
    }
  }

  // 保留每个订阅已有的置顶 PROCESS-NAME/PROCESS-PATH 规则（例如 VRChat.exe），紧随其后插入
  var topInsertIndex = 0;
  for (var t = 0; t < config.rules.length; t++) {
    var tUpper = String(config.rules[t]).trim().toUpperCase();
    if (
      tUpper.indexOf("PROCESS-NAME,") === 0 ||
      tUpper.indexOf("PROCESS-PATH,") === 0 ||
      tUpper.indexOf("PROCESS-PATH-REGEX,") === 0
    ) {
      topInsertIndex = t + 1;
    } else {
      break;
    }
  }

  config.rules = config.rules
    .slice(0, topInsertIndex)
    .concat(toPrepend)
    .concat(config.rules.slice(topInsertIndex));

  var toInsert = [];
  for (var j = 0; j < directRules.length; j++) {
    var key = directRules[j].trim().toUpperCase();
    if (!existing[key]) {
      existing[key] = true;
      toInsert.push(directRules[j]);
    }
  }

  // 国内直连规则插在 GEOIP,CN 或 MATCH 之前
  var insertIndex = config.rules.length;
  for (var k = 0; k < config.rules.length; k++) {
    var upper = String(config.rules[k]).trim().toUpperCase();
    if (upper.indexOf("MATCH,") === 0 || upper.indexOf("GEOIP,CN,") === 0) {
      insertIndex = k;
      break;
    }
  }

  config.rules = config.rules
    .slice(0, insertIndex)
    .concat(toInsert)
    .concat(config.rules.slice(insertIndex));

  // 9. DNS 防泄露与禁用 IPv6 优化
  if (!config.dns || typeof config.dns !== "object") {
    config.dns = {};
  }
  config.dns.enable = true;
  config.dns.ipv6 = false;
  config.dns["enhanced-mode"] = "fake-ip";
  config.dns["fake-ip-range"] = "198.18.0.1/16";
  delete config.dns["fake-ip-range6"];
  config.dns["respect-rules"] = true;

  var cnDns = OPTIONS.cnDns.slice();
  var proxyDoh = OPTIONS.proxyDoh.slice();
  config.dns["default-nameserver"] = cnDns.slice();
  config.dns["proxy-server-nameserver"] = cnDns.slice();
  config.dns["direct-nameserver"] = cnDns.slice();
  config.dns.nameserver = proxyDoh.slice();
  config.dns.fallback = [];

  var fakeIpFilterAdd = [
    "*.lan",
    "*.local",
    "*.arpa",
    "time.*.com",
    "ntp.*.com",
    "*.ntp.org.cn",
    "*.msftncsi.com",
    "www.msftconnecttest.com",
    "localhost.ptlogin2.qq.com"
  ];

  if (OPTIONS.enableSteamCs2Rules) {
    fakeIpFilterAdd = fakeIpFilterAdd.concat([
      "geosite:steam@cn",
      "steamconnecttest.com",
      "+.steamconnecttest.com",
      "+.steamserver.net",
      "+.steamcontent.com",
      "+.steamchina.com",
      "+.steam-chat.com",
      "+.wmsj.cn",
      "+.wmsjsteam.com",
      "+.pwrd.com",
      "+.wanmei.com",
      "+.wmpvp.com",
      "+.csgo.com.cn",
      "+.5eplay.com",
      "+.5ewin.com",
      "+.5eplaycdn.com",
      "+.5eplay.cn",
      "+.5egame.com",
      "+.eccdnx.com",
      "+.pphimalayanrt.com",
      "+.bscstorage.net",
      "+.pinyuncloud.com",
      "+.clngaa.com",
      "+.ksyna.com",
      "+.8686c.com",
      "steamcdn-a.akamaihd.net"
    ]);
  }

  if (!Array.isArray(config.dns["fake-ip-filter"])) {
    config.dns["fake-ip-filter"] = [];
  }
  // 清理订阅或旧配置中可能残留的 STUN 绕过项，防止浏览器 WebRTC 泄露真实 IP
  config.dns["fake-ip-filter"] = config.dns["fake-ip-filter"].filter(function (item) {
    return String(item).trim().toLowerCase().indexOf("+.stun.") !== 0;
  });

  var existingFilter = {};
  for (var f = 0; f < config.dns["fake-ip-filter"].length; f++) {
    existingFilter[String(config.dns["fake-ip-filter"][f]).trim().toLowerCase()] = true;
  }
  for (var fa = 0; fa < fakeIpFilterAdd.length; fa++) {
    var fKey = fakeIpFilterAdd[fa].toLowerCase();
    if (!existingFilter[fKey]) {
      existingFilter[fKey] = true;
      config.dns["fake-ip-filter"].push(fakeIpFilterAdd[fa]);
    }
  }

  if (!config.dns["nameserver-policy"] || typeof config.dns["nameserver-policy"] !== "object") {
    config.dns["nameserver-policy"] = {};
  }
  var directDnsKeys = [
    "geosite:cn",
    "geosite:private",
    "+.cn"
  ];
  if (OPTIONS.enableSteamCs2Rules) {
    directDnsKeys = directDnsKeys.concat([
      "geosite:steam@cn",
      "steamconnecttest.com",
      "+.steamconnecttest.com",
      "+.steamserver.net",
      "+.steamcontent.com",
      "+.steamchina.com",
      "+.steam-chat.com",
      "+.wmsj.cn",
      "+.wmsjsteam.com",
      "+.pwrd.com",
      "+.wanmei.com",
      "+.wmpvp.com",
      "+.csgo.com.cn",
      "+.5eplay.com",
      "+.5ewin.com",
      "+.5eplaycdn.com",
      "+.5eplay.cn",
      "+.5egame.com",
      "+.eccdnx.com",
      "+.pphimalayanrt.com",
      "+.bscstorage.net",
      "+.pinyuncloud.com",
      "+.clngaa.com",
      "+.ksyna.com",
      "+.8686c.com",
      "steamcdn-a.akamaihd.net"
    ]);
  }
  for (var p = 0; p < directDnsKeys.length; p++) {
    config.dns["nameserver-policy"][directDnsKeys[p]] = cnDns.slice();
  }

  return config;
}
