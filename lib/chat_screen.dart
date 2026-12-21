import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:window_manager/window_manager.dart';

import 'app_theme.dart';
import 'chat_about.dart';
import 'chat_composer.dart';
import 'lan_service.dart';
import 'message_bubble.dart';
import 'models.dart';
import 'rich_clipboard.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.service,
    required this.onToggleTheme,
  });
  final LanService service;
  final VoidCallback onToggleTheme;
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _scroll = ScrollController();
  final _drafts = <String, ChatDraft>{};
  final _unread = <String, int>{};
  late StreamSubscription<void> _subscription;
  String? _selected;
  String? _notice;
  String _query = '';
  String? _connectingHost;
  int _messageCount = 0;
  LanService get service => widget.service;

  @override
  void initState() {
    super.initState();
    _selected = service.peers.keys.firstOrNull;
    _messageCount = service.messages.length;
    _subscription = service.changes.listen((_) {
      if (!mounted) return;
      for (final message in service.messages.skip(_messageCount)) {
        if (!message.outgoing && message.peerId != _selected) {
          _unread.update(message.peerId, (n) => n + 1, ifAbsent: () => 1);
        }
      }
      final added = service.messages.length > _messageCount;
      _messageCount = service.messages.length;
      setState(() {
        _selected ??= service.peers.keys.firstOrNull;
      });
      if (added && _scroll.hasClients && _scroll.offset < 120) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scroll.hasClients) {
            _scroll.animateTo(
              0,
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
            );
          }
        });
      }
    });
  }

  void _error(String error) {
    if (mounted) setState(() => _notice = error);
  }

  void _select(String id) {
    setState(() {
      _selected = id;
      _unread.remove(id);
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  void dispose() {
    _subscription.cancel();
    _scroll.dispose();
    for (final draft in _drafts.values) {
      draft.dispose();
    }
    super.dispose();
  }

  Widget _icon(String label, IconData icon, VoidCallback onPressed) =>
      ShadTooltip(
        builder: (_) => Text(label),
        child: Semantics(
          label: label,
          child: ShadIconButton.ghost(
            icon: Icon(icon, size: 19),
            width: 40,
            height: 40,
            onPressed: onPressed,
          ),
        ),
      );

  Future<void> _connectDevice(Peer candidate) async {
    if (_connectingHost != null) return;
    setState(() {
      _connectingHost = candidate.host;
      _notice = null;
    });
    try {
      final peer = await service.connect(
        candidate.host,
        candidate.port,
        expectedId: candidate.id,
      );
      if (mounted) _select(peer.id);
    } on Object catch (error) {
      _error('$error');
    } finally {
      if (mounted) setState(() => _connectingHost = null);
    }
  }

  Future<void> _connect() async {
    final host = TextEditingController();
    final port = TextEditingController(text: '$lanPort');
    var busy = false;
    String? error;
    await showShadDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => ShadDialog(
          title: const Text('通过 IP 连接'),
          description: const Text('输入另一台电脑的局域网地址即可连接，无需配对码。'),
          constraints: const BoxConstraints(maxWidth: 460),
          actions: [
            ShadButton.outline(
              enabled: !busy,
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('关闭'),
            ),
            ShadButton(
              enabled: !busy,
              leading: const Icon(LucideIcons.link, size: 15),
              onPressed: () async {
                update(() {
                  busy = true;
                  error = null;
                });
                try {
                  final peer = await service.connect(
                    host.text.trim(),
                    int.tryParse(port.text.trim()) ?? 0,
                  );
                  if (mounted) _select(peer.id);
                  if (dialogContext.mounted) Navigator.of(dialogContext).pop();
                } on Object catch (e) {
                  if (context.mounted) {
                    update(() {
                      error = '$e';
                      busy = false;
                    });
                  }
                }
              },
              child: Text(busy ? '连接中…' : '连接'),
            ),
          ],
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: ShadTheme.of(context).colorScheme.muted,
                  borderRadius: AppTheme.radius,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('本机地址', style: TextStyle(fontSize: 12)),
                    const SizedBox(height: 8),
                    SelectableText(
                      service.addresses
                          .map((ip) => '$ip:${service.port}')
                          .join('\n'),
                      style: TextStyle(
                        fontSize: 12,
                        color: ShadTheme.of(context)
                            .colorScheme
                            .mutedForeground,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              const Text('对方 IP 地址', style: TextStyle(fontSize: 12)),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: ShadInput(
                      controller: host,
                      placeholder: const Text('192.168.1.20'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 90,
                    child: ShadInput(
                      controller: port,
                      placeholder: const Text('端口'),
                    ),
                  ),
                ],
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    error!,
                    style: TextStyle(
                      fontSize: 12,
                      color: ShadTheme.of(context).colorScheme.destructive,
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              Text(
                '连接会自动保存，下次打开即可继续聊天。',
                style: TextStyle(
                  fontSize: 11,
                  color: ShadTheme.of(context).colorScheme.mutedForeground,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    // Dialog exit animations may still reference its text controllers.
    await Future<void>.delayed(const Duration(milliseconds: 250));
    host.dispose();
    port.dispose();
  }

  Future<void> _settings() async {
    final name = TextEditingController(text: service.name);
    await showShadDialog<void>(
      context: context,
      builder: (dialogContext) => ShadDialog(
        title: const Text('本机设置'),
        constraints: const BoxConstraints(maxWidth: 460),
        actions: [
          ShadButton.ghost(
            onPressed: () => showChatAbout(dialogContext),
            leading: const Icon(LucideIcons.info, size: 16),
            child: const Text('关于 EggplantChat'),
          ),
          ShadButton(
            onPressed: () async {
              if (name.text.trim().isEmpty) return;
              try {
                service.name = checkedDeviceName(name.text);
                await service.save();
                service.notify();
                if (dialogContext.mounted) Navigator.of(dialogContext).pop();
              } on Object catch (error) {
                _error('设置保存失败：$error');
              }
            },
            child: const Text('保存'),
          ),
        ],
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('设备名称'),
            const SizedBox(height: 8),
            ShadInput(controller: name, maxLength: maxDeviceNameLength),
            const SizedBox(height: 20),
            const Text('局域网地址'),
            const SizedBox(height: 8),
            SelectableText(
              service.addresses.map((ip) => '$ip:${service.port}').join('\n'),
            ),
            const SizedBox(height: 20),
            const Text('聊天记录与附件位置'),
            const SizedBox(height: 8),
            SelectableText(
              service.directory.path,
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 250));
    name.dispose();
  }

  Widget _avatar(Peer peer, {double size = 42}) {
    final colors = ShadTheme.of(context).colorScheme;
    final platform = switch (peer.platform) {
      'macos' => 'macos',
      'windows' => 'windows',
      'linux' => 'linux',
      _ => null,
    };
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: colors.secondary,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.border),
      ),
      child: Center(
        child: platform == null
            ? Icon(LucideIcons.monitor, size: size * .46)
            : SvgPicture.asset(
                'assets/platforms/$platform.svg',
                width: size * .5,
                height: size * .5,
                semanticsLabel: switch (platform) {
                  'macos' => 'macOS',
                  'windows' => 'Windows',
                  _ => 'Linux',
                },
                colorFilter: ColorFilter.mode(
                  colors.foreground,
                  BlendMode.srcIn,
                ),
              ),
      ),
    );
  }

  Widget _rail() {
    final colors = ShadTheme.of(context).colorScheme;
    return Container(
      width: AppTheme.railWidth,
      color: colors.muted,
      child: Column(
        children: [
          if (Platform.isMacOS)
            const DragToMoveArea(
              child: SizedBox(
                height: AppTheme.windowControlsHeight,
                width: double.infinity,
              ),
            ),
          const SizedBox(height: 20),
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: colors.primary,
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(
              LucideIcons.messagesSquare,
              color: colors.primaryForeground,
              size: 21,
            ),
          ),
          const SizedBox(height: 28),
          ShadTooltip(
            builder: (_) => const Text('会话'),
            child: ShadIconButton.secondary(
              icon: const Icon(LucideIcons.messageSquare, size: 21),
              onPressed: () {},
              width: 42,
              height: 42,
            ),
          ),
          const SizedBox(height: 10),
          _icon('通过 IP 连接', LucideIcons.plus, _connect),
          const Spacer(),
          _icon(
            '切换明暗主题',
            ShadTheme.of(context).brightness == Brightness.dark
                ? LucideIcons.sun
                : LucideIcons.moon,
            widget.onToggleTheme,
          ),
          const SizedBox(height: 4),
          _icon('本机设置', LucideIcons.settings, _settings),
          const SizedBox(height: 18),
        ],
      ),
    );
  }

  Widget _sidebar() {
    final colors = ShadTheme.of(context).colorScheme;
    final peers =
        service.peers.values
            .where((p) => p.name.toLowerCase().contains(_query.toLowerCase()))
            .toList()
          ..sort((a, b) {
            final at = service.messages
                .where((m) => m.peerId == a.id)
                .lastOrNull
                ?.time;
            final bt = service.messages
                .where((m) => m.peerId == b.id)
                .lastOrNull
                ?.time;
            return (bt ?? DateTime(2000)).compareTo(at ?? DateTime(2000));
          });
    final nearby = service.nearby.values
        .where(
          (p) =>
              !service.peers.containsKey(p.id) &&
              p.online &&
              p.name.toLowerCase().contains(_query.toLowerCase()),
        )
        .toList();
    return Container(
      width: AppTheme.sidebarWidth,
      decoration: BoxDecoration(
        color: colors.background,
        border: Border(right: BorderSide(color: colors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DragToMoveArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 14, 12),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      '消息',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  _icon('刷新设备', LucideIcons.refreshCw, service.refreshDevices),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
            child: ShadInput(
              leading: Icon(
                LucideIcons.search,
                size: 15,
                color: colors.mutedForeground,
              ),
              placeholder: const Text('搜索设备'),
              onChanged: (value) => setState(() => _query = value),
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              children: [
                if (peers.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 20, 12, 28),
                    child: Text(
                      _query.isEmpty ? '暂无会话\n连接一台设备后开始聊天' : '没有匹配的设备',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.8,
                        color: colors.mutedForeground,
                      ),
                    ),
                  ),
                for (final peer in peers)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: ShadButton.ghost(
                      height: 72,
                      expands: true,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      backgroundColor: _selected == peer.id
                          ? colors.muted
                          : null,
                      onPressed: () => _select(peer.id),
                      child: Row(
                        children: [
                          _avatar(peer, size: 38),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        peer.name,
                                        textAlign: TextAlign.start,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                    if ((_unread[peer.id] ?? 0) > 0)
                                      ShadBadge(
                                        child: Text('${_unread[peer.id]}'),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  service.messages
                                          .where((m) => m.peerId == peer.id)
                                          .lastOrNull
                                          ?.preview ??
                                      (peer.online ? '已连接，可以发送消息' : '等待设备上线'),
                                  textAlign: TextAlign.start,
                                  overflow: TextOverflow.ellipsis,
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.normal,
                                    color: colors.mutedForeground,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (nearby.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 24, 8, 10),
                    child: Row(
                      children: [
                        Icon(
                          LucideIcons.wifi,
                          size: 13,
                          color: colors.mutedForeground,
                        ),
                        const SizedBox(width: 7),
                        Text(
                          '附近设备',
                          style: TextStyle(
                            fontSize: 11,
                            color: colors.mutedForeground,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '${nearby.length}',
                          style: TextStyle(
                            fontSize: 11,
                            color: colors.mutedForeground,
                          ),
                        ),
                      ],
                    ),
                  ),
                for (final peer in nearby)
                  ShadButton.ghost(
                    height: 64,
                    expands: true,
                    onPressed: _connectingHost == null
                        ? () => _connectDevice(peer)
                        : null,
                    child: Row(
                      children: [
                        _avatar(peer, size: 34),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                peer.name,
                                textAlign: TextAlign.start,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12),
                              ),
                              Text(
                                _connectingHost == peer.host
                                    ? '正在连接…'
                                    : peer.host,
                                textAlign: TextAlign.start,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: colors.mutedForeground,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          LucideIcons.plus,
                          size: 14,
                          color: colors.mutedForeground,
                        ),
                      ],
                    ),
                  ),
                if (service.discovering)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    child: Text(
                      '正在查找同一网络中的设备…',
                      style: TextStyle(
                        fontSize: 11,
                        color: colors.mutedForeground,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: colors.border)),
            ),
            child: Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: colors.foreground,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    service.name,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
                ShadTooltip(
                  builder: (_) => const Text('本机服务已启动'),
                  child: Icon(
                    LucideIcons.shieldCheck,
                    size: 14,
                    color: colors.mutedForeground,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _empty() {
    final colors = ShadTheme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: colors.background,
                border: Border.all(color: colors.border),
                borderRadius: BorderRadius.circular(24),
              ),
              child: Icon(
                LucideIcons.messagesSquare,
                size: 34,
                color: colors.mutedForeground,
              ),
            ),
            const SizedBox(height: 24),
            const Text(
              '连接你的另一台电脑',
              style: TextStyle(fontSize: 21, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            Text(
              '点击左侧附近设备即可聊天，也可以通过固定 IP 连接。',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.7,
                color: colors.mutedForeground,
              ),
            ),
            const SizedBox(height: 24),
            ShadButton(
              onPressed: _connect,
              leading: const Icon(LucideIcons.plus, size: 16),
              child: const Text('通过 IP 连接'),
            ),
            const SizedBox(height: 18),
            Text(
              'macOS  ·  Windows',
              style: TextStyle(fontSize: 11, color: colors.mutedForeground),
            ),
          ],
        ),
      ),
    );
  }

  Widget _conversation(Peer peer) {
    final colors = ShadTheme.of(context).colorScheme;
    final messages = service.messages
        .where((m) => m.peerId == peer.id)
        .toList()
        .reversed
        .toList();
    return Column(
      children: [
        DragToMoveArea(
          child: Container(
            height: 78,
            padding: const EdgeInsets.symmetric(horizontal: 24),
            decoration: BoxDecoration(
              color: colors.background,
              border: Border(bottom: BorderSide(color: colors.border)),
            ),
            child: Row(
              children: [
                _avatar(peer, size: 38),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        peer.name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${peer.online ? '在线' : '离线'} · ${peer.host}',
                        style: TextStyle(
                          fontSize: 11,
                          color: colors.mutedForeground,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: messages.isEmpty
              ? Center(
                  child: Text(
                    '发送第一条消息',
                    style: TextStyle(
                      fontSize: 12,
                      color: colors.mutedForeground,
                    ),
                  ),
                )
              : ListView.builder(
                  controller: _scroll,
                  reverse: true,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 20,
                  ),
                  itemCount: messages.length,
                  itemBuilder: (context, index) {
                    final message = messages[index];
                    final time = message.time.toLocal();
                    final clock =
                        '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
                    final previous = index + 1 < messages.length
                        ? messages[index + 1]
                        : null;
                    return Column(
                      children: [
                        if (previous == null ||
                            !DateUtils.isSameDay(
                              time,
                              previous.time.toLocal(),
                            ) ||
                            message.time.difference(previous.time).inMinutes >=
                                10)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Text(
                              DateUtils.isSameDay(time, DateTime.now())
                                  ? clock
                                  : '${time.month}月${time.day}日  $clock',
                              style: TextStyle(
                                fontSize: 10,
                                color: colors.mutedForeground,
                              ),
                            ),
                          ),
                        MessageBubble(
                          key: ValueKey('${message.outgoing}/${message.id}'),
                          message: message,
                          onCopy: () => copyMessage(message, service.directory),
                          senderName: message.outgoing
                              ? '我 · ${service.name}'
                              : peer.name,
                          onRetry: () async {
                            try {
                              await service.retry(message);
                            } on Object catch (error) {
                              _error('$error');
                            }
                          },
                          onDelete: () => service.deleteMessage(message),
                          onError: _error,
                        ),
                      ],
                    );
                  },
                ),
        ),
        ChatComposer(
          key: ValueKey(peer.id),
          directory: service.directory,
          draft: _drafts.putIfAbsent(peer.id, ChatDraft.new),
          onError: _error,
          onSendText: (delta) => service.sendText(peer, delta),
          onSendFile: (file) async {
            await service.sendFile(peer, file);
            await deleteClipboardImage(file);
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final peer = service.peers[_selected];
    final notice = _notice ?? service.warning;
    return Scaffold(
      backgroundColor: colors.muted.withValues(alpha: .4),
      body: Row(
        children: [
          _rail(),
          _sidebar(),
          Expanded(
            child: Column(
              children: [
                if (notice != null)
                  Container(
                    color: colors.muted,
                    padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                    child: Row(
                      children: [
                        Icon(
                          LucideIcons.circleAlert,
                          size: 15,
                          color: colors.destructive,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            notice,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        ShadIconButton.ghost(
                          icon: const Icon(LucideIcons.x, size: 14),
                          width: 28,
                          height: 28,
                          onPressed: () => setState(() {
                            _notice = null;
                            service.warning = null;
                          }),
                        ),
                      ],
                    ),
                  ),
                Expanded(child: peer == null ? _empty() : _conversation(peer)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
