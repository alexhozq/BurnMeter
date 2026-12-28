# 安装、升级与卸载 BurnMeter

[Windows](#windows) · [macOS](#macos) · [使用与排错](USAGE.md) · [项目首页](../README.md)

请从对应系统的下载链接获取 ZIP。GitHub 的「Code → Download ZIP」下载的是整个源码仓库。安装应用只需下方的单个平台压缩包。

## Windows

适用于 Windows 10 / 11 x64，需要 .NET Framework 4.8。便携包未做代码签名。

### 下载与校验

下载 [BurnMeter-Windows-x64.zip](https://github.com/alexhozq/BurnMeter/raw/refs/heads/main/windows/downloads/BurnMeter-Windows-x64.zip)。在文件所在目录打开 PowerShell，运行下面的命令。

```powershell
Get-FileHash -Algorithm SHA256 -LiteralPath .\BurnMeter-Windows-x64.zip
```

将结果与 [Windows SHA-256](../windows/downloads/BurnMeter-Windows-x64.zip.sha256) 比较，忽略字母大小写。若不一致，请停止安装，从首页重新下载并核对。

### 首次使用

1. 右键 ZIP 选择「全部解压」，放到固定且可写的文件夹。请勿直接在压缩包中运行。
2. 保持 `BurnMeter.exe`、`BurnMeter.exe.config` 和 `libzstd.dll` 在同一目录。双击 `BurnMeter.exe`。
3. 点击任务栏时钟旁的火焰。若看不到，请展开隐藏图标区。按 `Ctrl+,` 打开设置，按照 [Windows 操作指南](USAGE.md#windows) 启用渠道。
4. 想随系统启动时，进入「设置 → 通用与窗口」，打开「开机自动启动」。

### 更新与卸载

- **更新**。右键托盘火焰选择「退出」，备份程序文件夹，把新 ZIP 的全部内容解压到原位置并替换同名文件。启动后检查面板与渠道。若要换目录，先在原程序里关闭开机启动，换目录后再开启。
- **保留配置**。设置和定价保存在 `%LOCALAPPDATA%\BurnMeter`。更新时保留该目录。切换 Windows 用户或电脑后，请重新配置密钥。
- **卸载**。关闭开机启动，退出后移除程序文件夹。若要清除用户数据，再移除上述配置目录。这不会注销第三方 CLI。

## macOS

适用于 macOS 14 及以上、搭载 Apple Silicon 的 Mac。Intel Mac 可尝试下方的源码构建方式。

### 下载与校验

下载 [BurnMeter-macOS-arm64.zip](https://github.com/alexhozq/BurnMeter/raw/refs/heads/main/macos/downloads/BurnMeter-macOS-arm64.zip)。如果文件保存在「下载」，请在终端运行下面的命令。

```bash
shasum -a 256 ~/Downloads/BurnMeter-macOS-arm64.zip
```

对照 [Mac SHA-256](../macos/downloads/BurnMeter-macOS-arm64.zip.sha256)。若不一致，请停止安装并重新下载。浏览器自动解压时，保留原始 ZIP 供校验。

### 首次使用

1. 双击 ZIP，把解压出的 `BurnMeter.app` 拖入「应用程序」，从该目录打开。
2. 点击菜单栏火焰。BurnMeter 常驻菜单栏，Dock 中不会出现应用图标。
3. 按 `⌘,` 进入设置，按照 [Mac 操作指南](USAGE.md#macos) 配置渠道。需要开机启动时，打开「通用与窗口」里的开机启动选项。

应用使用本地临时签名，未经 Apple 公证。若系统提示无法验证开发者，请先确认下载来源和校验值。信任该应用后可在「系统设置 → 隐私与安全性」查看针对 BurnMeter 的打开选项。无需关闭全局安全防护。

### 更新与卸载

- **更新**。点击菜单栏火焰并按 `⌘Q` 退出，备份原应用，再将新应用拖入「应用程序」并选择替换。重新打开，核对渠道和开机启动状态。
- **保留配置**。偏好设置、钥匙串以及 `~/Library/Application Support/BurnMeter/pricing.json` 与应用分开保存。升级时保留这些内容。
- **卸载**。关闭开机启动。若要移除密钥，先在「额度与余额接口」中逐项清除。退出后将应用移到废纸篓。按需清理定价文件及钥匙串中的 BurnMeter 项目。

## 从源码构建

Windows 参见 [构建、测试与源码范围](../windows/README.md)。Mac 需要 Swift 6 和 Xcode Command Line Tools。在仓库根目录运行以下命令，输出目录请选择专用的构建目录。

```bash
./scripts/test.sh
./scripts/package-app.sh ./build/BurnMeter.app
```

打包脚本会重新创建指定的应用包、校验 Info.plist 并进行本地签名。请勿将输出路径指定为正在使用的应用或个人资料目录。

## 启动时遇到问题

| 现象 | 检查方法 |
| --- | --- |
| 双击后没有主窗口 | 先看 Windows 隐藏图标或 Mac 菜单栏。若已有实例运行，请先退出。 |
| Windows 缺少组件或读不到压缩日志 | 确认是 x64 系统，检查 .NET Framework 4.8，并将完整 ZIP 重新解压。不要单独下载陌生 DLL。 |
| Mac 无法启用登录项 | 确认从「应用程序」启动，并检查系统的登录项设置。 |
| 面板打开了，某个渠道没有数据 | 进入「额度与余额接口」单独测试该渠道，参见 [读取失败排查](USAGE.md#读取失败排查)。 |
