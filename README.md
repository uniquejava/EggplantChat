# EggplantChat

基于 Flutter 开发的跨平台局域网聊天与文件传输工具，支持 macOS 与 Windows。

![EggplantChat 局域网文件传输界面](docs/images/lan-file-transfer.png)

## 安装

从 [GitHub Releases](https://github.com/uniquejava/EggplantChat/releases) 下载对应平台的安装包。

- **macOS 13 或更高版本**：打开 DMG，将 EggplantChat 拖入「应用程序」，然后双击启动。目前分发的应用未经 Apple 公证。如果首次启动时系统提示无法验证开发者，请先确认安装包来自本项目的发布页，再前往「系统设置」→「隐私与安全性」，在 EggplantChat 提示旁点「仍要打开」并确认。[Apple 首次打开说明](https://support.apple.com/zh-cn/102445)
- **Windows 10/11 x64**：双击 `*-windows-x64-setup.exe` 并按向导安装。安装包内置运行库，无需管理员权限。升级或卸载时会保留本地聊天数据与接收文件。

## 使用说明

在处于同一局域网的多台设备上分别启动应用，点击「附近设备」即可建立连接并收发消息与文件。若列表中未显示目标设备，可手动刷新，或通过 IP 地址直连（默认端口 `53318`）。

在「本机设置 → 关于 EggplantChat」中可以查看当前版本，访问[作者 uniquejava 的 GitHub 主页](https://github.com/uniquejava)和[项目仓库](https://github.com/uniquejava/EggplantChat)。

- **传输限制**：单文件最大支持 10 GB，文件夹需先压缩为归档文件后发送。
- **数据存储**：接收的文件与聊天记录保存在本地应用数据目录，可在应用设置中查看具体路径。
- **网络放行**：请确保防火墙允许局域网通信（TCP `53318` 用于消息与文件传输，UDP `53319` 用于设备发现）。
- **安全提示**：请仅在可信局域网内使用，本地聊天记录未作额外加密。

## 本地运行

需要 Flutter 3.47.5（或兼容版本）及对应平台的桌面端编译环境：

```bash
flutter pub get
flutter run --profile -d macos
```

Windows 平台将 `-d macos` 替换为 `-d windows` 即可。

## 开发与构建

```bash
flutter analyze
flutter test
flutter build macos --release   # Windows 请替换为 windows
```

### 打包 Windows 安装包

安装 [Inno Setup 6/7](https://jrsoftware.org/inno-setup/downloads) 与 Visual Studio C++ 桌面开发组件后，在仓库根目录执行：

```powershell
.\windows\installer\build.ps1
```

产物及 `.sha256` 校验文件将生成在 `build/installer/` 目录下。常用参数：`-SkipBuild`（跳过编译）、`-IsccPath`（指定 `ISCC.exe`）、`-RuntimeDir`（指定 `Microsoft.VC143.CRT` 目录）。

### GitHub Actions

提交 PR 时，CI 在 macOS 和 Windows 上运行单元与组件测试，在 macOS 上额外运行静态分析和原生剪贴板集成测试。两个平台各自构建安装包及 SHA-256 校验文件，可从该次 Actions 运行的 **Artifacts** 下载。推送版本标签时，Release 工作流会执行同样的检查并上传发布文件。

发布时，先更新 `pubspec.yaml` 中的版本，再为对应提交推送标签。例如，版本 `0.1.0+1` 对应标签 `v0.1.0`。Release 工作流先核对标签与版本，再运行双平台检查与构建。全部通过后，安装包和校验文件会上传至 [GitHub Releases](https://github.com/uniquejava/EggplantChat/releases)。也可用 `gh workflow run release.yml --ref v0.1.0` 手动发布已有标签。

## 界面规范

界面设计与交互约定详见 [docs/design.md](docs/design.md)。
