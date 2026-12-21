# EggplantChat

基于 Flutter 的跨平台局域网聊天与文件传输工具，支持 macOS 与 Windows。

![EggplantChat 局域网文件传输界面](docs/images/lan-file-transfer.png)

## 安装

从 [GitHub Releases](https://github.com/uniquejava/EggplantChat/releases) 下载对应平台的安装包。

- **macOS 13 或更高版本**：打开 DMG，将 EggplantChat 拖入「应用程序」，然后双击启动。目前分发的应用未经 Apple 公证。如果首次启动时系统提示无法验证开发者，请先确认安装包来自本项目的发布页，再前往「系统设置」→「隐私与安全性」，在 EggplantChat 提示旁点「仍要打开」并确认。[Apple 首次打开说明](https://support.apple.com/zh-cn/102445)
- **Windows 10/11 x64**：双击 `*-windows-x64-setup.exe` 并按向导安装。安装包内置运行库，无需管理员权限。升级或卸载时会保留本地聊天数据与接收文件。

## 使用

在同一局域网的设备上启动应用，点击「附近设备」即可连接并收发消息与文件，也可以通过 IP 地址直连。默认端口为 TCP `53318`，设备发现使用 UDP `53319`。

- 单个文件最大 10 GB，文件夹请先压缩后发送。
- 聊天记录和接收文件保存在本地应用数据目录。
- 请确保防火墙允许局域网通信，并仅在可信局域网内使用。

项目地址：[GitHub](https://github.com/uniquejava/EggplantChat)，作者：[uniquejava](https://github.com/uniquejava)。

## 本地开发

需要 Flutter 3.47.5（或兼容版本）及对应平台的桌面端编译环境：

```bash
flutter pub get
flutter run --profile -d macos
```

Windows 平台将 `-d macos` 替换为 `-d windows` 即可。

## 构建与发布

```bash
flutter analyze
flutter test
flutter build macos --release   # Windows 请替换为 windows
```

打包 Windows 安装包需要 [Inno Setup 6/7](https://jrsoftware.org/inno-setup/downloads) 和 Visual Studio C++ 桌面开发组件。准备完成后，在仓库根目录运行：

```powershell
.\windows\installer\build.ps1
```

安装包和 `.sha256` 校验文件会生成在 `build/installer/`。常用参数包括 `-SkipBuild`、`-IsccPath` 和 `-RuntimeDir`。

Pull request 的 CI 会运行测试、静态分析和双平台构建。推送与 `pubspec.yaml` 版本匹配的 `v<version>` 标签后，Release 工作流会上传安装包到 [GitHub Releases](https://github.com/uniquejava/EggplantChat/releases)。

## License

MIT + NO CLAUDE (`MITNC-1.0`) — see [LICENSE](LICENSE).

Copyright © 2026–2027 uniquejava
