# EggplantChat

基于 Flutter 开发的跨平台局域网聊天与文件传输工具，支持 macOS 与 Windows。

![EggplantChat 局域网文件传输界面](docs/images/lan-file-transfer.png)

## 使用说明

在处于同一局域网的多台设备上分别启动应用，点击「附近设备」即可建立连接并收发消息与文件。若列表中未显示目标设备，可手动刷新，或通过 IP 地址直连（默认端口 `53318`）。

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

如使用 Windows 预打包安装程序（`EggplantChat-<版本>-<提交号>-windows-x64-setup.exe`，支持 Windows 10/11 x64），双击按向导安装即可。安装包内置运行库且无需管理员权限，升级或卸载时均会保留本地聊天数据与接收文件。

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

向 `main` 推送或提交 PR 时，CI 会在 macOS 上运行 `flutter analyze` 和 `flutter test`，并分别构建 macOS DMG 和 Windows x64 安装程序。两个安装包及其 SHA-256 校验文件可从该次 Actions 运行的 **Artifacts** 下载。

发布时，先更新 `pubspec.yaml` 中的版本，再为对应提交推送标签（如 `v0.1.0`）。Release 工作流会重新检查并构建该标签的代码，两个平台都成功后，将安装包和校验文件上传至 [GitHub Releases](https://github.com/uniquejava/EggplantChat/releases)。也可用 `gh workflow run release.yml --ref v0.1.0` 手动发布已有标签。

## 界面规范

界面设计与交互约定详见 [docs/design.md](docs/design.md)。
