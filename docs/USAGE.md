# BurnMeter 使用与配置指南

[Windows](#windows) · [macOS](#macos) · [安装与卸载](INSTALL.md) · [返回首页](../README.md)

## Windows

点击任务栏火焰打开「剩余额度」，点击齿轮或按 `Ctrl+,` 进入设置，向下滚动到「额度与余额接口」。每个渠道都能独立启用、测试和保存。只想看其中一项时，关闭其他渠道即可。

### Antigravity 订阅余量

1. 在「Antigravity」中保持启用，先将 CLI 路径留空。已安装的官方 CLI 可直接使用。只有桌面版时，可按 [Google 官方说明](https://antigravity.google/docs/getting-started/?tab=cli)安装 CLI。
2. 点击「测试读取」。如果提示登录，点击「登录 Antigravity」或「登录 Antigravity 并读取额度」，在 Google 官方登录流程里选用与桌面版相同的订阅账号。无需把登录令牌或密码填进 BurnMeter。
3. 保存并返回首页，查看 Gemini Models、Claude and GPT models 的每周和 5 小时剩余百分比。悬停可查看本地重置时间。用桌面版 **Settings → Models & Usage** 对照同一账号的数值。

**Windows v1.1.1 的自动识别顺序**

- 手填的可执行文件路径优先。留空时先检查 `%LOCALAPPDATA%\agy\bin\agy.exe`。
- 接着检查 Windows 下载目录中的 `cli_windows_x64.exe`。此方式只接受预先核验的 Google Windows x64 CLI 1.6.4，每次启动前比对文件大小和 SHA-512。文件可以保留原名，移走后将无法按此路径发现。
- 未找到下载文件时，继续检查常用安装位置和 `PATH`。如果下载目录有同名的其他版本，校验失败后不会运行它。请直接指定已安装的可信 `agy.exe`，不要选择桌面程序 `Antigravity.exe`。

BurnMeter 调用 [`agy usage --json`](https://antigravity.google/docs/cli/commands/usage/)，等待查询结果最长约 18 秒。该命令需要支持查看额度的账号，Gemini API Key 登录不支持此查询。若出现目录权限错误，请在已登录的 Windows 用户桌面中启动程序，并确认该账号可写入自己的 CLI 配置目录。

### Codex 订阅余量

- 使用已登录的 `codex.exe`。自动查找失败时指定可执行文件完整路径，不能填 `.cmd` 或 `.ps1`。点击「测试读取」，检查返回来源和时间。
- 打开额度页时，BurnMeter 检查最近修改的 24 份会话日志，并在页面停留期间每 3 秒检查更新。默认目录为 `%USERPROFILE%\.codex\sessions`，也支持 `CODEX_HOME` 下的 `sessions` 和设置页指定的目录。
- 支持 `.jsonl` 和带解压长度的单帧 `.jsonl.zst`。单个压缩文件上限为 64 MiB，解压后上限为 128 MiB。早于最近一次 `auth.json` 修改时间的本地快照会被隐藏，减少账号切换后误显示旧数据的风险。
- 打开页面且距上次尝试达到 60 秒、额度窗口到期或手动刷新时，可通过 `codex app-server` 短连接查询。支持 5 小时、每周和 30 天窗口，具体取决于账号返回的数据。
- 「待更新」表示窗口已过期。「—」表示未返回该字段。显示「上次记录」时，请查看时间戳，按 `Ctrl+R` 重试。

### DeepSeek 和自定义余额

DeepSeek 默认使用 `https://api.deepseek.com/user/balance`。密钥优先取自本机保存的配置。只有使用默认地址且没有已存密钥时，才读取 `DEEPSEEK_API_KEY`。选择参考模型和时段后，点击「测试连接」核对币种和余额，再保存。

添加自定义接口时填写名称、GET 地址、可选 Bearer 密钥、数值字段路径、单位和除数。例如响应为 `{"data":{"available_balance":12345}}`，金额以分为单位，就填 `data.available_balance`、`CNY` 和 `100`，预览应为 ¥123.45。若接口只返回累计充值额或用量，请勿将其作为剩余余额。

- 仅允许 HTTPS 或本机回环 HTTP。URL 不能包含账号密码、查询参数或片段，程序不会自动跟随重定向。
- Windows 使用 DPAPI 按当前用户、渠道 ID 和完整地址保护密钥，密文保存在 `%LOCALAPPDATA%\BurnMeter\settings.json`。更换目标地址后需确认并按需重新输入密钥。换电脑或 Windows 用户时请重新配置。
- 遇到 401 或 403 时先检查密钥和权限。遇到 429 时请等待接口指定的冷却时间。

### 消耗统计、通知与快捷键

「消耗统计」读取以下目录中各会话的 `.system_generated\logs\transcript.jsonl`，仅汇总 Antigravity 的 `PLANNER_RESPONSE` 用量。Codex 只提供额度数据。若开启了 App 和 CLI 监听仍显示零，请检查当天是否有日志、来源筛选是否正确。

| 来源 | Windows 默认目录 |
| --- | --- |
| App | `%USERPROFILE%\.gemini\antigravity\brain` |
| CLI | `%USERPROFILE%\.gemini\antigravity-cli\brain` |

- **燃速与费用**　取近 1 分钟和近 5 分钟每分钟平均值中较大者，超过 120 秒没有新记录时待机。「净新增」计输入和输出，「总吞吐」另含缓存读取。参考价格可在「设置 → 数据源与定价」调整，单位为每百万 Token 的美元价格。手动改动 `%LOCALAPPDATA%\BurnMeter\pricing.json` 后点击重新加载。
- **图表与预算**　悬停查看每分钟用量，点击模型行筛选曲线，再点一次取消。5 小时滚动预算是本地提醒阈值。可开启 85% 和 100% 越线通知，也可开启持续高燃速提醒。通知受 Windows 通知设置影响。
- **托盘与试烧**　悬停火焰可查看燃速和费用。在统计页底部开启「试烧」预览动画，选择「关」恢复真实数据。收起面板后，本地日志监听可继续更新图标，停止定时查询远程额度。

| 快捷键 | 面板内操作 |
| --- | --- |
| `Ctrl+R` | 刷新额度或重新检查本地统计 |
| `Ctrl+,` | 打开设置或返回主面板 |
| `Esc` | 返回上一级或收起主面板 |
| `Ctrl+Q` | 退出 BurnMeter |

## macOS

启动 BurnMeter 后，点击 macOS 菜单栏右上角的火焰图标即可展开监控弹窗。

---

### 1. 界面结构

弹窗顶栏固定提供两个快捷操作：
- **刷新按钮（`⌘R`）**：在「剩余额度」页触发多源额度刷新；在「消耗统计」页重新扫描本地日志。
- **设置按钮（`⌘,`）**：进入应用内设置面板。

顶栏下方通过分段控件在两个主页面之间切换：**剩余额度**（默认）与 **消耗统计**。

---

### 2. 配置额度与余额接口（设置 → 额度与余额接口）

v1.1.0 将所有额度/余额源收敛到 **设置 → 额度与余额接口** 列表中（对标 macOS 系统设置 Inset Grouped 二级页面风格）。每行展示渠道名称、当前状态与箭头 `>`，点击即可进入对应的二级详情页。

#### 2.1 Antigravity（本地 CLI）
- **启用开关**：关闭后将隐藏该渠道且不再调用 `agy`。
- **`agy` 路径**：默认留空自动探测（如 `/Applications/Gemini.app/Contents/Helpers/agy` 或 `PATH`）；如需指定其他安装路径，可手动填写绝对路径。
- **测试读取**：立即按需执行一次 `agy usage --json` 校验分组解析结果。
- **主面板展示**：`Gemini Models` 与 `Claude and GPT models` 的 **每周 / 5 小时** 剩余百分比与倒计时（悬停可查看精确本地重置时间）。

#### 2.2 Codex（本地日志 + `app-server` 实时刷新）
- **启用开关**：关闭后隐藏该渠道并停止刷新。
- **`codex` 路径**：默认留空自动探测 `PATH` 或 `/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex`，也可手动覆盖。
- **会话日志目录**：默认读取 `~/.codex/sessions`。
- **测试读取**：验证当前路径与日志/RPC 读取是否正常。
- **刷新机制（双通道）**：
  - 弹窗打开时每 3 秒增量读取本地 `~/.codex/sessions` 中的 `token_count.rate_limits`（`limit_id = codex`）。
  - 打开弹窗且距上次更新 `≥ 60s`、任一窗口 `reset <= now` 到期，或点击手动刷新（`⌘R`）时，通过 `codex` 二进制短连接调用 `app-server` JSON-RPC 拉取最新快照（5s 超时，读完立即关闭 stdin 并回收子进程，零僵尸进程）。
- **额外额度显示**：严格区分 `0`（来源明确返回 0）与 `—`（来源未提供该字段）。

#### 2.3 DeepSeek（官方余额 API）
- **启用开关**：关闭后不再发起任何请求。
- **接口地址**：默认为 `https://api.deepseek.com/user/balance`。若使用中转或本地代理，可改为其他 `https://` 地址（或 `http://127.0.0.1` / `http://localhost`）。
- **API Key（钥匙串）**：
  - 粘贴 `sk-...` 并点击 **保存**，密钥以 `WhenUnlockedThisDeviceOnly` 写入 macOS 钥匙串（`com.burnmeter.deepseek`）。
  - 仅使用官方地址且钥匙串中未保存密钥时，才会以环境变量 `DEEPSEEK_API_KEY` 兜底；同时存在时钥匙串优先。
- **参考折算模型与时段**：可切换 `deepseek-flash` / `deepseek-v4-pro` 及 `自动峰谷 / 空闲 / 高峰`（Asia/Shanghai 工作日 `09:00–12:00`、`14:00–18:00` 为高峰，其余为空闲）。主行展示真实货币余额（CNY / USD 分开显示，不强套百分比进度条），分割线下方次级字号显示折算参考 Token 数。
- **测试连接**：按需发一次请求并显示解析结果与错误详情。

#### 2.4 自定义余额接口（`+ 添加自定义接口…`）
适用于任何支持 `GET <URL>` + `Authorization: Bearer <Key>` 并返回 JSON 数值余额的第三方模型平台或中转站：

1. **名称**：在主面板展示的名称（如 `Moonshot`、`OpenRouter`）。
2. **接口地址**：仅允许 `https://`（本地代理允许 `http://127.0.0.1` / `http://localhost`）；**禁止**在 URL 中包含用户名、密码、`?query=` 参数或 `#fragment`。
3. **API Key**：按条目 ID 与完整接口地址隔离保存在 macOS 钥匙串（`com.burnmeter.provider`）。
4. **JSON 路径**：使用点分路径定位余额字段，例如 `data.available_balance`。
5. **单位**：可选 `CNY (¥)`、`USD ($)`、`Credits`、`Tokens`。
6. **除以系数**：默认为 `1`。若接口返回的是微单位/整数额度（例如 OneAPI 的 `quota`），填写除数（如 `500000`）即可自动换算。

常见开放接口示例（请先点击 **测试连接** 确认返回值符合预期）：
- **Moonshot / Kimi**：`https://api.moonshot.cn/v1/users/me/balance`，路径 `data.available_balance`，单位 `CNY`，除数 `1`
- [OpenRouter 官方接口](https://openrouter.ai/docs/api/api-reference/credits/get-remaining-credits)分别返回累计购买额和用量。请勿把 `data.total_credits` 当作余额。BurnMeter 只读取单个数值字段，需使用直接提供剩余额度的接口。
- **SiliconFlow**：`https://api.siliconflow.cn/v1/user/info`，路径 `data.totalBalance`，单位 `CNY`，除数 `1`
- **OneAPI / NewAPI**：`https://<your-domain>/api/user/self`，路径 `data.quota`，单位 `USD`，除数 `500000`（视站点倍率调整）

#### 2.5 凭证与地址变更安全规则
- **更换域名/端口**：编辑接口地址后，草稿密钥会被清空，旧测试结果立即失效；必须勾选 **确认使用 `<scheme>://<host>[:port]`** 并重新输入 API Key 才能测试或保存，防止旧密钥被误发至新域名。
- **禁止自动跳转**：余额请求禁止跟随 HTTP `301/302/303/307/308` 重定向，防止密钥泄露给跳转目标。
- **钥匙串失败保护**：若钥匙串保存、清除或删除失败，应用会保留原有配置/状态并在界面以红字提示错误，不会误报成功。
- **失败隔离**：单个渠道失败或超时不会拖慢其他源刷新；未启用或返回 HTTP `401` 的渠道停止后台重试。

---

### 3. 剩余额度页状态与颜色语义

- **正常（`≥ 20%`）**：中性石墨色进度条与 `.primary` 文字。
- **偏低（`0% < x < 20%`）**：系统橙色提醒。
- **耗尽（`0%`）**：显示 `已用尽 0%`（系统红色，仅留中性空槽）。
- **过期（重置时间已过）**：显示 `待更新`，避免误报耗尽。
- **离线 / 失败**：保留上次成功记录，并在组外时间戳标明状态（如 `上次记录 HH:mm · 离线`）；若遇到 HTTP `401`，清除缓存并提示检查 Key；遇到 HTTP `429` 遵循 `Retry-After`（默认 120s）冷却退避。

---

### 4. 消耗统计页

- **实时燃速与今日预估**：主数值显示当前 `tok/min`（取 `max(1m, 5m)` 避免瞬时骤降），右侧显示按参考 API 单价折合的今日预估费用；次行显示缓存命中率与缓存节省费用。
- **近 60 分钟趋势图**：支持鼠标悬停查看任意一分钟的 Token 消耗；点击下方任意模型行可仅高亮筛选该模型的趋势曲线，再次点击取消筛选。
- **5 小时滚动窗口**：实时展示当前口径下的 5h 预算占用，并在 `85%` 处标有刻度线（`80%–99%` 转橙、`≥ 100%` 转红）。
- **底栏控制**：
  - `来源`：筛选 `全部 / App / CLI` 本地日志。
  - `试烧`：切换模拟档位预览菜单栏火焰微动画效果（退出后恢复真实数据）。
  - 电源图标（`⌘Q`）：退出 BurnMeter。

---

### 5. 其他设置选项

- **通用与显示**：
  - 菜单栏显示模式（仅火焰 / 火焰 + 数值 等）
  - **开机自动启动**（通过 `SMAppService.mainApp` 注册，需从 `.app` 启动）
  - **5h 预算越线通知**（`85% / 100%` 及持续高燃速通知，支持发送测试通知）
- **口径与阈值**：
  - 切换 **净新增**（`input + output`，默认）与 **总吞吐**（含 `cache_read`），两套阈值互不串档。
  - 可自定义 `5h 预算`、`Cruise 上限`、`Boost 上限`、`Heavy Turn` 阈值，或一键重置当前预设。
- **数据源与定价**：
  - 分别开关 App / CLI 日志监听。
  - **编辑模型定价…**：应用内图形化编辑并原子保存至 `~/Library/Application Support/BurnMeter/pricing.json`。
  - **打开 pricing.json**：直接用系统编辑器修改自定义单价。

---

### 6. 快捷键速查

| 快捷键 | 功能 |
| :--- | :--- |
| `⌘R` | 刷新当前页面数据（额度页强制刷新 / 统计页重扫日志） |
| `⌘,` | 打开设置 / 返回主面板 |
| `⌘Q` | 退出 BurnMeter |
