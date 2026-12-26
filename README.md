# BurnMeter

一款原生 macOS 菜单栏工具（SwiftUI + `MenuBarExtra`），用于在一处克制、安静地查看 **Antigravity**、**Codex** 订阅限额、**DeepSeek** 账户余额，以及本地实时 Token 消耗速率与预估账单。

设计语言对标 macOS 控制中心 / 系统设置（Inset Grouped）：中性毛玻璃层级、`SF Pro` 等宽数字排版、无花哨装饰；日常以黑白灰呈现，仅在低余量或高负荷时使用克制的系统语义色提醒。

---

## 1. 软件介绍与核心特性

- **多源剩余额度（默认首页）**：同屏查看 Antigravity（Gemini / Claude and GPT 两组四窗口）、Codex（5h / 每周双窗口 + 额外额度）、DeepSeek（官方货币余额与分币种/峰谷折算参考）。
- **实时消耗统计**：菜单栏四档火焰微动画实时反映当前燃速；弹窗内提供近 60 分钟趋势图、5 小时滚动预算与模型分布。
- **原生轻量体验**：仅占菜单栏右上角一个小图标（`LSUIElement = true`，无 Dock 图标），遵循系统深浅色与减弱动态效果（Reduce Motion）。
- **本地优先与隐私克制**：不采集遥测、无后台静默轮询；DeepSeek API Key 仅保存至 macOS 钥匙串。

### 截图预览（Light / Dark）

| 页面 | 浅色模式 | 深色模式 |
| :--- | :---: | :---: |
| 剩余额度 | ![Quota Light](docs/images/quota-light.png) | ![Quota Dark](docs/images/quota-dark.png) |
| 消耗统计 | ![Stats Light](docs/images/stats-light.png) | ![Stats Dark](docs/images/stats-dark.png) |
| 设置（含 DeepSeek） | ![Settings Light](docs/images/settings-deepseek-light.png) | ![Settings Dark](docs/images/settings-deepseek-dark.png) |

---

## 2. 安装指南

**环境要求**：macOS 14.0（Sonoma）或更高版本；支持 Apple Silicon / Intel。

### 方式一：下载预编译版本（推荐）

1. 从 Release 下载 `BurnMeter-v1.0.0-macOS.zip` 并解压。
2. 将 `BurnMeter.app` 拖入 `/Applications`（应用程序）目录。
3. 打开 **BurnMeter.app**，菜单栏右上角会出现火焰图标。

> **首次打开说明（Gatekeeper）**
> 本应用目前使用 ad-hoc 签名，未经 Apple 公证。若首次打开提示“无法验证开发者”：
> 1. 打开 **系统设置 → 隐私与安全性**，在底部点击 **仍要打开**；
> 2. 或在终端清除隔离属性后启动：
>    ```bash
>    xattr -cr /Applications/BurnMeter.app
>    open /Applications/BurnMeter.app
>    ```

### 方式二：从源码编译打包

仅需 **Xcode Command Line Tools**（Swift 6，无需安装完整 Xcode.app）：

```bash
git clone https://github.com/alexhozq/BurnMeter.git
cd BurnMeter
./scripts/test.sh
./scripts/package-app.sh
cp -R ../../outputs/BurnMeter.app /Applications/BurnMeter.app
open /Applications/BurnMeter.app
```

> `./scripts/package-app.sh` 也支持传入自定义输出路径，例如 `./scripts/package-app.sh ./build/BurnMeter.app`。更详细的安装、升级与卸载步骤见 [docs/INSTALL.md](docs/INSTALL.md)。

---

## 3. 使用指南

### 3.1 菜单栏四档火焰

| 档位 | 状态含义 | 动画帧率 |
| :--- | :--- | :--- |
| **Idle** | 空闲待机（若 5h 预算 `≥ 85%` 切换为静态红点提示） | 0 fps |
| **Cruise** | 常规消耗 | 2 fps |
| **Boost** | 加速燃烧 | 6 fps |
| **Overdrive** | 高负荷冲刺 | 10 fps |

- 系统休眠或开启「减弱动态效果（Reduce Motion）」时自动降为 **0 fps** 省电。
- 支持从底栏 **试烧** 菜单预览各档位动画，退出试烧后立即恢复真实数据。

### 3.2 剩余额度页（三源解读与 Keychain 配置）

- **Antigravity**：按官方分组展示 `Gemini Models` 与 `Claude and GPT models` 的 **每周 / 5 小时** 剩余百分比与重置倒计时（悬停可看精确本地重置时间）。数据源为本机 `agy usage --json`，仅打开弹窗且距上次更新 `≥ 60s` 或手动刷新（`⌘R`）时调用。
- **Codex**：被动增量读取 `~/.codex/sessions` 下最新的 `token_count.rate_limits`（`limit_id = codex`），展示 **5 小时 / 每周** 两个窗口与独立「额外额度」（严格区分 `0` 与缺失 `—`）。
- **DeepSeek**：通过官方余额接口 `GET https://api.deepseek.com/user/balance` 查询真实货币余额（CNY / USD 分币种独立展示，不强套虚假百分比进度条）；下方提供基于官方峰谷分时单价的 `约合可用` Token 估算（悬停可查看完整假设）。
  - **Keychain 配置**：进入设置（`⌘,`）→ **DeepSeek 余额**，粘贴 API Key（`sk-...`）并点击 **保存**。Key 仅写入 macOS 钥匙串（`WhenUnlockedThisDeviceOnly`）。未保存自定义 Key 时，自动以环境变量 `DEEPSEEK_API_KEY` 兜底。
  - **状态颜色**：余量 `≥ 20%` 使用中性石墨色，`0% < x < 20%` 系统橙，`0%` 显示 `已用尽 0%`（系统红），过期显示 `待更新`。

### 3.3 消耗统计页（60m 趋势与 5h 预算）

- **实时吞吐与预估账单**：默认「净新增」口径（`input + output`，不含缓存读取），可在设置中切换「总吞吐」口径，两套阈值独立保存。
- **近 60 分钟趋势图**：基于 SwiftUI Charts 绘制，悬停查看单分钟明细；点击下方模型行可仅高亮筛选该模型曲线。
- **5 小时滚动窗口**：实时追踪 5h 预算占用，在 `85%` 处标有刻度线（`80%–99%` 转橙，`≥ 100%` 转红），可按需开启越线系统通知。

### 3.4 自定义 `pricing.json` 与开机自启

- **自定义定价**：打开设置（`⌘,`），点击 **编辑模型定价…** 可在应用内图形化修改模型单价，保存时自动写入 `~/Library/Application Support/BurnMeter/pricing.json`；也可点击 **打开 pricing.json** 直接用文本编辑器调整。
- **开机自启**：在设置页勾选 **开机自动启动**（基于 `SMAppService.mainApp`），需从 `/Applications/BurnMeter.app` 等 `.app` 包启动时生效。

### 3.5 快捷键

| 快捷键 | 功能 |
| :--- | :--- |
| `⌘R` | 刷新当前页面数据（额度页强制刷新 / 统计页重扫日志） |
| `⌘,` | 打开设置 / 返回主面板 |
| `⌘Q` | 退出 BurnMeter |

更详细的说明见 [docs/USAGE.md](docs/USAGE.md)。

---

## 4. 隐私与零后台轮询说明

- **零后台轮询**：弹窗关闭或系统休眠时，不调用 `agy`，不请求 DeepSeek API，不执行后台高频扫盘；Antigravity 与 DeepSeek 仅在打开弹窗（距上次成功刷新 `≥ 60s`）或用户手动点击刷新时按需拉取，Codex 与本地日志仅在弹窗打开时增量读取。
- **零明文落盘凭证**：DeepSeek API Key 仅存储在 macOS 钥匙串中，不写入配置文件、不打印日志、不读取其他应用的私有数据库或缓存。
- **网络边界克制**：除用户主动配置 Key 后请求 `https://api.deepseek.com/user/balance` 外，应用不向任何第三方服务器发送数据或遥测。
- **失败退避**：HTTP `401` 自动清除缓存并停止重试，等待用户检查 Key；HTTP `429` 遵循 `Retry-After`（默认 120s）冷却退避。

---

## 文档与许可

- [安装指南（docs/INSTALL.md）](docs/INSTALL.md)
- [使用指南（docs/USAGE.md）](docs/USAGE.md)
- [许可证（MIT License）](LICENSE)
