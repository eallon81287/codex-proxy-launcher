<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="src/assets/codex-proxy-white.png">
    <img src="src/assets/codex-proxy.png" width="112" alt="Codex Proxy Launcher">
  </picture>

  <h1>Codex Proxy Launcher</h1>

  <p><strong>让 Codex 桌面版稳定走你的系统代理。</strong></p>
  <p>自动识别系统代理 · 清理旧实例 · 注入代理环境变量 · 启动后日志自检</p>

  <p>
    <a href="https://github.com/eallon81287/codex-proxy-launcher/releases/tag/v0.2.0"><img src="https://img.shields.io/badge/release-v0.2.0-22c55e?style=flat-square" alt="Release v0.2.0"></a>
    <img src="https://img.shields.io/badge/platform-Windows%2010%20%7C%2011-0ea5e9?style=flat-square" alt="Platform: Windows 10 / 11">
    <img src="https://img.shields.io/badge/PowerShell-5.1%20%7C%207%2B-6366f1?style=flat-square" alt="PowerShell 5.1 / 7+">
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-22c55e?style=flat-square" alt="License: MIT"></a>
  </p>

  <p>
    <a href="#快速开始">快速开始</a> ·
    <a href="#核心功能">核心功能</a> ·
    <a href="#支持的代理">代理支持</a> ·
    <a href="#codex-更新适配">更新适配</a> ·
    <a href="#参数">参数</a> ·
    <a href="#常见问题">常见问题</a>
  </p>

  <p><sub>非 OpenAI 官方项目，与 OpenAI 无关联。脚本只在本机运行，不收集、不上传任何数据。</sub></p>
</div>

---

## 为什么需要它

| 常见症状 | 根因 | 启动器怎么处理 |
| --- | --- | --- |
| `workspace routing discovery failed`、`ERR_CONNECTION_CLOSED`、`chatgpt_pubsub_connection_failed` | Electron 渲染进程会走系统代理，但 Rust 后端 `codex.exe` 未继承 `HTTP_PROXY` / `HTTPS_PROXY` 时尝试直连 `chatgpt.com` | 启动前注入 `HTTP_PROXY` / `HTTPS_PROXY` / `NO_PROXY` |
| 一个对话能打开，切换其他对话提示“无法加载工作空间设置，请重试以继续聊天” | 部分请求直连超时，或代理规则把 `chatgpt.com` 误判为直连 | 注入代理环境变量，并附 Clash 分流修复示例 |
| 点了带代理的快捷方式仍然不生效 | 旧 Codex 实例还在托盘/后台运行，只是被调到前台，拿不到新环境变量 | 先温和关闭窗口，再强制结束残留进程并确认清零 |
| Codex 更新后启动器失效 | 新增 Session 0 系统服务、子进程，或安装入口路径随版本变化 | 跳过 Session 0、按进程树识别子进程、动态探测入口 |
| Clash 日志出现 `dial DIRECT (match GeoIP/cn) ... chatgpt.com:443 i/o timeout` | 订阅规则 `GEOIP,CN,DIRECT` 把解析到国内 IP 的 `chatgpt.com` 送去直连 | 在 `prepend` 中加入 OpenAI 域名强制走代理组 |

---

## 核心功能

| | |
| --- | --- |
| **多级代理回退链**<br>按 `-ProxyUrl` → Windows 系统代理（WinINET 注册表）→ 继承的 `HTTP(S)_PROXY` / `ALL_PROXY` → 无静态代理依次解析，不写死端口号。 | **HTTP + SOCKS + IPv6**<br>支持 HTTP 代理与尽力而为的 SOCKS（`ALL_PROXY`）；支持 `http://user:pass@host:port` 和 `http://[::1]:7897`。 |
| **端口可达性检查**<br>启动前校验代理端口 TCP 可达；`NO_PROXY` 自动合并默认本地网段、既有变量和系统“忽略代理”列表。 | **干净的进程重启**<br>结束当前用户会话内的旧 Codex 进程（含托盘驻留、子进程），跳过 Session 0 系统服务；可用 `-NoCleanup` 关闭。 |
| **自动探测入口**<br>依次查找 WindowsApps 别名与 `OpenAI.Codex` 安装包内的 `app\ChatGPT.exe` / `app\Codex.exe`。 | **启动后日志自检**<br>递归扫描 `%LOCALAPPDATA%\Codex\Logs` 最新日志，检查 `hasAccount=true` 与 `workspace routing discovery failed`。 |
| **只读诊断模式**<br>`-Diagnose` 输出 Codex 版本、入口、代理解析、匹配进程、上次/当前出口 IP 与日志目录，方便反馈 Issue。 | **日志与凭据安全**<br>日志写入 `src\logs\launcher.log`，代理 URL 中的账号密码自动打码为 `***@`。 |
| **固定快捷方式图标**<br>`Install-Shortcut.ps1` 一键创建桌面快捷方式，图标存放在项目内，不受 WindowsApps 版本目录变化影响。 | **节点变更确认**<br>启动前通过代理查询当前出口 IP 并与上次记录比对；节点不一致时弹窗提醒，默认不启动，只有用户点击“是”确认后才用新节点启动。 |
| **Clash 规则示例**<br>附带 Clash Verge / Mihomo 的 OpenAI 域名分流增强示例，直接解决直连超时问题。 | **换节点流程**<br>建议先完全退出 Codex → 切换节点 → 再启动；启动时若检测到出口 IP 变化会要求二次确认。 |

---

## 快速开始

> **适用环境**：Windows 10 / 11 · Windows PowerShell 5.1 或 PowerShell 7+ · 已安装 Codex 桌面版（Microsoft Store：`OpenAI.Codex`）· 可用的本地 HTTP/mixed 代理，或 TUN/VPN 透明代理。

### 1. 创建桌面快捷方式

```powershell
# 默认名称：Codex (System Proxy)
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\Install-Shortcut.ps1

# 自定义名称 / 覆盖已有快捷方式
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\Install-Shortcut.ps1 -ShortcutName "Codex（系统代理）" -Force
```

### 2. 双击快捷方式启动

之后每次双击桌面快捷方式即可，脚本自动完成：**先清理旧 Codex 进程 → 代理解析与自检 → 节点变更检测 → 注入代理 → 启动 Codex → 日志确认**。

> 启动器会**先完全退出旧 Codex 进程**，再解析代理和检测节点，避免代理已经切换到新节点时，旧会话继续通过新节点发送请求。

```powershell
# 也可以直接运行双击入口
.\src\Start-CodexWithSystemProxy.cmd
```

首次启动会记录当前节点出口 IP 到 `src\logs\last-node.json`，不弹窗；之后每次启动都会重新查询当前出口 IP：

- 与上次一致：直接继续启动
- 与上次不一致：弹出「节点变更确认」窗口，显示上一次 IP、本次 IP 和记录时间
  - 点击 **是**：使用新节点继续启动，并更新记录
  - 点击 **否** 或关闭窗口：取消启动（默认按钮为“否”）；旧 Codex 已经提前退出，不会继续挂在新节点上
- 无法查询出口 IP（网络/接口异常）：日志记录 WARN 并跳过本次比对，不阻塞启动
- 需要临时关闭检测：加 `-SkipNodeCheck`；重新建立基线可删除 `src\logs\last-node.json`

### 3. 出问题先诊断

```powershell
# 只读诊断：不杀进程、不启动
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\Start-CodexWithSystemProxy.ps1 -Diagnose
```

---

## 支持的代理

启动器不绑定 Clash，任何能在本机提供端口并开启 Windows“系统代理”的软件都可以用。

| 代理类型 / 场景 | 支持情况 | 说明与注意点 |
| --- | --- | --- |
| Clash Verge Rev / Mihomo / Clash for Windows | 支持 | `mixed-port`（Verge 默认 7897，CFW 常见 7890）是 HTTP+SOCKS 混合端口，直接开启“系统代理”即可，脚本自动读取端口，不写死端口号 |
| FlClash / v2rayN / NekoBox / NekoRay / sing-box GUI | 支持 | 打开“系统代理”并确认其本地端口为 **HTTP 或 mixed** 类型即可；各软件默认端口不同（常见 7890 / 10808 / 10809 / 2080），脚本从注册表读取，无需改脚本 |
| 企业 / 校园 HTTP 代理（含认证） | 支持 | 用 `-ProxyUrl "http://user:pass@host:port"` 显式指定；日志会自动把凭据打码成 `***@`。注意凭据会出现在快捷方式参数或命令历史中，公用电脑慎用 |
| Clash TUN、v2rayN TUN、sing-box TUN、WireGuard、VPN | 支持（无需注入代理） | 这类模式在系统网络层接管流量，通常不会设置系统 HTTP 代理。启动器检测不到静态 HTTP 代理时会**清空代理变量后直接启动**（避免继承到已失效的旧代理变量）；如想强制报错可加 `-RequireProxy` |
| 仅 SOCKS 端口（如纯 Shadowsocks、`socks=127.0.0.1:1080`） | 部分支持 | 脚本会设置 `ALL_PROXY=socks5h://...` 并给出警告。Codex 的 Rust/Electron 组件对 SOCKS 支持不保证，推荐改用软件提供的 **HTTP/mixed 端口** 或开启 TUN |
| 仅 PAC（自动配置脚本）、自动检测代理 | 需注意 | 脚本不会求值 PAC；检测到 `AutoConfigURL` 时会按无代理方式启动并警告。请在代理软件里改为固定端口系统代理，或用 `-ProxyUrl` 指定 |
| 代理需要管理员权限 / 监听在别的网段 / 远程代理 | 需注意 | TCP 只做可达性检查，不验证上游是否能访问 OpenAI；远程代理需确保防火墙允许且 `NO_PROXY` 不冲突 |

### 通用注意点

1. **`HTTPS_PROXY` 的值应是 `http://127.0.0.1:端口`，不是 `https://...`**
   绝大多数本地代理对 HTTPS 的处理方式是 HTTP CONNECT 隧道；把 `HTTPS_PROXY` 设成 `https://` 会变成对代理端口再发起 TLS，通常会握手失败。脚本已统一写成 `http://host:port`。
2. **端口必须可达，但可达不等于能上 OpenAI**
   脚本只检测 TCP 端口。能否访问 `chatgpt.com` 还取决于节点可用性、Clash 规则（见下节）和系统时间。启动后的日志自检会检查 `hasAccount=true` 和 `workspace routing discovery failed`。
3. **`NO_PROXY` 合并而不是覆盖**
   默认包含 `localhost,127.0.0.1,::1,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16`，并合并已有的 `NO_PROXY` 与 Windows 系统代理的“忽略以下开头的地址”（`<local>` 转成 `localhost,127.0.0.1,::1,*.local`）。不要删除本地回环，否则本地服务会被送进代理。
4. **IPv6 地址写法**
   用方括号即可，例如 `-ProxyUrl "http://[::1]:7897"`。
5. **不要再写死 7897**
   脚本每次启动都重新读取系统代理；如果代理端口变了，只需在代理软件里重新开启系统代理，或传 `-ProxyUrl`。
6. **凭据安全**
   `-ProxyUrl` 中如带账号密码，日志会打码；但快捷方式参数、PowerShell 历史记录中仍可能是明文。更推荐本机无认证回环代理。
7. **环境变量只注入子进程**
   脚本不修改系统/用户级环境变量，不影响其他软件，也不会在退出后残留。

---

## Codex 更新适配

Codex 是闭源、自动更新的应用，启动器无法控制它，只能**减少对内部实现的假设**并让失败模式可降级。本项目已采用：

| 更新可能带来的变化 | 旧版启动器的脆弱点 | 现在的做法 |
| --- | --- | --- |
| 新增常驻系统服务（如 `codex-windows-sandbox-service`） | 按 `codex-*` 名字匹配，试图杀系统服务失败并卡住启动 | **直接跳过 Session 0（服务会话）进程**；即使服务改名也不会误杀，另保留 `-ExcludeProcessNames` 兜底 |
| 新增/改名的子进程（`node_repl`、`codex-code-mode-host` 等） | 只按固定名字列表匹配，容易漏 | 以 `ChatGPT`/`codex`/包路径匹配主进程后，**沿进程树补入 Codex 自己的子进程**；并限制子进程名/路径，避免误伤 `conhost`、通用 `node` 等 |
| 安装路径随版本号变化（`WindowsApps\OpenAI.Codex_<版本>`） | 图标、入口写死旧版本路径 | 入口依次尝试 WindowsApps 别名与 `Get-AppxPackage OpenAI.Codex` 安装目录下的 `app\ChatGPT.exe` / `app\Codex.exe`；快捷方式图标改为项目内固定 `.ico` |
| 日志目录/日期规则变化（新版本按 UTC 日期建目录） | 按本地日期目录查找导致自检误报 | 不再拼日期目录，直接递归扫描 `%LOCALAPPDATA%\Codex\Logs` 下最近修改的 `*.log` |
| 日志字段变化（`hasAccount=true` 等未公开字段） | 把日志检查当硬性成功条件 | 启动后检查只作为 **best-effort 提示**：命中即“自检通过”，超时只给 WARN，不影响启动；可用 `-NoPostCheck` 关闭 |
| 应用内自动更新后自行重启 | 新进程可能脱离带代理的旧进程树，环境变量丢失 | 更新后重新双击一次“系统代理”快捷方式即可（脚本会自动结束无代理实例再启动）；长期方案见下 |

<details>
<summary><strong>更新后如果发现启动器失效，优先这样做</strong></summary>

1. 运行 `...\Start-CodexWithSystemProxy.ps1 -Diagnose`，检查：
   - 是否能识别到 Codex 版本与入口；
   - 匹配到的进程是否符合预期（不应包含系统服务、`conhost` 等）；
   - 代理解析结果与端口可达性。
2. 看 `src\logs\launcher.log` 最后几行报错。
3. 临时绕过：如果新版 Codex 已支持系统代理/环境变量，或你使用的是 TUN 模式，可直接 `-NoProxy` 启动，或先手动 `setx HTTP_PROXY http://127.0.0.1:7897`（用户级环境变量，对所有程序生效）作为过渡。
4. 如果 Codex 新增了无法识别的进程名，可用 `-ExtraProcessNames` 临时补充，并提 Issue 更新默认规则。

</details>

<details>
<summary><strong>更彻底的长期方案（可选）</strong></summary>

- **TUN / 虚拟网卡 / 全局透明代理模式**：由代理软件在网络层接管，不依赖任何进程环境变量，Codex 怎么更新都不受影响；代价是通常需要管理员权限、会影响整机流量。如果代理软件支持 TUN，这是对自动更新最免疫的方案。
- **用户级环境变量**：`setx HTTP_PROXY http://127.0.0.1:7897` / `setx HTTPS_PROXY ...`，任何入口启动 Codex 都生效；代价是所有命令行/开发工具都会走代理，且代理未启动时可能出现莫名其妙的连接失败，所以本项目默认不这么做。
- **关闭应用内自动更新**（若版本提供该选项）：由用户手动更新并在更新后重跑启动器；不推荐长期停更，仅作为排障手段。

</details>

---

## 参数

### `Start-CodexWithSystemProxy.ps1`

| 参数 | 默认值 | 说明 |
| --- | --- | --- |
| `-ProxyUrl` | 自动检测 | 显式指定代理：`http://127.0.0.1:7897`、`127.0.0.1:7897` 或 `socks5h://127.0.0.1:1080` |
| `-NoProxy` | 关 | 不使用任何代理变量（TUN / VPN / 直连场景），与 `-ProxyUrl` 冲突 |
| `-RequireProxy` | 关 | 未检测到可用代理时报错退出，而不是回退为无代理启动 |
| `-ExecutablePath` | 自动探测 | Codex 启动入口 |
| `-LogPath` | `src\logs\launcher.log` | 日志路径 |
| `-NodeStatePath` | `src\logs\last-node.json` | 上一次节点出口 IP 记录文件 |
| `-NodeCheckTimeoutSeconds` | `8` | 每次出口 IP 查询的超时秒数 |
| `-SkipNodeCheck` | 关 | 跳过启动前的节点变更检测 |
| `-NoLaunch` | 关 | 只做自检和清理，不启动 Codex |
| `-NoPostCheck` | 关 | 跳过启动后的日志检查 |
| `-PostCheckTimeoutSeconds` | `25` | 等待账号就绪日志的秒数 |
| `-NoCleanup` | 关 | 跳过退出旧进程（注意：已运行的旧实例不会获得新代理环境变量） |
| `-Diagnose` | 关 | 只读诊断，不杀进程、不启动 |
| `-Quiet` | 关 | 不在控制台输出（日志文件仍写入） |
| `-ExtraProcessNames` | 空 | 额外视为 Codex 进程并需要关闭的进程名（不含 `.exe`） |
| `-ExcludeProcessNames` | `codex-windows-sandbox-service` | 永远不关闭的进程名 |

退出码：`0` 成功；`1` 自检或启动失败（详见日志）；`2` 节点已变化但用户未确认，已取消启动。

### `Install-Shortcut.ps1`

| 参数 | 默认值 | 说明 |
| --- | --- | --- |
| `-ShortcutName` | `Codex (System Proxy)` | 快捷方式名称（不含 `.lnk`） |
| `-ShortcutPath` | 桌面 + 名称 `.lnk` | 直接指定完整快捷方式路径 |
| `-Force` | 关 | 覆盖已有快捷方式 |

---

## 工作流程

```text
解析代理：-ProxyUrl → Windows 系统代理 → 已有 HTTP(S)_PROXY/ALL_PROXY → 无代理
        │
        ├─ HTTP 代理 ──▶ TCP 端口可达？ ── 否 ──▶ 报错退出
        │                 │ 是
        │                 ▼
        │           设置 HTTP_PROXY / HTTPS_PROXY / NO_PROXY
        ├─ SOCKS ─────▶ 设置 ALL_PROXY（尽力而为，带警告）
        └─ 无代理 ────▶ 清空代理变量后直接启动（TUN/VPN/直连，带警告）
                          │
                          ▼
查找当前用户会话内的 Codex 进程（跳过 Session 0 服务，含子进程）
                          │
                          ▼
先温和关闭窗口，再强制结束残留进程并确认清零
                          │
                          ▼
自动探测 Codex 入口并启动
                          │
                          ▼
递归扫描最新会话日志（FileShare.ReadWrite 只读）
        │
        ├─ hasAccount=true ─────────▶ 自检通过
        ├─ workspace routing discovery failed ─▶ 警告代理链路异常
        └─ 超时 ─────────────────────▶ 提示手动确认（不影响启动）
```

---

## 关于 Clash 规则（直连超时问题）

如果启动器自检通过、账号也能读到，但部分对话仍提示“无法加载工作空间设置”或频繁断连，请检查 Clash 日志：

```text
dial DIRECT (match GeoIP/cn) ... chatgpt.com:443 error: dial tcp ...:443: i/o timeout
```

这说明 `chatgpt.com` 命中了 `GEOIP,CN,DIRECT` 被送去直连。按 [`docs/clash-verge-openai-rules.yaml`](docs/clash-verge-openai-rules.yaml) 把 OpenAI 相关域名在 `prepend:` 里强制指向你的代理组，保存并**重启 Clash Verge**生效。

验证方法：Clash 日志中出现 `match DomainSuffix(chatgpt.com) using <你的代理组>`，不再出现 `dial DIRECT ... chatgpt.com`。

---

## 常见问题

### 双击快捷方式后窗口一闪而过，Codex 没打开？

查看 `src\logs\launcher.log` 最后几行；失败时 cmd 窗口会停住并提示日志路径。常见原因：系统代理已开但端口不可达、代理软件没启动、旧进程无法退出。

### 日志提示“25 秒内未确认到账号就绪日志”？

这只是警告，启动本身通常已完成。可能是首次启动较慢、未登录，或 Codex 新版本改了日志字段。检查 `%LOCALAPPDATA%\Codex\Logs\` 最新日志中是否有 `hasAccount=true`。

### 我用的是 TUN 模式 / WireGuard，没有系统代理端口？

默认会用无代理方式启动（会清空继承的代理变量），无需额外参数；如果希望没检测到代理就报错，加 `-RequireProxy`。

### Codex 更新后快捷方式图标变白？

旧版快捷方式把图标指向 `WindowsApps\OpenAI.Codex_<版本>`，更新后旧目录消失。本项目的 `Install-Shortcut.ps1` 把图标指向项目内固定的 `src\assets\codex-proxy.ico`，不再受更新影响；旧快捷方式用 `-Force` 覆盖即可。

### 会杀错进程吗？

脚本跳过 Session 0 系统服务，只按 `ChatGPT` / `codex` / `codex-*` / `node_repl`、可执行文件位于 `OpenAI\Codex` 或 `WindowsApps\OpenAI.Codex_*` 的规则匹配，以及这些进程的子进程中名字/路径符合 Codex 特征者；`conhost`、通用 `node` 等无关进程不会被加入。可用 `-ExtraProcessNames`、`-ExcludeProcessNames` 调整。

---

## 目录结构

```text
.
├─ src/
│  ├─ Start-CodexWithSystemProxy.ps1   # 主程序（PowerShell 5.1+）
│  ├─ Start-CodexWithSystemProxy.cmd   # 双击入口（供快捷方式调用）
│  ├─ Install-Shortcut.ps1             # 创建/更新桌面快捷方式
│  ├─ assets/
│  │  ├─ codex-proxy.ico               # 快捷方式固定图标
│  │  ├─ codex-proxy.png               # README 图标（浅色主题）
│  │  └─ codex-proxy-white.png         # README 图标（深色主题）
│  └─ logs/                            # 运行日志与 last-node.json（Git 忽略）
├─ docs/
│  └─ clash-verge-openai-rules.yaml    # Clash 规则增强示例
├─ _backup/                            # 本地原始备份（Git 忽略）
├─ CHANGELOG.md
├─ LICENSE
└─ README.md
```

---

## 兼容性与限制

- 已在 Windows 11 + Codex 桌面版 `26.1218.20922.0`（2027-01-02）上验证。
- 启动后检查依赖 Codex 未公开的内部日志字段（`hasAccount=true`、`workspace routing discovery failed`），仅作 best-effort 提示。
- 节点变更检测以当前出口 IP 作为节点指纹：通过 `curl.exe` 经当前代理访问 `https://api.ipify.org`（失败回退 `https://ipinfo.io/ip`）。同一 IP 的不同节点不会触发提醒；动态节点出口 IP 变化会触发提醒；查询失败时日志记录 WARN 并跳过比对。
- 仅支持 Windows（依赖 WinINET 系统代理注册表、PowerShell、`WScript.Shell`；节点检测需要系统自带的 `curl.exe`）。
- 不会修改系统/用户级环境变量，也不会常驻后台。
- 不评估 PAC 脚本；SOCKS 仅尽力而为。

---

## 贡献

欢迎提交 Issue / Pull Request：适配新版 Codex 进程名、改进日志判断、补充更多代理软件说明等。提交问题时建议附上 `-Diagnose` 输出（注意隐去个人路径/代理凭据）。

## 许可证

[MIT](LICENSE)

---

## English

A small Windows launcher for the Codex desktop app. It detects the Windows system proxy (or takes an explicit / no-proxy mode), compares the current egress IP with the previous launch and asks for confirmation when the proxy node changed, cleanly restarts stale Codex processes, injects proxy environment variables, and verifies startup via local logs.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\Install-Shortcut.ps1
```