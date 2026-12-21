import 'dart:async';
import 'dart:io';

import 'package:eggplant_chat/app_theme.dart';
import 'package:eggplant_chat/chat_composer.dart';
import 'package:eggplant_chat/chat_screen.dart';
import 'package:eggplant_chat/lan_service.dart';
import 'package:eggplant_chat/message_bubble.dart';
import 'package:eggplant_chat/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:url_launcher/link.dart';
import 'package:window_manager/window_manager.dart';

class RecordingService extends LanService {
  RecordingService() : super(Directory.systemTemp, deviceName: 'Mac A') {
    id = newId();
  }

  final connections = <(String, int, String?)>[];
  Future<void>? pendingText;

  @override
  int get port => lanPort;

  @override
  Future<Peer> connect(
    String host,
    int remotePort, {
    String? expectedId,
  }) async {
    connections.add((host, remotePort, expectedId));
    final peer = Peer(
      id: expectedId ?? newId(),
      name: 'Mac Studio',
      host: host,
      port: remotePort,
      platform: 'macos',
    )..lastSeen = DateTime.now();
    peers[peer.id] = peer;
    notify();
    return peer;
  }

  @override
  Future<void> sendText(Peer peer, List<dynamic> delta) async {
    await pendingText;
    messages.add(
      ChatMessage(
        id: newId(),
        peerId: peer.id,
        outgoing: true,
        kind: 'text',
        time: DateTime.now(),
        delta: checkedDelta(delta),
      ),
    );
    notify();
  }
}

void main() {
  Future<void> showScreen(
    WidgetTester tester,
    RecordingService service, {
    bool dark = false,
  }) async {
    tester.view.physicalSize = const Size(1180, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ShadApp(
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        darkTheme: ShadThemeData(
          brightness: Brightness.dark,
          colorScheme: const ShadZincColorScheme.dark(),
        ),
        localizationsDelegates: const [
          quill.FlutterQuillLocalizations.delegate,
        ],
        home: ChatScreen(service: service, onToggleTheme: () {}),
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));
  }

  Future<void> closeScreen(WidgetTester tester, LanService service) async {
    await tester.pumpWidget(const SizedBox.shrink());
    final closing = service.close();
    await tester.pump();
    await closing;
  }

  for (final dark in [false, true]) {
    testWidgets('links remain readable across chat surfaces (dark: $dark)', (
      tester,
    ) async {
      const url = 'https://www.baidu.com';
      final delta = [
        {
          'insert': url,
          'attributes': {'link': url},
        },
        {'insert': ' '},
        {
          'insert': 'Styled link',
          'attributes': {
            'link': url,
            'underline': true,
            'color': '#F4F4F5',
            'background': '#FFFFFF',
          },
        },
        {'insert': '\n'},
      ];
      final service = RecordingService();
      final peer = Peer(
        id: newId(),
        name: '对方',
        host: '192.168.1.2',
        port: lanPort,
        platform: 'macos',
      );
      service.peers[peer.id] = peer;
      for (final outgoing in [false, true]) {
        service.messages.add(
          ChatMessage(
            id: newId(),
            peerId: peer.id,
            outgoing: outgoing,
            kind: 'text',
            time: DateTime.now(),
            delta: delta,
          ),
        );
      }
      await showScreen(tester, service, dark: dark);
      final composer = find.byType(ChatComposer);
      final editor = tester.widget<quill.QuillEditor>(
        find.descendant(of: composer, matching: find.byType(quill.QuillEditor)),
      );
      editor.controller.document = quill.Document.fromJson(delta);
      await tester.pump();

      final colors = ShadTheme.of(tester.element(composer)).colorScheme;
      final outgoingBackground = dark
          ? AppTheme.outgoingBubbleDark
          : AppTheme.outgoingBubbleLight;
      for (final (surface, background) in [
        (composer, colors.background),
        (find.byType(MessageBubble).at(0), colors.muted),
        (find.byType(MessageBubble).at(1), outgoingBackground),
      ]) {
        for (final label in [url, 'Styled link']) {
          final richText = tester.widget<RichText>(
            find.descendant(
              of: surface,
              matching: find.textContaining(label, findRichText: true),
            ),
          );
          TextStyle? linkStyle;
          richText.text.visitChildren((span) {
            if (span is TextSpan && span.text == label) linkStyle = span.style;
            return true;
          });
          final style = linkStyle!;
          final foreground = style.color!.computeLuminance();
          final backdrop = Color.alphaBlend(
            style.backgroundColor ?? Colors.transparent,
            background,
          ).computeLuminance();
          final ratio = (foreground > backdrop)
              ? (foreground + .05) / (backdrop + .05)
              : (backdrop + .05) / (foreground + .05);
          expect(ratio, greaterThanOrEqualTo(4.5), reason: '$surface: $label');
          expect(style.decoration, TextDecoration.underline);
          expect(style.decorationColor, style.color);
        }
      }
      await closeScreen(tester, service);
    });
  }

  testWidgets('failed handoff restores the originating conversation draft', (
    tester,
  ) async {
    final delivery = Completer<void>();
    final service = RecordingService()..pendingText = delivery.future;
    for (final name in ['设备 B', '设备 C']) {
      final peer = Peer(
        id: newId(),
        name: name,
        host: '192.168.1.2',
        port: lanPort,
        platform: 'macos',
      );
      service.peers[peer.id] = peer;
    }
    await showScreen(tester, service);
    quill.QuillController controller() => tester
        .widget<quill.QuillEditor>(find.byType(quill.QuillEditor))
        .controller;
    controller().document = quill.Document.fromJson([
      {'insert': '待发送\n'},
    ]);
    await tester.pump();
    await tester.tap(find.text('发送'));
    await tester.pump();
    await tester.tap(find.text('设备 C').first);
    await tester.pump();
    await tester.tap(find.text('设备 B').first);
    await tester.pump();
    expect(find.text('发送中'), findsOneWidget);
    delivery.completeError(StateError('test failure'));
    await tester.pump();
    expect(controller().document.toPlainText(), '待发送\n');
    await closeScreen(tester, service);
  });

  testWidgets(
    'dates are centered groups, including midnight, without per-message times',
    (tester) async {
      final service = RecordingService();
      final peer = Peer(
        id: newId(),
        name: '对方',
        host: '192.168.1.2',
        port: lanPort,
        platform: 'windows',
      );
      service.peers[peer.id] = peer;
      final now = DateTime.now();
      final yesterday = DateTime(now.year, now.month, now.day - 1);
      final times = [
        DateTime(yesterday.year, yesterday.month, yesterday.day, 23, 40),
        DateTime(yesterday.year, yesterday.month, yesterday.day, 23, 42),
        DateTime(yesterday.year, yesterday.month, yesterday.day, 23, 58),
        DateTime(now.year, now.month, now.day, 0, 1),
      ];
      final oldDate = '${yesterday.month}月${yesterday.day}日';
      for (var i = 0; i < times.length; i++) {
        service.messages.add(
          ChatMessage(
            id: newId(),
            peerId: peer.id,
            outgoing: i.isOdd,
            kind: 'text',
            time: times[i],
            delta: [
              {'insert': '消息 $i\n'},
            ],
          ),
        );
      }
      await showScreen(tester, service);
      for (final label in ['$oldDate  23:40', '$oldDate  23:58', '00:01']) {
        final date = find.text(label);
        expect(date, findsOneWidget);
        expect(tester.getCenter(date).dx, 762);
      }
      expect(find.text('$oldDate  23:42'), findsNothing);
      expect(find.text('${now.month}月${now.day}日  00:01'), findsNothing);
      for (final time in ['23:40', '23:42', '23:58']) {
        expect(find.text(time), findsNothing);
      }
      expect(tester.takeException(), isNull);
      await closeScreen(tester, service);
    },
  );

  for (final platform in ['macos', 'windows', 'linux', 'unknown']) {
    testWidgets('device avatar uses $platform identity in list and header', (
      tester,
    ) async {
      final service = RecordingService();
      final peer = Peer(
        id: newId(),
        name: '设备',
        host: '192.168.1.2',
        port: lanPort,
        platform: platform,
      );
      service.peers[peer.id] = peer;
      await showScreen(tester, service);
      if (platform == 'unknown') {
        expect(find.byIcon(LucideIcons.monitor), findsNWidgets(2));
      } else {
        final icons = tester.widgetList<SvgPicture>(find.byType(SvgPicture));
        expect(
          icons.where(
            (icon) =>
                icon.bytesLoader is SvgAssetLoader &&
                (icon.bytesLoader as SvgAssetLoader).assetName ==
                    'assets/platforms/$platform.svg',
          ),
          hasLength(2),
        );
      }
      expect(tester.takeException(), isNull);
      await closeScreen(tester, service);
    });
  }

  testWidgets('clicking a nearby device connects without a dialog', (
    tester,
  ) async {
    final service = RecordingService();
    final nearby = Peer(
      id: newId(),
      name: 'Mac Studio',
      host: '192.168.3.11',
      port: lanPort,
      platform: 'macos',
    )..lastSeen = DateTime.now();
    service.nearby[nearby.id] = nearby;
    await showScreen(tester, service);
    await tester.tap(find.text('Mac Studio'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(service.connections, [('192.168.3.11', lanPort, nearby.id)]);
    expect(
      find.byType(DragToMoveArea),
      findsNWidgets(Platform.isMacOS ? 3 : 2),
    );
    expect(find.byType(ShadDialog), findsNothing);
    expect(find.text('Mac Studio'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
    await closeScreen(tester, service);
  });

  testWidgets('settings About links to the author and the original project', (
    tester,
  ) async {
    final service = RecordingService();
    await showScreen(tester, service);
    await tester.tap(find.byIcon(LucideIcons.settings));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关于 EggplantChat'));
    await tester.pumpAndSettle();
    expect(find.text('作者 · uniquejava'), findsOneWidget);
    expect(tester.widgetList<Link>(find.byType(Link)).map((link) => link.uri), [
      Uri.parse('https://github.com/uniquejava'),
      Uri.parse('https://github.com/uniquejava/EggplantChat'),
    ]);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('本机设置'), findsOneWidget);
    Navigator.of(tester.element(find.text('本机设置'))).pop();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    await closeScreen(tester, service);
  });

  testWidgets('a fixed IP connects with no pairing code field', (tester) async {
    final service = RecordingService();
    await showScreen(tester, service);
    await tester.tap(find.text('通过 IP 连接'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('对方配对码'), findsNothing);
    expect(find.text('六位数字'), findsNothing);
    final host = find
        .descendant(
          of: find.byType(ShadDialog),
          matching: find.byType(ShadInput),
        )
        .first;
    await tester.enterText(host, '192.168.3.11');
    await tester.tap(find.text('连接'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(service.connections, [('192.168.3.11', lanPort, null)]);
    expect(find.byType(ShadDialog), findsNothing);
    expect(find.text('Mac Studio'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
    await closeScreen(tester, service);
  });

  testWidgets(
    'chat editor sends rich text and keeps separate conversation drafts',
    (tester) async {
      tester.view.physicalSize = const Size(1180, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final service = RecordingService();
      final first = Peer(
        id: newId(),
        name: '设备 B',
        host: '192.168.1.2',
        port: lanPort,
        platform: 'windows',
      );
      final second = Peer(
        id: newId(),
        name: '设备 C',
        host: '192.168.1.3',
        port: lanPort,
        platform: 'macos',
      );
      service.peers.addAll({first.id: first, second.id: second});
      await tester.pumpWidget(
        ShadApp(
          localizationsDelegates: const [
            quill.FlutterQuillLocalizations.delegate,
          ],
          home: ChatScreen(service: service, onToggleTheme: () {}),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull);
      final delta = [
        {
          'insert': '带格式消息',
          'attributes': {'bold': true},
        },
        {'insert': '\n'},
      ];
      var editor = tester.widget<quill.QuillEditor>(
        find.byType(quill.QuillEditor).first,
      );
      editor.controller.document = quill.Document.fromJson(delta);
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('设备 C').first);
      await tester.pump(const Duration(milliseconds: 250));
      editor = tester.widget<quill.QuillEditor>(
        find.byType(quill.QuillEditor).first,
      );
      expect(editor.controller.document.toPlainText(), '\n');
      await tester.tap(find.text('设备 B').first);
      await tester.pump(const Duration(milliseconds: 250));
      editor = tester.widget<quill.QuillEditor>(
        find.byType(quill.QuillEditor).first,
      );
      expect(editor.controller.document.toDelta().toJson(), delta);
      await tester.tap(find.text('发送'));
      await tester.pump(const Duration(milliseconds: 250));
      expect(service.messages.single.delta, delta);
      expect(service.messages.single.peerId, first.id);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      final closing = service.close();
      await tester.pump();
      await closing;
    },
  );
}
