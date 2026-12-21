import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'chat_screen.dart';
import 'lan_service.dart';
import 'rich_clipboard.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();
  if (Platform.isWindows && TrayManager.instance.isSupported()) {
    await windowManager.setPreventClose(true);
  }
  await windowManager.waitUntilReadyToShow(
    WindowOptions(
      size: const Size(1180, 800),
      minimumSize: const Size(820, 620),
      center: true,
      title: 'EggplantChat',
      titleBarStyle: Platform.isMacOS
          ? TitleBarStyle.hidden
          : TitleBarStyle.normal,
      windowButtonVisibility: true,
    ),
    () async {
      await windowManager.show();
      await windowManager.focus();
    },
  );
  final directory = await getApplicationSupportDirectory();
  runApp(ChatApp(directory: directory));
}

class ChatApp extends StatefulWidget {
  const ChatApp({super.key, required this.directory});
  final Directory directory;
  @override
  State<ChatApp> createState() => _ChatAppState();
}

class _ChatAppState extends State<ChatApp> with WindowListener {
  late LanService _service;
  late Future<void> _startup;
  ThemeMode _mode = ThemeMode.system;
  TrayIcon? _trayIcon;
  Menu? _trayMenu;
  MenuItem? _showWindowItem;
  MenuItem? _exitAppItem;
  ListenerId? _trayListener;
  ListenerId? _showWindowListener;
  ListenerId? _exitAppListener;
  bool _isExiting = false;

  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) {
      windowManager.addListener(this);
      unawaited(_initializeTray());
    }
    _start();
  }

  Future<void> _initializeTray() async {
    final trayIcon = TrayIcon.create();
    final trayMenu = Menu.create();
    final showWindowItem = MenuItem.createWithLabelAndType(
      '显示窗口',
      MenuItemType.normal,
    );
    final exitAppItem = MenuItem.createWithLabelAndType(
      '退出应用',
      MenuItemType.normal,
    );

    if (trayIcon == null ||
        trayMenu == null ||
        showWindowItem == null ||
        exitAppItem == null) {
      trayIcon?.dispose();
      trayMenu?.dispose();
      showWindowItem?.dispose();
      exitAppItem?.dispose();
      await windowManager.setPreventClose(false);
      return;
    }

    _trayIcon = trayIcon;
    _trayMenu = trayMenu;
    _showWindowItem = showWindowItem;
    _exitAppItem = exitAppItem;

    trayIcon.icon = ImageAsset.fromAsset(
      'assets/branding/app-icon-1024-raw.png',
    );
    trayIcon.setTooltip('EggplantChat');
    trayIcon.setContextMenuTrigger(ContextMenuTrigger.rightClicked);

    trayMenu.addItem(showWindowItem);
    trayMenu.addSeparator();
    trayMenu.addItem(exitAppItem);
    trayIcon.setContextMenu(trayMenu);
    trayIcon.setVisible(true);

    _showWindowListener = showWindowItem.addListener((event) {
      if (event is MenuItemClickedEvent) {
        unawaited(_showWindow());
      }
    });
    _exitAppListener = exitAppItem.addListener((event) {
      if (event is MenuItemClickedEvent) {
        unawaited(_exitApp());
      }
    });
    _trayListener = trayIcon.addListener((event) {
      if (event is TrayIconClickedEvent ||
          event is TrayIconDoubleClickedEvent) {
        unawaited(_showWindow());
      }
    });
  }

  Future<void> _showWindow() async {
    if (_isExiting) return;
    await windowManager.show();
    await windowManager.focus();
  }

  Future<void> _exitApp() async {
    if (_isExiting) return;
    _isExiting = true;
    await windowManager.setPreventClose(false);
    await _disposeTray();
    await windowManager.destroy();
  }

  Future<void> _disposeTray() async {
    final trayIcon = _trayIcon;
    if (trayIcon != null && _trayListener != null) {
      trayIcon.removeListener(_trayListener!);
    }
    if (_showWindowItem != null && _showWindowListener != null) {
      _showWindowItem!.removeListener(_showWindowListener!);
    }
    if (_exitAppItem != null && _exitAppListener != null) {
      _exitAppItem!.removeListener(_exitAppListener!);
    }
    trayIcon?.setVisible(false);
    trayIcon?.setContextMenu(null);
    _showWindowItem?.dispose();
    _exitAppItem?.dispose();
    _trayMenu?.dispose();
    trayIcon?.dispose();
    _trayIcon = null;
    _trayMenu = null;
    _showWindowItem = null;
    _exitAppItem = null;
    _trayListener = null;
    _showWindowListener = null;
    _exitAppListener = null;
  }

  @override
  void onWindowClose() {
    if (!_isExiting && _trayIcon != null) {
      unawaited(windowManager.hide());
    }
  }

  void _start() {
    final directory = widget.directory;
    _service = LanService(directory);
    _startup = _service.start().then((_) => cleanupClipboardDrafts(directory));
  }

  @override
  void dispose() {
    if (Platform.isWindows) {
      windowManager.removeListener(this);
      unawaited(_disposeTray());
    }
    _service.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ShadApp(
    title: 'EggplantChat',
    themeMode: _mode,
    theme: ShadThemeData(
      brightness: Brightness.light,
      colorScheme: const ShadZincColorScheme.light(),
    ),
    darkTheme: ShadThemeData(
      brightness: Brightness.dark,
      colorScheme: const ShadZincColorScheme.dark(),
    ),
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
    localizationsDelegates: const [FlutterQuillLocalizations.delegate],
    home: FutureBuilder<void>(
      future: _startup,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(LucideIcons.circleAlert, size: 36),
                    const SizedBox(height: 16),
                    const Text('无法启动聊天服务'),
                    const SizedBox(height: 8),
                    SelectableText(
                      '${snapshot.error}',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),
                    ShadButton.outline(
                      onPressed: () async {
                        await _service.close();
                        if (mounted) setState(_start);
                      },
                      child: const Text('重试'),
                    ),
                  ],
                ),
              ),
            ),
          );
        }
        if (snapshot.connectionState != ConnectionState.done) {
          return const Scaffold(
            body: Center(
              child: SizedBox(
                width: 180,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ShadProgress(),
                    SizedBox(height: 16),
                    Text('正在启动局域网服务…'),
                  ],
                ),
              ),
            ),
          );
        }
        return ChatScreen(
          service: _service,
          onToggleTheme: () => setState(() {
            _mode = ShadTheme.of(context).brightness == Brightness.dark
                ? ThemeMode.light
                : ThemeMode.dark;
          }),
        );
      },
    ),
  );
}
