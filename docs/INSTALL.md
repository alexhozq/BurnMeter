# BurnMeter 安装指南

本文介绍如何在 macOS 上通过预编译包或从源码构建、测试、打包、安装、升级与卸载 **BurnMeter**。

---

## 1. 系统要求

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

## 2. 方式一：下载预编译包安装（推荐）

1. 打开 [GitHub Releases](https://github.com/alexhozq/BurnMeter/releases)，下载 `BurnMeter-v1.1.0-macOS-arm64.zip`。
2. 双击解压得到 `BurnMeter.app`，将其拖入 `/Applications`（应用程序）目录。
3. 启动 **BurnMeter.app**，菜单栏右上角会出现火焰图标（本应用启用 `LSUIElement = true`，不占用 Dock 图标）。

### 首次打开被系统拦截（Gatekeeper）

由于当前使用 ad-hoc 本地签名（未经 Apple 公证），首次从下载目录打开时 macOS 可能提示“无法验证开发者”或“无法打开”。可任选以下方式放行：

1. 前往 **系统设置 → 隐私与安全性**，在底部找到 BurnMeter 提示并点击 **仍要打开**；
2. 或在终端执行以下命令清除隔离属性后启动：
   ```bash
   xattr -cr /Applications/BurnMeter.app
   open /Applications/BurnMeter.app
   ```

---

## 3. 方式二：从源码编译打包

### 3.1 检查构建工具

```bash
swift --version
xcode-select -p
```

若尚未安装 Command Line Tools，可执行：

```bash
xcode-select --install
```

### 3.2 克隆仓库

```bash
git clone https://github.com/alexhozq/BurnMeter.git
cd BurnMeter
```

### 3.3 运行单元测试

仅安装 Command Line Tools 时，SwiftPM 默认不会自动向测试 runner 传递框架搜索路径。请使用仓库自带脚本运行全量测试：

```bash
./scripts/test.sh
```

当前版本包含 **10 个测试套件 / 56 项测试用例**（覆盖 Antigravity 解析、燃速聚合与火焰引擎、定价目录、M3 服务校准、订阅限额、DeepSeek 余额与错误矩阵、自定义接口配置校验、重定向拦截、凭证隔离与回归测试）。

### 3.4 构建并打包 `.app`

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

### 3.5 安装到「应用程序」并启动

```bash
rm -rf /Applications/BurnMeter.app
cp -R ./build/BurnMeter.app /Applications/BurnMeter.app
open /Applications/BurnMeter.app
```

---

## 4. 升级与重启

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

## 5. 卸载与清理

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

## 6. 常见安装问题排查

- **启动后没看到窗口**：BurnMeter 是纯菜单栏应用（无 Dock 图标、无主窗口），请查看屏幕右上角菜单栏的火焰图标。若屏幕刘海遮挡菜单栏图标，可先临时隐藏部分图标或使用菜单栏管理工具。
- **`agy` 或 `codex` 未自动检测到**：进入 **设置 → 额度与余额接口**，在对应渠道详情页手动填入可执行文件完整路径（可在终端用 `which agy` / `which codex` 获取），然后点击 **测试读取**。
- **DeepSeek / 自定义接口测试连接失败**：请确认地址以 `https://` 开头（本地代理仅支持 `http://127.0.0.1` 或 `http://localhost`）、不含 `?api_key=...` 等查询参数、且服务端不返回 `3xx` 重定向。
