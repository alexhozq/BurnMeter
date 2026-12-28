# BurnMeter for Windows · v1.1.2

[下载 x64 便携包](https://github.com/alexhozq/BurnMeter/raw/refs/heads/main/windows/downloads/BurnMeter-Windows-x64-v1.1.2.zip) · [安装和校验](../docs/INSTALL.md#windows) · [账号与用量设置](../docs/USAGE.md#windows) · [返回项目首页](../README.md)

适用于 Windows 10 / 11 x64，使用 C#、WPF 和 .NET Framework 4.8。解压后双击 `BurnMeter.exe`，在任务栏时钟旁找到火焰图标。升级前先从托盘退出旧版。

## Custom 便携包

[下载原始修改包](downloads/BurnMeter-Windows-x64-Custom.zip?raw=1) · [校验值](downloads/BurnMeter-Windows-x64-Custom.zip.sha256)

增加余额面板外观选项、双环与条形视图、四角吸附和位置锁定。归档只含程序、运行配置、依赖、许可和说明，包内旧说明中关于附带源码的描述不适用于 Custom。以下构建步骤适用于 v1.1.2。请勿把两个版本的文件混在同一目录。

## 源码构建

v1.1.2 修复 DeepSeek 等 HTTPS 余额接口的 .NET TLS 兼容问题。应用在启动时启用系统默认 TLS 和强加密设置，构建输出同时包含 `BurnMeter.exe.config`。连接失败时会区分超时、域名解析和 TLS 错误。此修复仅影响 Windows 版。

在 Windows x64 上使用 .NET Framework 4.8 自带的 C# 编译器和 Windows PowerShell。无需 NuGet 还原。在仓库根目录运行以下命令即可编译并测试。

```powershell
.\windows\build.cmd test
```

只编译时省略 `test`。输出位置为 `windows\source\dist\BurnMeter.exe`。仓库构建脚本从 [downloads](downloads/) 中的 ZIP 提取 Zstandard 动态库并校验 SHA-256，应用本身由本地 C# 源码重新编译。若使用下载的便携包，直接运行其中的 `source\build.cmd` 或 `source\test.cmd`。

常规测试使用模拟数据、回环 HTTP 服务和 CLI 样例进程，生成的日志和演示截图位于 `windows\source\checks\`。另行运行 `.\windows\source\test.cmd --local` 会尝试读取本机日志并调用已安装的 CLI，请使用你自己的 Windows 登录会话。

发布便携包时运行 `.\windows\package.ps1`。脚本通过构建及测试后，按文件清单打包程序、配置、许可证和源码，并生成 SHA-256 文件。输出 ZIP 已存在时脚本会停止，以免覆盖已有发布包。

## 代码结构

| 文件 | 功能 |
| --- | --- |
| [Shell.cs](source/Shell.cs) | 托盘、日志监听、刷新、通知、单实例运行 |
| [Views.cs](source/Views.cs) · [Settings.cs](source/Settings.cs) | 额度、趋势、渠道配置和定价 |
| [Antigravity.cs](source/Antigravity.cs) | 识别 Google CLI、校验指定下载版本和登录 |
| [Providers.cs](source/Providers.cs) | CLI 协议、余额传输和额度解析 |
| [Data.cs](source/Data.cs) | DPAPI、本地日志读取、统计和估价 |
| [Checks.cs](source/Checks.cs) · [Fixture.cs](source/tests/Fixture.cs) | 解析、通信、界面及托盘测试 |

## 验证范围与许可

v1.1.2 已通过构建、TLS 配置回归、DPAPI 往返、模拟 CLI 与余额接口、界面渲染和托盘生命周期测试。TLS 配置修复已使用本机保存的 DeepSeek 密钥验证，官方余额接口返回 HTTP 200 并成功解析余额。未重新验证真实 Antigravity/Codex 订阅查询，Windows 11 未实机验证。

[BurnMeter MIT 许可证](../LICENSE) · [Zstandard BSD 许可证](LICENSE-zstd.txt)。便携包包含 Git for Windows 随附的 x64 `libzstd.dll`，不捆绑 Google 或 OpenAI 的 CLI。
