# BurnMeter

在 **macOS 菜单栏**或 **Windows 系统托盘**查看 Antigravity 和 Codex 的订阅余量、DeepSeek 和自定义接口的账户余额，以及 Antigravity 的本地 Token 消耗。

| 系统 | 下载 | 安装与使用 |
| --- | --- | --- |
| Windows 10 / 11 · x64 | [Windows v1.1.2 便携包](https://github.com/alexhozq/BurnMeter/raw/refs/heads/main/windows/downloads/BurnMeter-Windows-x64-v1.1.2.zip) | [安装与升级](docs/INSTALL.md#windows) · [使用与配置](docs/USAGE.md#windows) · [源码](windows/) |
| macOS 14+ · Apple Silicon | [macOS v1.2.0](https://github.com/alexhozq/BurnMeter/raw/refs/heads/main/macos/downloads/BurnMeter-v1.2.0-macOS-arm64.zip) · [SHA-256](macos/downloads/BurnMeter-v1.2.0-macOS-arm64.zip.sha256) | [安装与升级](docs/INSTALL.md#macos) · [使用与配置](docs/USAGE.md#macos) · [源码](Sources/BurnMeter/) |

两个平台单独发布，版本号可能不同。Windows 选 `BurnMeter-Windows-x64-v1.1.2.zip`，Mac 选 `BurnMeter-v1.2.0-macOS-arm64.zip`。Intel Mac 可按安装指南从源码编译。

### macOS v1.2.0

在「设置 → 通用与窗口」里切换圆环与条形、主题、磨砂不透明度和火焰悬停信息。拖动 BurnMeter 标题让面板吸附到最近的角落，点击锁形按钮固定位置。此版本用 SwiftUI 实现 Windows Custom 的主要交互，保留 Mac 的菜单栏、快捷键与钥匙串。旧版仍可在 [macOS v1.1.0 发布页](https://github.com/alexhozq/BurnMeter/releases/tag/v1.1.0) 下载。

### Windows Custom 修改版

[下载 Windows x64 Custom 便携包](https://github.com/alexhozq/BurnMeter/raw/refs/heads/main/windows/downloads/BurnMeter-Windows-x64-Custom.zip) · [SHA-256](windows/downloads/BurnMeter-Windows-x64-Custom.zip.sha256)

此便携包增加双环或条形额度、主题、磨砂不透明度、四角贴边与位置锁定。退出正在使用的 BurnMeter，将 ZIP 完整解压到独立目录，保留同目录的配置文件和 DLL。包内说明沿用 1.1.1，未附对应的修改版源码。仓库的 Windows 源码仍对应上表的 1.1.2 版本。两个版本使用同一用户配置，请先备份再切换。

## 第一次打开

**Windows**　退出旧版，完整解压到固定文件夹，保留同目录的 `libzstd.dll`，双击 `BurnMeter.exe`。在任务栏时钟旁或隐藏图标区找到火焰。便携包未做代码签名，[安装指南](docs/INSTALL.md#windows)提供 SHA-256 校验值。

**macOS**　解压后把 `BurnMeter.app` 拖入「应用程序」并打开，点击屏幕右上角的火焰。应用使用本地临时签名，未经 Apple 公证。

点击齿轮，进入「额度与余额接口」，启用需要的渠道，分别点击「测试读取」或「测试连接」。Windows 版可自动识别下载目录里的 Google CLI 1.6.4，无需改名或填写路径，详见 [Antigravity 配置](docs/USAGE.md#windows)。发布包不含第三方 CLI、账号或密钥。

## 主要功能

- **剩余额度**显示服务端返回的模型组、剩余比例和重置倒计时。Antigravity 支持 Gemini 和 Claude/GPT 两组额度，Codex 支持 5 小时、每周及额外额度。两个平台均可识别服务端提供的 30 天窗口。
- **账户余额**按币种显示。DeepSeek 可根据模型和峰谷时段折算参考 Token 数。自定义渠道可从 GET JSON 响应中读取单个余额字段并换算单位。
- **消耗统计**汇总本地 Antigravity App 和 CLI 用量。可切换净新增与总吞吐，查看近 60 分钟曲线、5 小时滚动预算、缓存命中率和今日模型分布。点击模型行可筛选曲线。
- **火焰**有 Idle、Cruise、Boost、Overdrive 四档。通过「试烧」预览动画，结束时选「关」恢复真实数据。支持预算提醒、开机启动和自定义模型定价。

5 小时预算由用户设定，费用按参考 API 单价计算。两者都不能用来判断订阅剩余百分比或实际扣费。

## 界面预览

以下为早期版本的演示截图。Windows Custom 和 macOS v1.2.0 的额度图表与窗口设置已有变化。

| 平台 | 剩余额度 · 浅色 | 消耗统计 · 深色 |
| --- | --- | --- |
| Windows | <img src="docs/images/windows-quota.png" alt="Windows 剩余额度" width="290"> | <img src="docs/images/windows-stats.png" alt="Windows 消耗统计" width="290"> |
| macOS | <img src="docs/images/quota-light.png" alt="macOS 剩余额度" width="290"> | <img src="docs/images/stats-dark.png" alt="macOS 消耗统计" width="290"> |

<details>
<summary>更多 macOS 截图</summary>

| 页面 | 浅色 | 深色 |
| --- | --- | --- |
| 主面板 | [消耗统计](docs/images/stats-light.png) | [剩余额度](docs/images/quota-dark.png) |
| 额度与余额接口 | [浅色](docs/images/settings-providers-light.png) | [深色](docs/images/settings-providers-dark.png) |
| DeepSeek | [浅色](docs/images/provider-detail-deepseek-light.png) | [深色](docs/images/provider-detail-deepseek-dark.png) |
| 自定义接口 | [浅色](docs/images/provider-detail-custom-light.png) | [深色](docs/images/provider-detail-custom-dark.png) |

</details>

## 操作差异

| 操作 | Windows | macOS |
| --- | --- | --- |
| 打开面板 | 点击系统托盘火焰，悬停查看数值 | 点击菜单栏火焰，可在菜单栏显示数值 |
| 刷新当前页 | `Ctrl+R` | `⌘R` |
| 设置 / 返回 | `Ctrl+,` | `⌘,` |
| 退出 | `Ctrl+Q` 或右键火焰 → 退出 | `⌘Q` 或面板底部电源按钮 |
| 定价文件 | `%LOCALAPPDATA%\BurnMeter\pricing.json` | `~/Library/Application Support/BurnMeter/pricing.json` |
| 保存密钥 | 当前 Windows 用户的 DPAPI 加密 | macOS 钥匙串 |
| 源码构建 | C# / WPF，运行 `windows\build.cmd` | SwiftUI / Swift 6，运行 `./scripts/package-app.sh` |

## 数据与隐私

收起面板后，BurnMeter 停止定时查询远程额度，已启用的本地用量监听仍可更新火焰。余额请求限制为 HTTPS 或本机回环 HTTP，禁止 URL 查询参数、内嵌账号密码和自动重定向。变更目标地址时请重新确认密钥用途。只配置你信任的 CLI 和接口。

[安装、升级与卸载](docs/INSTALL.md) · [使用与配置](docs/USAGE.md) · [Windows 构建和测试](windows/README.md) · [MIT 许可证](LICENSE) · [Zstandard 许可](windows/LICENSE-zstd.txt)
