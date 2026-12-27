# Windows Claude 纯净环境切换器 & 底层防泄露工具（`windows-env-guard`）

配合仓库根目录的 Clash Verge Rev 全局脚本 [../Script.js](../Script.js) 使用，在 **Windows 系统与客户端层** 补齐最后一块拼图：

- **实时体检面板（WinForms 高分屏 GUI）**：一键检测 `claude.ai` 与 `api.anthropic.com` 出口 IP/国家一致性、EDNS DNS 解析国家、Windows IPv6 路由与物理网卡绑定、Clash Verge Rev 模式与内核 IPv6、系统时区/地区/语言顺序、Claude 客户端进程状态。
- **智能双模式体检（`auto` / `tun` / `system_proxy`）**：`auto` 模式下自动识别活动 TUN 虚拟网卡，存在 TUN 时直接走底层路由（`--noproxy "*"`）验证真实流量出口；未开 TUN 时自动适配系统代理或 `config.json` 中配置的自定义高位端口。
- **系统环境卫生深度自检（只读诊断，绝不魔改客户端）**：自动核查本机是否暴露常见默认代理端口（`7890/7897/7898/7899/9090/9097/10808/10809`）、常驻 `HTTP_PROXY`/`HTTPS_PROXY`/`ALL_PROXY` 环境变量、TUN 网卡是否使用默认关键词（如 `Mihomo`）、NTP 时间同步服务器是否为国际默认、`hosts` 文件是否存在自定义条目、用户区非标准本地自签根证书（仅提示不擅删）以及 RDP/OpenSSH 运行状态。
- **Kill-Switch 安全拦截**：出口 IP、EDNS 或 IPv6 任一项未通过体检，直接中止并弹窗提示，绝不放行启动 Claude。
- **一键切换纯净模式 ↔ 日常模式**：自动备份原始系统状态到 `state_backup.json`；切换时区、国家/地区 GeoId、区域格式、首选语言顺序（完整保留原有中文拼音等输入法）、用户级 `TZ`/`LANG`/`LC_ALL` 及浏览器/客户端语言；切回日常模式前强制关闭 Claude / `cowork-svc` / 纯净 Chrome，防止切换瞬间发出心跳。
- **防 `CoworkVMService` 反弹自启**：恢复日常模式时自动检查并将 `CoworkVMService` 注册表 `Start` 按回 `3`（手动按需启动），避免客户端更新后开机静默连网。
- **独立零插件纯净 Chrome**：使用独立目录 `ClaudeBrowserProfile/` 启动无扩展、无账号同步的干净 Chrome 访问 `claude.ai`。
- **可选 Windows 底层加固 & 还原脚本**：一键关闭物理网卡 IPv6、禁用 SMHNR 多宿主并发 DNS 解析（`DisableSmartNameResolution=1`）、设置 `CoworkVMService` 手动启动，并提供一键还原。

---

## 快速上手

### 1. 创建本地配置文件
复制 [config.example.json](config.example.json) 为同目录下的 `config.json`（已被 `.gitignore` 忽略，不会误提交）：

```powershell
Copy-Item .\config.example.json .\config.json
```

编辑 `config.json`，按你的实际固定节点修改前 5 项：

```json
{
  "expected_ip": "你的固定出口 IP（留空则仅校验国家代码与 Web/API 出口一致）",
  "expected_loc": "JP",
  "expected_dns_country": "Japan",
  "target_node_label": "YOUR_TOKYO_NODE",
  "proxy_mode": "auto",
  "proxy_url": "http://127.0.0.1:28491"
}
```

> 代理模式与端口建议：
> - 推荐开启 Clash TUN 模式，将 `tun.device` 设为中性网卡名（如 `NetAdapter0`，避开默认的 `Mihomo`），并将混合端口改为非默认冷门高位端口（避开 `7890/7897`），清理不必要的全局 `HTTP_PROXY`/`HTTPS_PROXY` 环境变量。
> - `proxy_mode` 支持 `"auto"`（默认，优先走 TUN 直连体检）、`"tun"`（强制直连体检）、`"system_proxy"`（强制走 `proxy_url` 体检）。
> - 本工具**绝不注入、Hook 或篡改 Claude 客户端，也不伪造任何硬件指纹**，仅做本机网络与操作系统层面的合规环境治理与只读自检。

> 常见国家/地区配置参考：
> - **日本东京**：`expected_loc: "JP"`, `expected_dns_country: "Japan"`, `timezone_id: "Tokyo Standard Time"`, `iana_tz: "Asia/Tokyo"`, `geo_id: 122`
> - **美国西部**：`expected_loc: "US"`, `expected_dns_country: "United States"`, `timezone_id: "Pacific Standard Time"`, `iana_tz: "America/Los_Angeles"`, `geo_id: 244`
> - **新加坡**：`expected_loc: "SG"`, `expected_dns_country: "Singapore"`, `timezone_id: "Singapore Standard Time"`, `iana_tz: "Asia/Singapore"`, `geo_id: 215`

### 2. （可选）执行一次 Windows 底层防泄露加固
以管理员身份打开 PowerShell，在 `windows-env-guard/` 目录执行：

```powershell
# 先预览将要修改的项目（不改动系统）
.\harden-windows-network.ps1 -WhatIf

# 确认无误后正式加固（会自动保存 network_harden_backup.json）
.\harden-windows-network.ps1
```

需要恢复默认网络设置时，以管理员身份运行：

```powershell
.\restore-windows-network.ps1
```

### 3. 启动图形界面切换器
双击 [Start-ClaudeEnvSwitcher.bat](Start-ClaudeEnvSwitcher.bat)（会自动请求管理员 UAC 提权以支持切换系统时区，且自动隐藏命令行黑框）。

---

## 注意事项与隐私说明

- **编码要求**：所有 `.ps1` 文件均按 Windows PowerShell 5.1 要求保存为 **UTF-8 with BOM (`EF BB BF`)**，二次编辑时请保持 UTF-8 with BOM 且避免混入中文弯引号。
- **不上传个人状态**：运行期间在本地生成的 `config.json`、`state_backup.json`、`network_harden_backup.json`、`ClaudeBrowserProfile/` 均已写入仓库根目录 `.gitignore`，切勿手动提交到公开仓库。
