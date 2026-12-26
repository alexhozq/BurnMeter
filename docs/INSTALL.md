# BurnMeter 安装指南

本文介绍如何在 macOS 上从源码构建、测试、打包、安装与卸载 **BurnMeter**。

---

## 1. 系统要求

- **操作系统**：macOS 14.0（Sonoma）或更高版本
- **构建工具**：Swift 6 / Xcode Command Line Tools（**无需安装完整 Xcode.app**）
- **可选数据源**：
  - **Antigravity**：本机已安装 Antigravity（`/Applications/Gemini.app/Contents/Helpers/agy`）及本地日志目录 `~/.gemini/antigravity/brain`、`~/.gemini/antigravity-cli/brain`
  - **Codex**：本机已使用 Codex，存在 `~/.codex/sessions` 日志目录
  - **DeepSeek**：有效的 DeepSeek API Key（在应用设置页录入至 macOS 钥匙串，或通过环境变量 `DEEPSEEK_API_KEY` 提供）

检查 Command Line Tools 是否就绪：

```bash
swift --version
xcode-select -p
```

若尚未安装 Command Line Tools，可执行：

```bash
xcode-select --install
```

---

## 2. 克隆仓库

```bash
git clone https://github.com/alexhozq/BurnMeter.git
cd BurnMeter
```

---

## 3. 运行单元测试

本机仅安装 Command Line Tools 时，SwiftPM 默认不会自动向测试 runner 传递框架搜索路径。请直接使用仓库自带的脚本运行全量测试：

```bash
./scripts/test.sh
```

正常情况下会输出 `All tests passed`（含 6 个测试套件：Antigravity 解析、燃速聚合与火焰引擎、定价目录、M3 服务校准、订阅限额、DeepSeek 余额与错误矩阵）。

---

## 4. 构建与打包 `.app`

执行仓库自带打包脚本：

```bash
./scripts/package-app.sh
```

脚本会完成：
1. `swift build -c release --product BurnMeter`
2. 组装 macOS 应用包结构与 `Info.plist`（启用 `LSUIElement = true`，不占用 Dock 图标）
3. `plutil -lint` 校验 `Info.plist`
4. Ad-hoc 代码签名

打包完成后，你可以通过以下命令校验签名：

```bash
APP_PATH="$(cd ../.. && pwd)/outputs/BurnMeter.app"
codesign --verify --deep --strict "$APP_PATH"
```

---

## 5. 安装到「应用程序」并启动

```bash
cp -R "$APP_PATH" /Applications/BurnMeter.app
open /Applications/BurnMeter.app
```

首次启动后，菜单栏右上角会出现火焰图标（无 Dock 图标，无独立主窗口）。

### 首次打开被系统拦截怎么办？
因为本地打包使用 ad-hoc 签名（未经过 Apple 公证），如果通过下载/跨机复制打开时 macOS 提示“无法验证开发者”：

1. 前往 **系统设置 → 隐私与安全性**，在底部点击 **仍要打开**；
2. 或在终端清除隔离属性后重新打开：
   ```bash
   xattr -cr /Applications/BurnMeter.app
   open /Applications/BurnMeter.app
   ```

---

## 6. 升级与重启

拉取新代码后重新打包覆盖安装即可：

```bash
pkill -f BurnMeter.app/Contents/MacOS/BurnMeter || true
git pull
./scripts/test.sh && ./scripts/package-app.sh
rm -rf /Applications/BurnMeter.app
cp -R "$APP_PATH" /Applications/BurnMeter.app
open /Applications/BurnMeter.app
```

---

## 7. 卸载与清理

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
4. （可选）若曾在设置页保存过 DeepSeek API Key，可在应用内点击 **清除钥匙串中的 Key**，或打开 **钥匙串访问.app** 搜索 `com.burnmeter.deepseek` 删除对应条目。
