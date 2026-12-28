# BurnMeter 安装、升级与卸载

[Windows 10 / 11 x64](#windows) · [macOS 14 及以上](#macos) · [使用指南](USAGE.md) · [返回首页](../README.md)

## Windows

### 下载并启动

如需双环和窗口定制，可选 [Windows Custom 原包](https://github.com/alexhozq/BurnMeter/raw/refs/heads/main/windows/downloads/BurnMeter-Windows-x64-Custom.zip)（[SHA-256](../windows/downloads/BurnMeter-Windows-x64-Custom.zip.sha256)）。先退出旧版，备份 `%LOCALAPPDATA%\BurnMeter`，再解压到单独目录。下方命令请换成实际文件名。Custom 的包内说明标注 1.1.1，没有附修改版源码，无法确认是否包含 v1.1.2 的 DeepSeek 连接修复。

1. 下载 [BurnMeter-Windows-x64-v1.1.2.zip](https://github.com/alexhozq/BurnMeter/raw/refs/heads/main/windows/downloads/BurnMeter-Windows-x64-v1.1.2.zip)。这是 Windows x64 便携版，需要 .NET Framework 4.8。GitHub 自动生成的 Source code 压缩包供开发使用。
2. 若旧版仍在运行，右键任务栏火焰，选择「退出」。在资源管理器中右键 ZIP，选择「全部解压」，放到固定、可写的目录，例如「文档」下的 `BurnMeter`。
3. 双击解压目录里的 `BurnMeter.exe`。保留同目录下的 `BurnMeter.exe.config` 和 `libzstd.dll`，分别用于 .NET 运行配置和读取压缩的 Codex 日志。首次使用无需管理员权限或开发工具。
4. 在任务栏时钟旁找到火焰。看不到图标时，展开隐藏图标区。点击火焰打开面板，右键可刷新、打开设置或退出。
5. 前往[Windows 使用指南](USAGE.md#windows)配置需要的渠道。未安装 CLI 时仍可以使用本地日志统计和已配置的余额接口。

### 核对下载文件

Windows 版本尚未做代码签名。请从本仓库下载。可以在 ZIP 所在目录打开 PowerShell 并运行以下命令。

```powershell
Get-FileHash -Algorithm SHA256 -LiteralPath .\BurnMeter-Windows-x64-v1.1.2.zip
```

v1.1.2 的 [SHA-256](../windows/downloads/BurnMeter-Windows-x64-v1.1.2.zip.sha256) 如下，字母大小写不影响比较。

```text
1019faa3d53591e9f08c453bf73f2e192d8f668941013a2530f4ac4c88222afc
```

校验值不一致时请停止运行，重新下载或[从源码构建](../windows/README.md)。不要为运行应用关闭系统安全防护。

### 升级、开机启动与卸载

- **升级**　若开启了开机启动且准备更换目录，先在旧版设置中关闭开机启动。退出旧版，将新版完整解压到新目录，启动后确认设置和渠道正常，再按需开启自启动。设置和定价保存在 `%LOCALAPPDATA%\BurnMeter`。
- **开机启动**　默认关闭。启用后，应用向当前用户的 `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` 写入程序路径，下次登录后在托盘静默启动。
- **卸载**　先关闭开机启动，退出应用，再删除解压文件夹。需要彻底移除本机设置、已加密的密钥和自定义定价时，再删除 `%LOCALAPPDATA%\BurnMeter`。这一步不注销第三方 CLI 账号。

### Windows 常见问题

| 现象 | 处理方法 |
| --- | --- |
| 双击后没看到面板 | 检查托盘隐藏图标和旧版进程。已运行的旧版需先退出。 |
| 提示找不到组件或无法读取压缩日志 | 确认系统是 x64、已具备 .NET Framework 4.8，并完整解压了 ZIP。不要从第三方网站单独下载 DLL。 |
| 只有某个渠道没有数据 | 打开「设置 → 额度与余额接口」，单独测试该渠道。详见[使用指南](USAGE.md#windows)。 |
| 需要从源码编译 | 在仓库根目录运行 `.\windows\build.cmd test`。从便携包编译时运行包内 `source\test.cmd`。 |

## macOS

本文介绍如何在 macOS 上通过预编译包或从源码构建、测试、打包、安装、升级与卸载 **BurnMeter**。

---

### 1. 系统要求

- **操作系统**：macOS 14.0（Sonoma）或更高版本
- **架构**：
  - 预编译 Release 包：`arm64`（Apple Silicon）
  - 源码编译：支持 Apple Silicon 与 Intel
- **源码构建工具**（仅方式二需要）：Swift 6 / Xcode Command Line Tools（**无需安装完整 Xcode.app**）
- **可选数据源**：
  - **Antigravity**：本机已安装 Antigravity（默认探测 `/Applications/Gemini.app/Contents/Helpers/agy` 或 `PATH`）及本地日志目录 `~/.gemini/antigravity/brain`、`~/.gemini/antigravity-cli/brain`
  - **Codex**：本机已使用 Codex，存在 `~/.codex/sessions` 日志目录和/或 `codex` CLI（默认探测 `PATH` 或 `/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex`）
  - **DeepSeek**：有效的 DeepSeek API Key（在设置页存入 macOS 钥匙串，或通过环境变量 `DEEPSEEK_API_KEY` 提供）
  - **自定义余额接口**：任意支持 `GET` + `Authorization: Bearer <Key>` 返回 JSON 数值余额的 `https://`（或本地 `127.0.0.1` / `localhost`）接口

---

### 2. 方式一：下载预编译包安装（推荐）

1. 下载 [BurnMeter-v1.2.0-macOS-arm64.zip](https://github.com/alexhozq/BurnMeter/raw/refs/heads/main/macos/downloads/BurnMeter-v1.2.0-macOS-arm64.zip)。在终端运行下面的命令，将结果与 [SHA-256](../macos/downloads/BurnMeter-v1.2.0-macOS-arm64.zip.sha256) 对照。校验不一致时请停止安装。
2. 退出正在运行的旧版，保留原有应用备份。双击 ZIP 解压，将 `BurnMeter.app` 拖入「应用程序」。
3. 打开应用，点击菜单栏的火焰进入「设置 → 通用与窗口」。应用不占用 Dock 图标。需要回退时可下载 [v1.1.0](https://github.com/alexhozq/BurnMeter/releases/tag/v1.1.0)。

```bash
shasum -a 256 ~/Downloads/BurnMeter-v1.2.0-macOS-arm64.zip
```

#### 首次打开

此包使用本地临时签名，未经 Apple 公证。若系统提示无法验证开发者，请先确认文件来源和校验值。信任该版本后，可在「系统设置 → 隐私与安全性」查看针对 BurnMeter 的打开选项。

---

### 3. 方式二：从源码编译打包

#### 3.1 检查构建工具

```bash
swift --version
xcode-select -p
```

若尚未安装 Command Line Tools，可执行：

```bash
xcode-select --install
```

#### 3.2 克隆仓库

```bash
git clone https://github.com/alexhozq/BurnMeter.git
cd BurnMeter
```

#### 3.3 运行单元测试

仅安装 Command Line Tools 时，SwiftPM 默认不会自动向测试 runner 传递框架搜索路径。请使用仓库自带脚本运行全量测试：

```bash
./scripts/test.sh
```

当前版本包含 **10 个测试套件 / 56 项测试用例**（覆盖 Antigravity 解析、燃速聚合与火焰引擎、定价目录、M3 服务校准、订阅限额、DeepSeek 余额与错误矩阵、自定义接口配置校验、重定向拦截、凭证隔离与回归测试）。

#### 3.4 构建并打包 `.app`

```bash
./scripts/package-app.sh ./build/BurnMeter.app
```

脚本会自动完成：
1. `swift build -c release --product BurnMeter`
2. 组装 macOS `.app` 包结构与 `Info.plist`（`LSUIElement = true`）
3. `plutil -lint` 校验 `Info.plist`
4. Ad-hoc 代码签名

> 不传参数时，默认输出路径为 `../../outputs/BurnMeter.app`。

校验签名：

```bash
codesign --verify --deep --strict ./build/BurnMeter.app
```

#### 3.5 安装到「应用程序」并启动

```bash
rm -rf /Applications/BurnMeter.app
cp -R ./build/BurnMeter.app /Applications/BurnMeter.app
open /Applications/BurnMeter.app
```

---

### 4. 升级与重启

- **预编译包升级**：先退出旧版 BurnMeter（菜单栏图标 → 电源按钮或 `⌘Q`），下载新版 zip 解压覆盖 `/Applications/BurnMeter.app`，再重新打开（如遇隔离提示同样执行 `xattr -cr`）。
- **源码升级**：
  ```bash
  pkill -f BurnMeter.app/Contents/MacOS/BurnMeter || true
  git pull
  ./scripts/test.sh && ./scripts/package-app.sh ./build/BurnMeter.app
  rm -rf /Applications/BurnMeter.app
  cp -R ./build/BurnMeter.app /Applications/BurnMeter.app
  open /Applications/BurnMeter.app
  ```

> 升级时会保留你原有的 `UserDefaults` 设置、`pricing.json` 和 macOS 钥匙串中的密钥；若某历史配置包含非法 URL（如含查询参数），新版本启动时会自动清洗并停用该条目以策安全。

---

### 5. 卸载与清理

1. 点击菜单栏火焰图标 → 底部电源按钮（或 `⌘Q`）退出 BurnMeter。
2. 删除应用：
   ```bash
   rm -rf /Applications/BurnMeter.app
   ```
3. （可选）清理本地配置与自定义定价文件：
   ```bash
   rm -rf "$HOME/Library/Application Support/BurnMeter"
   defaults delete com.burnmeter.app 2>/dev/null || true
   ```
4. （可选）清理钥匙串凭证：可在应用内进入 **设置 → 额度与余额接口** 逐个点击 **清除**；或打开 **钥匙串访问.app** 搜索 `com.burnmeter.deepseek`、`com.burnmeter.provider` 删除对应条目。

---

### 6. 常见安装问题排查

- **启动后没看到窗口**：BurnMeter 是纯菜单栏应用（无 Dock 图标、无主窗口），请查看屏幕右上角菜单栏的火焰图标。若屏幕刘海遮挡菜单栏图标，可先临时隐藏部分图标或使用菜单栏管理工具。
- **`agy` 或 `codex` 未自动检测到**：进入 **设置 → 额度与余额接口**，在对应渠道详情页手动填入可执行文件完整路径（可在终端用 `which agy` / `which codex` 获取），然后点击 **测试读取**。
- **DeepSeek / 自定义接口测试连接失败**：请确认地址以 `https://` 开头（本地代理仅支持 `http://127.0.0.1` 或 `http://localhost`）、不含 `?api_key=...` 等查询参数、且服务端不返回 `3xx` 重定向。
