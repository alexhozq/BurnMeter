# BurnMeter

在 Windows 任务栏或 Mac 菜单栏点击火焰，查看 **Antigravity 和 Codex 还剩多少额度、何时重置**，以及 **DeepSeek 和自定义接口的账户余额**。切换到「消耗统计」，就能看到本机 Antigravity 最近一小时的 Token 消耗和今日预估费用。

## 下载

| 系统 | 下载最新版 | 安装与校验 | 使用指南 |
| --- | --- | --- | --- |
| Windows 10 / 11 · x64 | **[下载 Windows 版](https://github.com/alexhozq/BurnMeter/raw/refs/heads/main/windows/downloads/BurnMeter-Windows-x64.zip)** | [解压与升级](docs/INSTALL.md#windows) · [SHA-256](windows/downloads/BurnMeter-Windows-x64.zip.sha256) | [托盘与设置](docs/USAGE.md#windows) |
| macOS 14 及以上 · Apple Silicon | **[下载 Mac 版](https://github.com/alexhozq/BurnMeter/raw/refs/heads/main/macos/downloads/BurnMeter-macOS-arm64.zip)** | [安装与升级](docs/INSTALL.md#macos) · [SHA-256](macos/downloads/BurnMeter-macOS-arm64.zip.sha256) | [菜单栏与设置](docs/USAGE.md#macos) |

每个平台使用固定下载链接。更新时从上表重新下载，退出正在运行的 BurnMeter 后再替换应用。Windows 便携包需要 .NET Framework 4.8。Mac 应用使用本地签名，未经 Apple 公证。

## 第一次打开

1. **启动应用**。Windows 完整解压后双击 `BurnMeter.exe`。Mac 解压后把 `BurnMeter.app` 拖到「应用程序」并打开。
2. **找到火焰**。Windows 在时钟旁或隐藏图标区，Mac 在屏幕顶部菜单栏。点击火焰，再点齿轮进入「设置」。
3. **选择数据来源**。打开「额度与余额接口」，只启用需要的渠道。Antigravity 和 Codex 使用本机已登录的命令行工具，DeepSeek 使用你自己的 API Key。点击「测试读取」或「测试连接」，确认结果后保存。
4. **调整面板**。在「通用与窗口」里选择圆环或条形、自动、浅色或深色主题、磨砂不透明度和火焰悬停信息。Mac 面板随菜单栏火焰按钮在下方展开。Windows 可拖动标题吸附到屏幕角落，点击锁形按钮固定位置。

## 如何读懂面板

![相同的额度用圆环与条形显示，5 小时剩余 62%，7 天剩余 78%](docs/quota-example.svg)

*图中为演示数据。百分比表示当前窗口还可使用的额度。每行倒计时独立计算。*

| 想了解什么 | 在哪里看 | 如何理解 |
| --- | --- | --- |
| 还剩多少额度 | 剩余额度 → Antigravity / Codex | 按模型组和周期读数。5h、7d、30d 分别表示 5 小时、7 天、30 天，具体取决于渠道返回的数据。 |
| 账户还剩多少钱 | 剩余额度 → DeepSeek / 自定义接口 | 按币种或接口单位显示。折算的 Token 数会随参考单价变化。 |
| 什么模型用量最高 | 消耗统计 → 今日模型分布 | 点击模型行筛选近 60 分钟曲线，再点一次取消筛选。 |
| 是否接近自己的预算 | 消耗统计 → 5h 预算 | 将本机过去 5 小时的 Antigravity 用量与自设预算比较。订阅余量请看「剩余额度」。 |

## 常用操作

| 操作 | Windows | Mac |
| --- | --- | --- |
| 刷新当前页 | `Ctrl+R` | `⌘R` |
| 设置 / 返回 | `Ctrl+,` | `⌘,` |
| 退出 | `Ctrl+Q` 或右键火焰 → 退出 | `⌘Q` |

快捷键在面板打开时使用。看到「待更新」时可手动刷新。若显示「离线」，请先查看上一次成功读取的时间。

## 数据与隐私

本地用量来自 Antigravity 的 App 和 CLI 日志。读取订阅余量会调用相应的本机工具，查询账户余额会请求所配置的服务。只使用可信的程序和接口。密钥由 Windows 当前用户的 DPAPI 或 macOS 钥匙串保管。提交问题时请隐去账号、密钥和完整日志。

[安装、升级与卸载](docs/INSTALL.md) · [使用与排错](docs/USAGE.md) · [Windows 构建说明](windows/README.md) · [Mac 源码](Sources/BurnMeter/) · [MIT 许可](LICENSE) · [Zstandard 许可](windows/LICENSE-zstd.txt)
