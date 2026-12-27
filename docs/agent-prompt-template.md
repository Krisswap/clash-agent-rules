# 一句话让 AI 改 Clash 分流：实战 Prompt 模板与安全守则

让本地 AI Agent（Muse / Claude Code / Gemini / Cursor 等）协助维护 Clash Verge Rev 分流配置时，最怕两件事：**改坏断网无法回滚**、**把真实订阅/节点凭据打印进日志或聊天记录**。

下面是一套可直接复用的安全提示词模板。

---

## 模板 1：给 Claude / Anthropic 锁死单一固定节点

```text
请帮我修改 Clash Verge Rev 的全局扩展脚本 Script.js（Windows 默认在 %APPDATA%\io.github.clash-verge-rev.clash-verge-rev\profiles\Script.js），满足以下要求：
1. 修改任何文件前，先在同目录创建带日期后缀的备份（如 Script.js.before-claude-lock-YYYYMMDD.bak）。
2. 把 Claude / Anthropic 相关域名（anthropic.com、claude.ai、claude.com、claudeusercontent.com、clau.de、statsigapi.net、challenges.cloudflare.com 等）锁死到我的固定节点「YOUR_TOKYO_NODE」，绕过自动测速组；若某订阅里没有该节点，则安全回退到首个 select 组。
3. 强制关闭 ipv6，给 GEOIP,CN,DIRECT 补上 no-resolve，配置海外 DoH 走固定节点、国内域名走国内 DNS，并清理 fake-ip-filter 里的 +.stun.* 防止 WebRTC 泄露。
4. 不要输出或打印我的真实节点 IP、UUID、密码或订阅链接。
5. 改完后用 node --check 校验脚本语法，并告诉我如何回滚。
```

## 模板 2：给某个游戏或软件单独加直连 / 代理

```text
请在现有 Clash Verge Rev 的全局 Script.js 里新增一条分流规则（先备份 .bak）：
- 目标：<软件名 / 进程名 / 域名>
- 策略：DIRECT（或指定节点名）
- 要求：保持原有 Claude 单节点锁定规则在最高优先级，自动去重，不破坏现有订阅置顶的 PROCESS-NAME 规则，完成后做语法校验。
```

## 安全四条红线（建议写入 Agent 规则）

1. **先备后改**：每次改动前自动生成 `.before-<topic>-YYYYMMDD.bak`。
2. **只动脚本，少动订阅原文**：尽量把通用规则放进全局 `Script.js`，避免订阅更新后丢失，也不必频繁读取含凭据的订阅 YAML。
3. **凭据不落日志**：禁止在回复、提交记录或公开文档中打印服务器 IP、UUID、订阅 URL、Password、Secret 或 REALITY 私钥/公钥。
4. **改完即校验**：JavaScript 必须通过 `node --check`，YAML 需验证缩进与字段合法性，并在 Clash Verge Rev「连接」面板抽查命中结果。
