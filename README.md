# BurnMeter

一款原生 macOS 菜单栏工具（SwiftUI + `MenuBarExtra`），用于在一处克制、安静地查看 **Antigravity**、**Codex** 订阅限额、**DeepSeek** 账户余额、**自定义余额接口**，以及本地实时 Token 消耗速率与预估账单。

设计语言对标 macOS 控制中心 / 系统设置（Inset Grouped）：中性毛玻璃层级、`SF Pro` 等宽数字排版、无花哨装饰；日常以黑白灰呈现，仅在低余量或高负荷时使用克制的系统语义色提醒。

---

## 1. 软件介绍与核心特性

- **多源剩余额度（默认首页）**：同屏查看 Antigravity（Gemini / Claude and GPT 两组四窗口）、Codex（5h / 每周双窗口 + 额外额度）、DeepSeek（官方货币余额与分币种/峰谷折算参考）以及任意兼容 `GET` JSON 的自定义余额接口。
- **Codex 实时刷新（v1.1.0）**：除增量读取本地 `~/.codex/sessions` 日志外，支持按需通过官方 `codex app-server` 短连接拉取最新限额快照，读完即回收子进程，无后台常驻。
- **统一接口设置（v1.1.0）**：设置页内采用 macOS 原生二级列表管理所有额度/余额源，支持自定义 CLI 路径、日志目录、自定义余额 API 地址与 **测试连接** 实时预览。
- **实时消耗统计**：菜单栏四档火焰微动画实时反映当前燃速；弹窗内提供近 60 分钟趋势图、5 小时滚动预算与模型分布。
- **原生轻量体验**：仅占菜单栏右上角一个小图标（`LSUIElement = true`，无 Dock 图标），遵循系统深浅色与减弱动态效果（Reduce Motion）。
- **安全与隐私克制**：不采集遥测、无后台静默轮询；API Key 按渠道与目标地址隔离保存在 macOS 钥匙串中，禁止 URL 携带密钥参数，禁止 HTTP 3xx 自动重定向。

### 截图预览（Light / Dark）

| 页面 | 浅色模式 | 深色模式 |
| :--- | :---: | :---: |
| 剩余额度 | ![Quota Light](docs/images/quota-light.png) | ![Quota Dark](docs/images/quota-dark.png) |
| 消耗统计 | ![Stats Light](docs/images/stats-light.png) | ![Stats Dark](docs/images/stats-dark.png) |
| 额度与余额接口 | ![Providers Light](docs/images/settings-providers-light.png) | ![Providers Dark](docs/images/settings-providers-dark.png) |
| DeepSeek 接口详情 | ![DeepSeek Detail Light](docs/images/provider-detail-deepseek-light.png) | ![DeepSeek Detail Dark](docs/images/provider-detail-deepseek-dark.png) |
| 自定义接口详情 | ![Custom Detail Light](docs/images/provider-detail-custom-light.png) | ![Custom Detail Dark](docs/images/provider-detail-custom-dark.png) |

---

## 2. 安装指南

**环境要求**：macOS 14.0（Sonoma）或更高版本。

### 方式一：下载预编译版本（Apple Silicon 推荐）

1. 前往本仓库 [Releases](https://github.com/alexhozq/BurnMeter/releases) 下载最新安装包 `BurnMeter-v1.1.0-macOS-arm64.zip` 并解压。
2. 将 `BurnMeter.app` 拖入 `/Applications`（应用程序）目录。
3. 启动 **BurnMeter.app**，菜单栏右上角会出现火焰图标（无 Dock 图标）。

> **首次打开说明（Gatekeeper）**
> 本应用目前使用 ad-hoc 签名，未经 Apple 公证。若首次打开提示“无法验证开发者”或“已损坏”：
> 1. 打开 **系统设置 → 隐私与安全性**，在底部点击 **仍要打开**；
> 2. 或在终端执行以下命令清除隔离属性后启动：
>    ```bash
>    xattr -cr /Applications/BurnMeter.app
>    open /Applications/BurnMeter.app
>    ```

### 方式二：从源码编译打包（支持 Apple Silicon / Intel）

仅需 **Xcode Command Line Tools**（Swift 6，无需安装完整 Xcode.app）：

```bash
git clone https://github.com/alexhozq/BurnMeter.git
cd BurnMeter
./scripts/test.sh
./scripts/package-app.sh ./build/BurnMeter.app
cp -R ./build/BurnMeter.app /Applications/BurnMeter.app
open /Applications/BurnMeter.app
```

> 若未传入输出路径，默认会打包到 `../../outputs/BurnMeter.app`。更详细的环境检查、升级、卸载与故障排查步骤见 [docs/INSTALL.md](docs/INSTALL.md)。

---

## 3. 快速配置指南

点击菜单栏火焰图标 → 点击顶栏齿轮图标（或按 `⌘,`）进入设置页 → 打开 **额度与余额接口** 分组，即可统一管理以下四个类别的渠道。

### 3.1 Antigravity（本地 CLI）

1. 保持 **启用** 开启。
2. **`agy` 路径** 留空时默认自动探测（如 `/Applications/Gemini.app/Contents/Helpers/agy` 或 `PATH`）；若安装位置不同，可手动填写可执行文件路径覆盖。
3. 点击 **测试读取**，验证能否成功解析 `Gemini Models` 与 `Claude and GPT models` 的剩余窗口。

### 3.2 Codex（本地日志 + `app-server` 实时刷新）

1. 保持 **启用** 开启。
2. **`codex` 路径** 留空时自动探测 `PATH` 或 `/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex`，也可手动覆盖。
3. **会话日志目录** 默认为 `~/.codex/sessions`，如自定义过日志路径可在此修改。
4. 点击 **测试读取** 检查连接状态。
5. 日常使用时，除了增量读取本地日志，打开弹窗（距上次更新 `≥ 60s`）、窗口重置时间到期或按 `⌘R` 手动刷新时，会自动通过 `codex app-server` 短连接拉取最新快照，读完立即关闭子进程。

### 3.3 DeepSeek（官方余额 API）

1. 进入 **额度与余额接口 → DeepSeek**，确认 **启用** 已开启。
2. **接口地址** 默认为 `https://api.deepseek.com/user/balance`；如需经由自建中转或本地代理访问，可修改为自定义 `https://` 地址（或 `http://127.0.0.1` / `http://localhost`）。
3. 在 **API Key** 输入框粘贴 `sk-...`，点击 **保存**（仅写入 macOS 钥匙串）。仅使用官方地址且钥匙串中未保存密钥时，才会读取环境变量 `DEEPSEEK_API_KEY`。
4. 按需选择 **参考折算模型**（`deepseek-flash` / `deepseek-v4-pro`）与 **折算时段**（自动峰谷 / 空闲 / 高峰）。
5. 点击 **测试连接** 确认返回正常余额后再返回主面板。

> **更换接口地址时的安全保护**：当你修改了 DeepSeek 或自定义接口的域名/端口时，系统会清空草稿密钥并要求勾选 **确认使用目标地址** 后重新输入密钥，避免旧密钥意外发送到新域名。

### 3.4 添加自定义余额接口（通用 `GET` JSON）

点击 **额度与余额接口 → + 添加自定义接口…**，按以下字段填写：

| 字段 | 说明 |
| :--- | :--- |
| **名称** | 在主面板展示的渠道名（如 `Moonshot`、`OpenRouter`、`SiliconFlow`） |
| **接口地址** | `GET` 请求 URL，仅允许 `https://`（本地代理允许 `http://127.0.0.1` / `http://localhost`），**禁止**在 URL 中包含账号、密码、查询参数或片段 |
| **API Key** | 通过 `Authorization: Bearer <Key>` 发送，按条目与目标地址隔离保存在 macOS 钥匙串 |
| **JSON 路径** | 点分路径提取数值字段（如 `data.available_balance`），不支持写死或含敏感信息的路径 |
| **单位** | `CNY`、`USD`、`Credits` 或 `Tokens` |
| **除以系数** | 默认 `1`；若接口返回微单位/分（如 `100` 或 `1000000`），填写对应除数进行换算 |

常用开放余额接口配置参考（具体字段以各厂商最新文档为准，填写后请先点 **测试连接** 核对预览值）：

| 渠道 | 参考 `GET` URL | 常见 JSON 路径 | 单位 / 除以系数 |
| :--- | :--- | :--- | :--- |
| Moonshot / Kimi | `https://api.moonshot.cn/v1/users/me/balance` | `data.available_balance` | `CNY` / `1` |
| OpenRouter | 需提供剩余额度字段 | [OpenRouter 官方接口](https://openrouter.ai/docs/api/api-reference/credits/get-remaining-credits)分别返回累计购买额和用量。请勿把 `data.total_credits` 当作余额。BurnMeter 只读取单个数值字段，需使用直接提供剩余额度的接口。 | 视接口而定 |
| SiliconFlow | `https://api.siliconflow.cn/v1/user/info` | `data.totalBalance` | `CNY` / `1` |
| OneAPI / NewAPI | `https://<your-domain>/api/user/self` | `data.quota` | `USD` / `500000`（视站点倍率） |

配置好后先点击 **测试连接** 查看解析结果，确认无误再点击 **保存**。

---

## 4. 使用与快捷键

### 4.1 菜单栏四档火焰

| 档位 | 状态含义 | 动画帧率 |
| :--- | :--- | :--- |
| **Idle** | 空闲待机（若 5h 预算 `≥ 85%` 切换为静态红点提示） | 0 fps |
| **Cruise** | 常规消耗 | 2 fps |
| **Boost** | 加速燃烧 | 6 fps |
| **Overdrive** | 高负荷冲刺 | 10 fps |

- 系统休眠或开启「减弱动态效果（Reduce Motion）」时自动降为 **0 fps** 省电。
- 支持从底栏 **试烧** 菜单预览各档位动画，退出试烧后立即恢复真实数据。

### 4.2 快捷键

| 快捷键 | 功能 |
| :--- | :--- |
| `⌘R` | 刷新当前页面数据（额度页强制刷新 / 统计页重扫日志） |
| `⌘,` | 打开设置 / 返回主面板 |
| `⌘Q` | 退出 BurnMeter |

更详细的消耗统计、自定义 `pricing.json`、开机自启与错误状态说明见 [docs/USAGE.md](docs/USAGE.md)。

---

## 5. 隐私与安全说明

- **零后台轮询**：弹窗关闭或系统休眠时，不调用 `agy` / `codex app-server`，不请求远程余额 API，不执行高频扫盘。
- **钥匙串隔离存储**：所有 API Key 均以 `WhenUnlockedThisDeviceOnly` 存入 macOS 钥匙串，并按 `providerID` 与目标地址（scheme/host/port）隔离，不落明文配置、不打印日志。
- **严格 URL 与跳转校验**：拒绝 `http://`（本机回环除外）、拒绝 URL 查询参数 / 内嵌账密 / fragment；所有余额请求禁止自动跟随 HTTP `3xx` 重定向，防止密钥被转发至第三方域名。
- **失败保护与退避**：钥匙串保存/删除失败时保留原状态并明确报错；HTTP `401` 自动清除缓存并停止重试；HTTP `429` 遵循 `Retry-After`（默认 120s）冷却退避。

---

## 文档与许可

- [安装指南（docs/INSTALL.md）](docs/INSTALL.md)
- [使用与配置指南（docs/USAGE.md）](docs/USAGE.md)
- [许可证（MIT License）](LICENSE)
