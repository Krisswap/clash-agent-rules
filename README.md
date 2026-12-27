# clash-agent-rules

> **一句话让 AI 维护 Clash Verge Rev 分流规则 + Windows Claude 防风控环境一键切换** — 从网络层（`Script.js` 锁单节点 + 防 IPv6/DNS/WebRTC 泄露）到系统客户端层（`windows-env-guard` 实时体检 GUI + Kill-Switch + 底层加固），开箱即用的脱敏实践仓。

本项目打包整理自作者在 **2026 年 11 月下旬至 12 月** 让 AI Agent（Muse / Gemini）直接协助配置本地 Clash Verge Rev 全局扩展脚本（`Script.js`）与 Windows Claude 环境保护工具的真实实践与脱敏产物，用于分享思路与时间线留痕。

## 仓库结构（两层协同）

| 层级 | 目录 / 文件 | 作用 |
| --- | --- | --- |
| **网络分流层** | [Script.js](Script.js) / [scripts/claude-only.Script.js](scripts/claude-only.Script.js) | Clash Verge Rev（Mihomo）全局扩展脚本：Claude/Anthropic 锁死单一固定节点、禁 IPv6、海外 DoH 防 DNS 泄露、清理 WebRTC STUN 绕过，可选 Steam/CS2 与国内直连 |
| **配置与提示词** | [examples/](examples/) · [docs/agent-prompt-template.md](docs/agent-prompt-template.md) | 脱敏版节点/全局/订阅置顶规则示例 + 一句话让 AI 安全改分流的 Prompt 模板 |
| **Windows 系统防护层** | [windows-env-guard/](windows-env-guard/) | WinForms 高分屏实时体检 GUI + Kill-Switch 拦截 + 东京/日常时区语言一键切换 + 独立零插件 Chrome + Windows 底层加固/还原脚本（IPv6 / SMHNR / `CoworkVMService`） |

---

## 一、痛点：为什么手动配 Clash 总是翻车？

1. **Claude / Anthropic 极易因 IP 漂移或 DNS 泄露触发风控**：订阅自带的 `url-test` / `fallback` 自动切换组会频繁更换出口 IP；如果 `ipv6` 未关、海外域名在规则模式下先走国内 DNS、或浏览器 WebRTC STUN 绕过 Fake-IP，账号很容易异常掉线甚至封控。
2. **改订阅 YAML 撑不过下一次订阅更新**：手动把规则写进订阅文件里，点一次「更新订阅」就全被覆盖。
3. **混合场景规则维护繁琐**：既要让 Claude/Anthropic 锁死单一固定节点，又要让 Steam 商店/API 走代理、CS2/5E/完美世界与 Steam 下载走纯国内直连、腾讯会议音视频走进程直连、国内常用 App 不绕路——手写数百行规则和 `nameserver-policy` 又累又容易漏项。

---

## 二、核心思路：一句话让 AI 改分流

与其背诵 Mihomo/Clash 语法、手动翻配置文件，不如直接把需求用自然语言告诉具备本地文件读写能力的 AI Agent，并约定四条工程护栏：

1. **先备份再改动**：修改任何文件前，必须生成带日期与意图标签的 `.bak` 备份（例如 `Script.js.before-claude-lock-20261210.bak`），出问题秒回滚。
2. **优先写全局扩展脚本 `Script.js`**：利用 Clash Verge Rev（Mihomo 内核）的全局扩展脚本机制，在 `main(config, profileName)` 中对任意订阅动态注入规则与 DNS 配置——**订阅怎么更新，规则都持久生效**。
3. **规则自动去重 + 保留订阅置顶项**：脚本自动识别订阅原有的 `MATCH` 默认代理组名、保留每个订阅顶部的自定义 `PROCESS-NAME` 规则（如 VRChat 直连），避免冲突或重复堆叠。
4. **改完自动校验语法与结构**：用 `node --check` 及模拟配置校验脚本无报错，再在客户端重载生效。

> 完整的可复用指令模板见 [docs/agent-prompt-template.md](docs/agent-prompt-template.md)。

---

## 三、`Script.js` 做了什么？

仓库提供两个版本：
- 完整版：[Script.js](Script.js)（还原作者日常在用的完整脱敏逻辑，可通过顶部 `OPTIONS` 开关按需裁剪）
- 精简版：[scripts/claude-only.Script.js](scripts/claude-only.Script.js)（仅保留 **Claude/Anthropic 锁单节点 + IPv6/DNS/WebRTC 防泄露**，适合只想稳定使用 Claude 的用户）

完整版 `Script.js` 按优先级分为 6 层：

| 层级 | 模块 | 核心机制 |
| --- | --- | --- |
| 0 | **基础防泄露** | 强制 `config.ipv6 = false`、`find-process-mode = "always"`；将订阅自带的 `GEOIP,CN,DIRECT` 规范化补齐 `,no-resolve`，避免海外域名先触发本地 DNS 解析。 |
| 00 | **Claude / Anthropic 单节点锁死** | 精确匹配物理节点 `YOUR_TOKYO_NODE`（直接绕过自动测速/切换组；若当前订阅不存在该节点则安全回退到首个 `select` 组）。覆盖 `anthropic.com`、`claude.ai`、`claude.com`、`claudeusercontent.com`、`clau.de`、`statsigapi.net`、`challenges.cloudflare.com` 等核心认证/风控域名，并将 `1.1.1.1`/`8.8.8.8` 绑定同一固定节点。 |
| 0A | **Steam Web 代理** | 将国内常被 SNI 阻断的 `api.steampowered.com`、商店、社区、登录域名置于进程直连之前，走自动识别的默认代理组。 |
| 0B | **CS2 / Steam / 5E / 完美世界直连** | Valve `IP-ASN,32590`、Steam CM 与国内下载 CDN、`cs2.exe`/`steam.exe`/5E/完美世界进程走最高优先级 `DIRECT`，同时不影响 Steam 内置浏览器的商店分流。 |
| 1–8 | **局域网与国内常用服务直连** | 局域网段、腾讯会议进程（确保音视频纯国内）、字节/腾讯/阿里/京东/B站/小红书/国内 AI 及 `GEOSITE,cn`、`DOMAIN-SUFFIX,cn`、`GEOIP,CN,DIRECT,no-resolve`，自动插入在 `MATCH` 之前并去重。 |
| 9 | **DNS 与 WebRTC 防泄露** | 启用 Fake-IP，关闭 `dns.ipv6` 并删除 `fake-ip-range6`；开启 `respect-rules: true`，默认 `nameserver` 走海外 DoH（经固定节点），国内与游戏直连域名通过 `nameserver-policy` 走 `223.5.5.5`/`119.29.29.29`；主动清理 `fake-ip-filter` 中的 `+.stun.*` 绕过项。 |

---

## 四、如何使用（Clash Verge Rev）

### 1. 替换你的固定节点名
打开 [Script.js](Script.js)（或精简版 [scripts/claude-only.Script.js](scripts/claude-only.Script.js)），把顶部的占位符改为你订阅中**真实存在的物理节点名称**（注意与节点列表里的名字一字不差）：

```js
var OPTIONS = {
  // 改成你自己的固定低风控节点名（如日本/新加坡等独享或稳定物理节点）
  claudePinNode: "YOUR_TOKYO_NODE",
  enableSteamCs2Rules: true,
  enableCnDirectRules: true
};
```

> 节点配置与全局配置参考可查看 `examples/` 目录下的脱敏示例：
> - [examples/profile.example.yaml](examples/profile.example.yaml)（固定节点 + `select` 代理组示例）
> - [examples/config-global.example.yaml](examples/config-global.example.yaml)（关闭 IPv6、TUN、unified-delay 关键项）
> - [examples/profile-rules-prepend.example.yaml](examples/profile-rules-prepend.example.yaml)（订阅级置顶规则示例，如 `VRChat.exe` 直连）

### 2. 导入到 Clash Verge Rev
1. 在修改现有配置前，建议先手动复制备份一份原有 `Script.js`。
2. 打开 **Clash Verge Rev → 订阅（Profiles）→ 全局扩展脚本（Global Extend Script）**，点击右键「编辑文件」。
3. 粘贴修改好 `claudePinNode` 的脚本内容并保存。
4. 确认客户端开启了全局扩展脚本，并重载当前订阅配置（也可在「设置 → Clash 内核设置」确认已关闭 IPv6）。
5. 打开 `claude.ai` 或 Claude Code，在 Clash Verge Rev 的「连接（Connections）」页面确认所有 Anthropic 相关连接均命中 `YOUR_TOKYO_NODE` 且无 `IPv6` 出口。

### 3. 本地语法自检（可选）
如果你让 AI 修改了脚本，建议在保存前跑一次语法检查：

```bash
node --check Script.js
```

### 4. 搭配 Windows 客户端防泄露与一键切换器（可选）
如果你同时使用 Windows 下的 Claude Desktop / 网页版，想进一步保证**时区、地区、首选语言、浏览器指纹与出口节点完全一致**，且在网络体检异常时自动 Kill-Switch 阻止误启 Claude，可直接查看同仓子目录：

- 详细说明：[windows-env-guard/README.md](windows-env-guard/README.md)
- 配置文件模板：[windows-env-guard/config.example.json](windows-env-guard/config.example.json)（复制为 `config.json` 后填入你的静态 IP / 地区，支持自定义日本/美国/新加坡等）
- 主程序与启动器：[windows-env-guard/claude_env_switcher.ps1](windows-env-guard/claude_env_switcher.ps1) · [windows-env-guard/Start-ClaudeEnvSwitcher.bat](windows-env-guard/Start-ClaudeEnvSwitcher.bat)
- Windows 底层加固与还原：[windows-env-guard/harden-windows-network.ps1](windows-env-guard/harden-windows-network.ps1) · [windows-env-guard/restore-windows-network.ps1](windows-env-guard/restore-windows-network.ps1)

---

## 五、与官方 Clash MCP + Skills 方案的区别

2026-12-26 `@ClashbyClash` 宣布官方 Clash 客户端（1.0.23 / TestFlight）接入 **MCP + Skills**，允许 Muse / Claude Code / ChatGPT 直接查询配置、修改规则、切换节点与测延迟。两种思路目标一致（让 AI 接管网络分流配置），但定位互补：

| 对比维度 | 本方案（AI 编辑全局 `Script.js` + `.bak` 备份） | 官方 Clash MCP + Skills（1.0.23 / TestFlight） |
| --- | --- | --- |
| **客户端要求** | 通用：任意支持全局扩展脚本的 Clash Verge Rev / Mihomo 客户端即可使用 | 需安装支持 MCP + Skills 的特定版本客户端 |
| **控制方式** | 声明式脚本合并（修改 `Script.js` / 配置并重载） | 结构化实时工具调用（查配置、改规则、切节点、测延迟） |
| **跨订阅持久性** | 强：订阅更新后全局脚本自动重新注入，不易丢失 | 取决于规则落盘方式与订阅同步机制 |
| **运行时操作** | 侧重静态分流架构、DNS 防泄露、进程规则模板化 | 擅长实时动态切节点、批量测速、即时排障 |
| **审计与回滚** | 天然纯文本 + `.bak` 文件 + Git 版本管理，一目了然 | 依赖客户端侧权限控制与操作日志 |
| **适用组合** | **静态底座**（固定 Claude 锁节点、防泄露、游戏/国内直连规则） | **动态副驾**（日常临时切节点、测延迟、查实时连接状态） |

两套方案并不冲突：用 `Script.js` 把「防泄露底座 + Claude 单节点锁死」钉死，再用 MCP/Skills 做日常实时测速与状态观测，是更稳妥的组合。

---

## 六、时间线留痕

以下时间点对应本机 Clash Verge Rev 目录中真实保留的带时间戳 `.bak` 备份演化记录（本地原文件未上传，仅保留演化事实与脱敏后的脚本成果）：

- **2026-11-20**：让 AI 协助添加订阅级置顶进程直连规则（`VRChat.exe`），形成 `before-vrchat-20261120` 备份。
- **2026-11-24**：建立第一版全局扩展脚本 `Script.js`（224 行），整理国内常用服务直连、腾讯会议进程直连与 `GEOIP,CN,DIRECT,no-resolve`。
- **2026-12-02**：扩展 `Script.js` 至 492 行（保留 `before-steam-cs2-20261202` 备份），实现 Steam 商店代理 + CS2/5E/完美世界与 Valve ASN 进程级纯直连 + 游戏 DNS 分流。
- **2026-12-10**：升级 `Script.js` 至 528 行并联动关闭全局 IPv6（保留 `before-claude-lock-20261210` 备份），完成 **Claude / Anthropic 全家桶锁死单一固定节点 + DoH/DNS/WebRTC STUN 防泄露**，并随后配套完成 Windows 侧 `windows-env-guard` 实时体检与 Kill-Switch 环境切换器。
- **2026-12-26**：`@ClashbyClash` 发帖官宣 Clash 接入 MCP + Skills（1.0.23 / TestFlight）；同日补齐 `CoworkVMService` 防更新反弹自启逻辑。
- **2026-12-27**：将网络分流层（`Script.js`）与 Windows 防护层（`windows-env-guard/`）完整脱敏打包并开源至本仓库留痕。

---

## 七、脱敏与安全说明

- 本仓库**不包含**任何真实服务器 IP、端口凭据、UUID、REALITY 公钥/Short-ID、订阅链接、密码、API Token、个人用户名或本机绝对路径。
- 所有节点名称均已替换为占位符 `YOUR_TOKYO_NODE`，示例 IP 仅使用 RFC 5737 文档保留地址（`203.0.113.10`）及公共 DNS 地址（`1.1.1.1` / `8.8.8.8` / `223.5.5.5` / `119.29.29.29`）。
- 本项目仅用于网络分流规则工程化与防 DNS/IPv6 泄露配置参考，请遵守当地法律法规与相关服务条款。

## License

[MIT](LICENSE)
