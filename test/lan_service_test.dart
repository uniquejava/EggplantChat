import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:eggplant_chat/lan_service.dart';
import 'package:eggplant_chat/models.dart';
import 'package:eggplant_chat/rich_clipboard.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';

// Models the source growing between the preflight and the completed copy.
class GrowingFile extends Fake implements File {
  @override
  Uri get uri => Uri.file('growing.bin');

  @override
  Future<int> length() async => maxAttachmentSize;

  @override
  Future<File> copy(String path) async => OversizedSnapshot();
}

class OversizedSnapshot extends Fake implements File {
  @override
  Future<int> length() async => maxAttachmentSize + 1;
}

class _Headers extends Fake implements HttpHeaders {
  _Headers(this.values);
  final Map<String, String> values;
  @override
  String? value(String name) => values[name];
  @override
  ContentType? contentType;
}

class _Response extends Fake implements HttpResponse {
  _Response({required this.loseAck});
  final bool loseAck;
  @override
  int statusCode = 0;
  @override
  final headers = _Headers({});
  @override
  void write(Object? value) {}
  @override
  Future<HttpResponse> close() async {
    if (loseAck) throw const SocketException('Connection closed before ACK');
    return this;
  }
}

// Exercise commit and acknowledgement independently of OS socket buffering.
class _Upload extends Fake implements HttpRequest {
  _Upload(
    Peer peer,
    Map<String, dynamic> metadata,
    this.body, {
    bool loseAck = false,
  }) : response = _Response(loseAck: loseAck),
       headers = _Headers({
         'Authorization': 'Bearer ${peer.token}',
         'X-Chat-Metadata': base64Url.encode(utf8.encode(jsonEncode(metadata))),
       });
  final Stream<Uint8List> body;
  Duration? idleTimeout;
  @override
  final _Response response;
  @override
  final _Headers headers;
  @override
  final String method = 'POST';
  @override
  final Uri uri = Uri.parse('/v1/file');
  @override
  final int contentLength = 1;
  @override
  Stream<Uint8List> timeout(
    Duration limit, {
    void Function(EventSink<Uint8List>)? onTimeout,
  }) {
    idleTimeout = limit;
    return body.timeout(limit, onTimeout: onTimeout);
  }
}

void main() {
  late Directory temporary;
  late LanService a;
  late LanService b;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('eggplant-chat-test-');
    a = LanService(Directory('${temporary.path}/a'), deviceName: 'Mac A');
    b = LanService(Directory('${temporary.path}/b'), deviceName: 'Windows B');
    await Future.wait([
      a.start(listenPort: 0, discovery: false),
      b.start(listenPort: 0, discovery: false),
    ]);
  });

  tearDown(() async {
    await Future.wait([a.close(), b.close()]);
    await temporary.delete(recursive: true);
  });

  test('discovery ends and refresh receives a passive device reply', () async {
    await a.close();
    a = LanService(Directory('${temporary.path}/a'));
    await a.start(listenPort: 0);
    a.name = '👨‍👩‍👧‍👦' * maxDeviceNameLength;
    expect(a.discovering, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 3200));
    expect(a.discovering, isFalse);

    final socket = await RawDatagramSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    final replies = <Map<String, dynamic>>[];
    final subscription = socket.listen((event) {
      final packet = socket.receive();
      if (packet != null) {
        replies.add(
          jsonDecode(utf8.decode(packet.data)) as Map<String, dynamic>,
        );
      }
    });
    try {
      socket.send(
        utf8.encode(
          jsonEncode({
            'app': 'eggplant-chat',
            'v': 1,
            'id': b.id,
            'name': b.name,
            'port': b.port,
            'platform': 'windows',
            'discover': true,
          }),
        ),
        InternetAddress.loopbackIPv4,
        discoveryPort,
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(replies.single['id'], a.id);
      expect(replies.single['discover'], isFalse);
      expect(replies.single['name'], endsWith('…'));
      expect(
        utf8.encode(jsonEncode(replies.single)).length,
        lessThanOrEqualTo(2048),
      );
      expect(a.discovering, isFalse);
      a.refreshDevices();
      expect(a.discovering, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 3200));
      expect(a.discovering, isFalse);
    } finally {
      await subscription.cancel();
      socket.close();
    }
  });

  test(
    'an 80-character Unicode device name survives restart and connection',
    () async {
      final name = '😀' * maxDeviceNameLength;
      a.name = name;
      await a.save();
      await a.close();
      a = LanService(Directory('${temporary.path}/a'));
      await a.start(listenPort: 0, discovery: false);
      expect(a.name, name);
      await a.connect('127.0.0.1', b.port);
      expect(b.peers[a.id]!.name, name);
      expect(() => checkedDeviceName('${name}a'), throwsFormatException);
    },
  );

  test('delete persists locally without deleting remote history', () async {
    final peer = await a.connect('127.0.0.1', b.port);
    await a.sendText(peer, [
      {'insert': 'delete me\n'},
    ]);
    await a.deleteMessage(a.messages.single);
    expect(a.messages, isEmpty);
    expect(b.messages, hasLength(1));
    await a.close();
    a = LanService(Directory('${temporary.path}/a'));
    await a.start(listenPort: 0, discovery: false);
    expect(a.messages, isEmpty);
  });

  Future<Peer> connect() => a.connect('127.0.0.1', b.port);

  Future<HttpClientResponse> post(
    HttpClient client,
    String path,
    Object body, {
    String? token,
  }) async {
    final request = await client.postUrl(
      Uri.parse('https://127.0.0.1:${b.port}$path'),
    );
    if (token != null) request.headers.set('Authorization', 'Bearer $token');
    request.write(jsonEncode(body));
    return request.close();
  }

  test('connects directly without a code or an open dialog', () async {
    final peer = await connect();
    expect(peer.id, b.id);
    expect(b.peers[a.id]!.name, 'Mac A');
    final token = peer.token;
    final inboundToken = peer.inboundToken;
    final reconnected = await connect();
    expect(reconnected.token, token);
    expect(reconnected.inboundToken, inboundToken);
    expect(a.peers, hasLength(1));
    expect(b.peers, hasLength(1));
  });

  test('rejects invalid addresses and mismatched device identities', () async {
    for (final address in ['example.com', '8.8.8.8', '::1']) {
      await expectLater(a.connect(address, b.port), throwsFormatException);
    }
    await expectLater(
      a.connect('127.0.0.1', b.port, expectedId: newId()),
      throwsFormatException,
    );
    await expectLater(a.connect('127.0.0.1', a.port), throwsFormatException);
    expect(a.peers, isEmpty);
    expect(b.peers, isEmpty);
  });

  test(
    'rich text survives bidirectional HTTPS transfer, retry and restart',
    () async {
      final peer = await connect();
      final delta = [
        {
          'insert': '中文标题',
          'attributes': {'bold': true},
        },
        {
          'insert': '\n',
          'attributes': {'header': 2},
        },
        {'insert': '列表项目'},
        {
          'insert': '\n',
          'attributes': {'list': 'bullet'},
        },
        {'insert': '  final x = 1;  '},
        {
          'insert': '\n',
          'attributes': {'code-block': true},
        },
      ];
      await a.sendText(peer, delta);
      expect(a.messages.single.status, 'sent');
      expect(b.messages.single.delta, delta);
      expect(
        Document.fromJson(b.messages.single.delta!).toPlainText(),
        '中文标题\n列表项目\n  final x = 1;  \n',
      );
      expect(richTextHtml(delta), contains('<strong>中文标题</strong>'));
      expect(richTextHtml(delta), contains('<ul>'));
      await a.retry(a.messages.single);
      expect(b.messages, hasLength(1));
      await b.sendText(b.peers[a.id]!, [
        {'insert': '收到\n'},
      ]);
      expect(a.messages.last.plainText, '收到\n');
      final directory = a.directory;
      await a.close();
      a = LanService(directory);
      await a.start(listenPort: 0, discovery: false);
      expect(a.messages.first.delta, delta);
      expect(a.peers.values.single.fingerprint, b.fingerprint);
      final reconnected = await connect();
      await a.sendText(reconnected, [
        {'insert': '重启后直连\n'},
      ]);
      expect(a.messages.last.status, 'sent');
      expect(b.messages.last.plainText, '重启后直连\n');
      await b.sendText(b.peers[a.id]!, [
        {'insert': '重启后收到\n'},
      ]);
      expect(b.messages.last.plainText, '重启后收到\n');
      expect(a.messages.last.plainText, '重启后收到\n');
      expect(a.messages.last.status, 'sent');
    },
  );

  test(
    'streams attachments, keeps a local snapshot, and deduplicates retries',
    () async {
      final peer = await connect();
      final bytes = List.generate(256 * 1024 + 17, (i) => i % 251);
      final file = await File('${temporary.path}/报告与图片.bin')
          .writeAsBytes(bytes);
      await a.sendFile(peer, file);
      final received = b.messages.single;
      expect(received.status, 'sent');
      expect(received.name, '报告与图片.bin');
      expect(await File(received.path!).readAsBytes(), bytes);
      expect(received.digest, sha256.convert(bytes).toString());
      await file.delete();
      await a.retry(a.messages.single);
      expect(a.messages.single.status, 'sent');
      expect(b.messages, hasLength(1));
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aK1sAAAAASUVORK5CYII=',
      );
      final image = await File('${temporary.path}/图片.png').writeAsBytes(png);
      await a.sendFile(peer, image);
      expect(b.messages.last.kind, 'image');
      expect(await File(b.messages.last.path!).readAsBytes(), png);
      await b.sendFile(b.peers[a.id]!, image);
      expect(a.messages.last.outgoing, isFalse);
      expect(a.messages.last.status, 'sent');
      expect(await File(a.messages.last.path!).readAsBytes(), png);
    },
  );

  test('certificate pinning rejects a changed device certificate', () async {
    final peer = await connect();
    a.peers[peer.id] = Peer.fromJson({
      ...peer.toJson(),
      'fingerprint': '0' * 64,
    });
    await a.sendText(a.peers[peer.id]!, [
      {'insert': '不可泄露\n'},
    ]);
    expect(a.messages.single.status, 'failed');
    expect(b.messages, isEmpty);
  });

  test(
    'three attachments survive a connection taking over five seconds',
    () async {
      final peer = await connect();
      final relay = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final sockets = <Socket>[];
      var first = true;
      relay.listen((incoming) async {
        sockets.add(incoming);
        if (first) {
          first = false;
          await Future<void>.delayed(const Duration(seconds: 6));
        }
        final outgoing = await Socket.connect('127.0.0.1', b.port);
        sockets.add(outgoing);
        incoming.listen(
          outgoing.add,
          onDone: outgoing.destroy,
          onError: (Object _) => outgoing.destroy(),
        );
        outgoing.listen(
          incoming.add,
          onDone: incoming.destroy,
          onError: (Object _) => incoming.destroy(),
        );
      });
      addTearDown(() async {
        await relay.close();
        for (final socket in sockets) {
          socket.destroy();
        }
      });
      peer.port = relay.port;
      for (final (name, size) in [
        ('图片.png', 14 * 1024),
        ('大附件.bin', 4 * 1024 * 1024),
        ('文本.txt', 123),
      ]) {
        final file = await File('${temporary.path}/$name')
            .writeAsBytes(List.filled(size, 42));
        await a.sendFile(peer, file);
      }
      expect(a.messages.map((m) => m.status), everyElement('sent'));
      expect(b.messages, hasLength(3));
      for (final message in b.messages) {
        expect(await File(message.path!).length(), message.size);
        expect(
          (await sha256.bind(File(message.path!).openRead()).first).toString(),
          message.digest,
        );
      }
    },
  );

  test(
    'unauthenticated traffic and malformed documents are rejected',
    () async {
      final client = HttpClient()..badCertificateCallback = (_, _, _) => true;
      addTearDown(() => client.close(force: true));
      final unauthorized = await post(client, '/v1/message', {});
      expect(unauthorized.statusCode, HttpStatus.unauthorized);
      await unauthorized.drain<void>();
      final peer = await connect();
      final invalid = await post(client, '/v1/message', {
        'id': newId(),
        'kind': 'text',
        'delta': [
          {
            'insert': {'image': 'file:///private'},
          },
        ],
      }, token: peer.token);
      expect(invalid.statusCode, HttpStatus.badRequest);
      await invalid.drain<void>();
      expect(b.messages, isEmpty);
    },
  );

  test('failed file integrity checks remove partial files', () async {
    final peer = await connect();
    final client = HttpClient()..badCertificateCallback = (_, _, _) => true;
    addTearDown(() => client.close(force: true));
    final request = await client.postUrl(
      Uri.parse('https://127.0.0.1:${b.port}/v1/file'),
    );
    request.headers.set('Authorization', 'Bearer ${peer.token}');
    request.headers.set(
      'X-Chat-Metadata',
      base64Url.encode(
        utf8.encode(
          jsonEncode({
            'id': newId(),
            'kind': 'file',
            'name': '../../unsafe.txt',
            'size': 3,
            'digest': '0' * 64,
          }),
        ),
      ),
    );
    request.contentLength = 3;
    request.add([1, 2, 3]);
    final response = await request.close();
    expect(response.statusCode, HttpStatus.badRequest);
    await response.drain<void>();
    expect(b.messages.single.status, 'failed');
    expect(b.messages.single.path, isNull);
    final partials = await b.directory
        .list(recursive: true)
        .where((entry) => entry.path.endsWith('.part'))
        .toList();
    expect(partials, isEmpty);
  });

  test('simultaneous direct connections keep both directions usable', () async {
    await Future.wait([
      a.connect('127.0.0.1', b.port),
      b.connect('127.0.0.1', a.port),
    ]);
    await Future.wait([
      a.sendText(a.peers[b.id]!, [
        {'insert': '来自 A\n'},
      ]),
      b.sendText(b.peers[a.id]!, [
        {'insert': '来自 B\n'},
      ]),
    ]);
    expect(a.messages.where((m) => m.outgoing).single.status, 'sent');
    expect(b.messages.where((m) => m.outgoing).single.status, 'sent');
    expect(a.messages.where((m) => !m.outgoing).single.plainText, '来自 B\n');
    expect(b.messages.where((m) => !m.outgoing).single.plainText, '来自 A\n');
  });

  test(
    'direct connection cannot overwrite an existing device identity',
    () async {
      final peer = await connect();
      final client = HttpClient()..badCertificateCallback = (_, _, _) => true;
      addTearDown(() => client.close(force: true));
      final original = b.peers[a.id]!;
      for (final changes in [
        {'fingerprint': '0' * 64},
        {'token': newId() + newId()},
      ]) {
        final response = await post(client, '/v1/connect', {
          'targetId': b.id,
          'id': a.id,
          'name': a.name,
          'port': a.port,
          'platform': Platform.operatingSystem,
          'fingerprint': a.fingerprint,
          'token': peer.inboundToken,
          ...changes,
        });
        expect(response.statusCode, HttpStatus.badRequest);
        await response.drain<void>();
        expect(b.peers[a.id], same(original));
      }
    },
  );

  test('an initial sender disk failure leaves no outgoing message', () async {
    final peer = await connect();
    final blocker = await Directory('${a.directory.path}/state.json.tmp')
        .create();
    final file = await File('${temporary.path}/draft.bin').writeAsBytes([1, 2]);
    final delta = [
      {'insert': '保留草稿\n'},
    ];
    await expectLater(
      a.sendText(peer, delta),
      throwsA(isA<FileSystemException>()),
    );
    await expectLater(
      a.sendFile(peer, file),
      throwsA(isA<FileSystemException>()),
    );
    expect(a.messages, isEmpty);
    expect(b.messages, isEmpty);
    expect(await File(file.path).readAsBytes(), [1, 2]);
    expect(await Directory('${a.directory.path}/sent').list().isEmpty, isTrue);
    await blocker.delete();
    await a.sendText(peer, delta);
    expect(a.messages.single.status, 'sent');
    expect(b.messages.single.plainText, '保留草稿\n');
  });

  test('text retry persists a message after a failed disk write', () async {
    final peer = await connect();
    final blocker = await Directory('${b.directory.path}/state.json.tmp')
        .create();
    await a.sendText(peer, [
      {'insert': '必须保存\n'},
    ]);
    expect(a.messages.single.status, 'failed');
    await blocker.delete();
    await a.retry(a.messages.single);
    expect(a.messages.single.status, 'sent');
    final directory = b.directory;
    await b.close();
    b = LanService(directory);
    await b.start(listenPort: 0, discovery: false);
    expect(b.messages.single.plainText, '必须保存\n');
  });

  test(
    'delivery remains accepted when only the final disk write fails',
    () async {
      final peer = await connect();
      final blocker = Directory('${a.directory.path}/state.json.tmp');
      final subscription = b.changes.listen((_) {
        if (b.messages.isNotEmpty) blocker.createSync();
      });
      addTearDown(subscription.cancel);
      await a.sendText(peer, [
        {'insert': '已经发送\n'},
      ]);
      expect(a.messages.single.status, 'sent');
      expect(a.warning, contains('聊天记录保存失败'));
      final id = a.messages.single.id;
      expect(b.messages.single.id, id);
      await subscription.cancel();
      await blocker.delete();
      final directory = a.directory;
      await a.close();
      a = LanService(directory);
      await a.start(listenPort: 0, discovery: false);
      expect(a.messages.single.id, id);
      expect(a.messages.single.status, 'failed');
      await a.retry(a.messages.single);
      expect(a.messages.single.status, 'sent');
      expect(b.messages.single.id, id);
    },
  );

  test('a peer that stops reading times out the upload', () async {
    final peer = await connect();
    final security = SecurityContext()
      ..useCertificateChain('${b.directory.path}/certificate.pem')
      ..usePrivateKey('${b.directory.path}/private-key.pem');
    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      security,
    );
    addTearDown(() => server.close(force: true));
    final received = Completer<HttpRequest>();
    server.listen(received.complete);
    peer.port = server.port;
    final file = File('${temporary.path}/stalled.bin');
    final handle = await file.open(mode: FileMode.write);
    await handle.truncate(16 * 1024 * 1024);
    await handle.close();

    await runZoned(
      () => a.sendFile(peer, file),
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) {
          return parent.createTimer(
            zone,
            duration == const Duration(seconds: 30)
                ? const Duration(seconds: 1)
                : duration,
            callback,
          );
        },
      ),
    ).timeout(const Duration(seconds: 8));
    expect((await received.future).uri.path, '/v1/file');
    expect(a.messages.single.status, 'failed');
    expect(a.messages.single.error, contains('TimeoutException'));
    expect(a.messages.single.progress, lessThan(1));
  });

  test('restart marks interrupted incoming attachments as failed', () async {
    final peer = await connect();
    final file = await File('${temporary.path}/data.bin').writeAsBytes([1, 2]);
    await a.sendFile(peer, file);
    b.messages.single.status = 'receiving';
    b.messages.single.path = null;
    await b.save();
    final directory = b.directory;
    await b.close();
    b = LanService(directory);
    await b.start(listenPort: 0, discovery: false);
    expect(b.messages.single.status, 'failed');
  });

  test(
    'lost ACK and interrupted duplicate leave the committed file intact',
    () async {
      final peer = await connect();
      final bytes = Uint8List.fromList([42]);
      final metadata = {
        'id': newId(),
        'kind': 'file',
        'name': 'answer.bin',
        'size': bytes.length,
        'digest': sha256.convert(bytes).toString(),
      };
      final first = _Upload(peer, metadata, Stream.value(bytes), loseAck: true);
      await b.handleRequest(first);
      expect(b.messages.single.status, 'sent');
      final interrupted = _Upload(
        peer,
        metadata,
        Stream.error(TimeoutException('idle')),
      );
      await b.handleRequest(interrupted);
      expect(interrupted.idleTimeout, first.idleTimeout);
      expect(interrupted.idleTimeout, const Duration(seconds: 30));
      expect(interrupted.response.statusCode, 500);
      final replay = _Upload(peer, metadata, Stream.value(bytes));
      await b.handleRequest(replay);
      expect(replay.response.statusCode, 200);
      final saved = b.messages.single;
      expect(saved.status, 'sent');
      expect(await File(saved.path!).readAsBytes(), bytes);
    },
  );

  test('oversized snapshot never reaches local history', () async {
    final peer = await connect();
    await expectLater(a.sendFile(peer, GrowingFile()), throwsFormatException);
    expect(a.messages, isEmpty);
    expect(await Directory('${a.directory.path}/sent').list().isEmpty, isTrue);
    await a.close();
    a = LanService(Directory('${temporary.path}/a'));
    await a.start(listenPort: 0, discovery: false);
    expect(a.messages, isEmpty);
  });

  test(
    'old oversized outgoing snapshots keep the rest of history readable',
    () async {
      final peer = await connect();
      await a.sendText(peer, [
        {'insert': 'before the oversized snapshot\n'},
      ]);
      final directory = a.directory;
      await a.close();
      final stateFile = File('${directory.path}/state.json');
      final state =
          jsonDecode(await stateFile.readAsString()) as Map<String, dynamic>;
      (state['messages'] as List).add({
        'id': newId(),
        'peerId': peer.id,
        'kind': 'file',
        'outgoing': true,
        'time': DateTime.now().toIso8601String(),
        'size': maxAttachmentSize + 1,
        'digest': '0' * 64,
        'name': 'growing.bin',
        'status': 'sending',
      });
      await stateFile.writeAsString(jsonEncode(state));
      a = LanService(directory);
      await a.start(listenPort: 0, discovery: false);
      expect(a.messages.first.plainText, 'before the oversized snapshot\n');
      expect(a.messages.last.status, 'failed');
      await a.retry(a.messages.last);
      expect(a.messages.last.error, contains('10 GB'));
      expect(b.messages, hasLength(1));
    },
  );

  test(
    'first connection can resume after only the receiver saves it',
    () async {
      final blocker = await Directory('${a.directory.path}/state.json.tmp')
          .create();
      await expectLater(connect(), throwsA(isA<FileSystemException>()));
      expect(b.peers.containsKey(a.id), isTrue);
      final token = b.peers[a.id]!.token;
      await a.close();
      await blocker.delete();
      a = LanService(Directory('${temporary.path}/a'));
      await a.start(listenPort: 0, discovery: false);
      expect(a.peers, isEmpty);
      final peer = await connect();
      expect(peer.inboundToken, token);
      await b.sendText(b.peers[a.id]!, [
        {'insert': 'restored\n'},
      ]);
      expect(a.messages.single.plainText, 'restored\n');
    },
  );

  test(
    'startup removes orphaned partials and preserves completed files',
    () async {
      final peer = await connect();
      final file = await File('${temporary.path}/data.bin')
          .writeAsBytes([1, 2]);
      await a.sendFile(peer, file);
      final completed = File(b.messages.single.path!);
      final directory = b.directory;
      await b.close();
      final folder = await Directory(
        '${directory.path}/received/${a.id}/${newId()}',
      ).create(recursive: true);
      final partial = await File('${folder.path}/content.part')
          .writeAsBytes([1]);
      final unrelated = await File('${directory.path}/received/content.part')
          .writeAsBytes([2]);
      b = LanService(directory);
      await b.start(listenPort: 0, discovery: false);
      expect(await partial.exists(), isFalse);
      expect(await unrelated.readAsBytes(), [2]);
      expect(await completed.readAsBytes(), [1, 2]);
    },
  );

  test('authenticated presence persists the renamed peer', () async {
    final peer = await connect();
    b.name = 'Renamed B';
    await b.save();
    final directory = a.directory;
    await a.close();
    a = LanService(directory);
    await a.start(listenPort: 0);
    // An immediate startup probe reads the name from the authenticated peer.
    if (a.peers[peer.id]!.name != b.name) {
      await a.changes
          .firstWhere((_) => a.peers[peer.id]!.name == b.name)
          .timeout(const Duration(seconds: 5));
    }
    await a.close();
    a = LanService(directory);
    await a.start(listenPort: 0, discovery: false);
    expect(a.peers[peer.id]!.name, b.name);
  });

  test('document validation preserves whitespace and drops unsafe links', () {
    final delta = checkedDelta([
      {
        'insert': '  保留缩进\n\n',
        'attributes': {
          'bold': true,
          'link': 'javascript:alert(1)',
          'unknown': 7,
        },
      },
    ]);
    expect(delta.single['insert'], '  保留缩进\n\n');
    expect(delta.single['attributes'], {'bold': true});
    expect(
      () => checkedDelta([
        {'insert': 'missing newline'},
      ]),
      throwsFormatException,
    );
  });
}
