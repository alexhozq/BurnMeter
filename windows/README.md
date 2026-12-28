# BurnMeter for Windows

[下载 Windows x64 便携包](https://github.com/alexhozq/BurnMeter/raw/refs/heads/main/windows/downloads/BurnMeter-Windows-x64.zip) · [SHA-256](downloads/BurnMeter-Windows-x64.zip.sha256) · [安装与升级](../docs/INSTALL.md#windows) · [操作指南](../docs/USAGE.md#windows) · [项目首页](../README.md)

适用于 Windows 10 / 11 x64，需安装 .NET Framework 4.8。完整解压后双击 `BurnMeter.exe`，点击任务栏时钟旁的火焰。请将 `BurnMeter.exe.config` 和 `libzstd.dll` 保留在程序目录。

## 日常使用

- 按 `Ctrl+,` 打开设置，在「额度与余额接口」中启用所需渠道，测试后保存。
- 在「通用与窗口」中选择圆环或条形、浅色或深色主题、磨砂不透明度与托盘悬停信息。解锁后可拖动面板标题，松开吸附到最近的角落。
- 在「剩余额度」查看订阅余量和余额，在「消耗统计」查看本机 Antigravity 用量、趋势与预算。按 `Ctrl+R` 刷新，按 `Ctrl+Q` 退出。

## 源码与构建

当前便携包来自已编译的 Windows 应用，未附对应的界面源码。仓库中的 C# / WPF 源码可以独立编译，生成的界面与下载包有差异。需要使用上面介绍的界面时，请直接下载便携包。

在 Windows x64 的仓库根目录使用 Windows PowerShell 运行以下命令。脚本调用 .NET Framework 的 C# 编译器，无需 NuGet 还原。

```powershell
.\windows\build.cmd test
```

只编译时省略 `test`。脚本从 [下载包](downloads/) 中仅提取 `libzstd.dll`，校验长度和 SHA-256，应用程序由本地源码编译，输出到 `windows\source\dist\`。常规测试使用模拟数据与本地测试服务，记录放在 `windows\source\checks\`。额外运行 `.\windows\source\test.cmd --local` 会尝试访问本机日志和已安装的 CLI。

运行 `.\windows\package.ps1` 可打包源码构建结果，输出至 `windows\source\dist\BurnMeter-Windows-x64.zip` 并生成校验文件。此操作不会覆盖首页下载包。

## 代码索引

| 文件 | 内容 |
| --- | --- |
| [Shell.cs](source/Shell.cs) | 托盘、日志监听、刷新和通知 |
| [Views.cs](source/Views.cs) · [Settings.cs](source/Settings.cs) | 面板、渠道配置和定价 |
| [Antigravity.cs](source/Antigravity.cs) · [Providers.cs](source/Providers.cs) | CLI 查找、登录、订阅和余额读取 |
| [Data.cs](source/Data.cs) | 本地设置、日志统计和估价 |
| [Checks.cs](source/Checks.cs) · [Fixture.cs](source/tests/Fixture.cs) | 模拟测试与测试进程 |

[MIT 许可](../LICENSE) · [Zstandard BSD 许可](LICENSE-zstd.txt)
