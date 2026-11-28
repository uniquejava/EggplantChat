# EggplantChat

一款基于 Flutter 开发的局域网聊天与文件传输工具。

![EggplantChat 局域网文件传输界面](docs/images/lan-file-transfer.png)

## Windows 安装与更新

双击安装包 `EggplantChat-<版本>-<提交号>-windows-x64-setup.exe`，按向导提示即可完成安装。支持 Windows 10/11（x64），已内置 Visual C++ 运行库，无需单独安装 Flutter 环境或管理员权限。

默认安装目录为 `%LOCALAPPDATA%\Programs\EggplantChat`。安装完成后可从开始菜单启动，也可在安装过程中勾选创建桌面快捷方式。

升级版本时请先退出应用，再运行新版安装包并保持原安装目录不变。聊天记录与接收文件保存在独立的本地数据目录中，更新或卸载应用均不会清除这些数据。数据目录路径可在应用设置中查看，卸载可通过 Windows「已安装的应用」完成。

## 本地运行

需安装 Flutter 3.47.5（或兼容版本）及对应平台的桌面端编译环境。

```bash
flutter pub get
flutter run --profile -d macos
```

Windows 平台请将命令中的 `macos` 替换为 `windows`。

## 使用说明

在处于同一局域网的多台设备上分别启动应用，选择「附近设备」即可建立连接并开始传输。如果列表中未出现目标设备，可以手动刷新，或通过 IP 地址直连（默认端口为 `53318`）。

单文件大小上限为 10 GB，如需发送文件夹请先压缩打包。收到的文件默认保存在本地应用数据目录中，具体路径可在应用设置里查看。

请确保系统防火墙已放行本地网络通信：TCP `53318` 端口用于消息与文件传输，UDP `53319` 端口用于局域网设备发现。

> **注意**：请仅在可信的局域网环境中使用，本地保存的聊天记录未作额外加密。

## 开发与构建

```bash
flutter analyze
flutter test
flutter build macos --release
```

如需构建 Windows 版本，请执行 `flutter build windows --release`。

### Windows 安装包

准备好上述 Flutter 环境，并安装 [Inno Setup 6 或 7](https://jrsoftware.org/inno-setup/downloads) 与 Visual Studio「使用 C++ 的桌面开发」工作负载后，在仓库根目录运行：

```powershell
.\windows\installer\build.ps1
```

可通过 `-IsccPath` 指定 `ISCC.exe` 路径，通过 `-RuntimeDir` 指定 Visual C++ 的 `Microsoft.VC143.CRT` x64 目录；若已完成 Release 构建，可附加 `-SkipBuild` 跳过编译步骤。

安装包及 SHA-256 校验文件将输出至 `build/installer/`。安装包支持 Windows 10 及以上 x64 系统，内置 Visual C++ 运行库，默认安装到当前用户目录，并提供开始菜单快捷方式、可选桌面快捷方式及卸载入口（卸载时保留本地聊天数据）。正式分发前可按需为安装包进行代码签名。

输出产物命名为 `EggplantChat-<版本>-<提交号>-windows-x64-setup.exe`，其中版本号读取自 `pubspec.yaml`，提交号取自当前 Git 提交。安装包、暂存文件及打包工具均存放在已被 `.gitignore` 忽略的 `build/` 目录中，不会提交到源码仓库。

如需校验安装包完整性，可运行 `Get-FileHash <安装包路径> -Algorithm SHA256`，将输出哈希值与同名 `.exe.sha256` 文件中的记录进行比对。

界面设计与交互规范详见 [docs/design.md](docs/design.md)。
