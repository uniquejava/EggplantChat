import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:eggplant_chat/models.dart';
import 'package:eggplant_chat/rich_clipboard.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:super_clipboard/super_clipboard.dart';

// Run with EGGPLANT_CHAT_TEST_PASTEBOARD=1 flutter test -d macos
// integration_test/rich_clipboard_test.dart.
void main() {
  // Native clipboard I/O works with the test window in the background, where
  // macOS may stop providing the display frames normally awaited by pump().
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.benchmarkLive;

  testWidgets('multiple file URIs, owned export lifetime and restart cleanup', (
    tester,
  ) async {
    const channel = MethodChannel('eggplant_chat/test_pasteboard');
    expect(await channel.invokeMethod<bool>('isIsolated'), isTrue);
    final folder = await Directory.systemTemp.createTemp('chat-files-');
    addTearDown(() => folder.delete(recursive: true));
    final first = await File('${folder.path}/one.txt').writeAsString('one');
    final second = await File('${folder.path}/two.pdf').writeAsString('two');
    final clipboard = SystemClipboard.instance!;
    await clipboard.write([
      for (final f in [first, second])
        DataWriterItem()..add(Formats.fileUri(f.uri)),
    ]);
    final attachments = await clipboardAttachments(folder);
    expect(attachments.map((f) => f.uri.pathSegments.last), [
      'one.txt',
      'two.pdf',
    ]);
    for (final file in attachments) {
      await deleteClipboardImage(file);
      expect(await file.exists(), isTrue);
    }

    final stale = await File('${folder.path}/clipboard/${newId()}.png')
        .create(recursive: true);
    final foreign = await File('${folder.path}/clipboard/untouched.png')
        .create();
    await copyMessage(
      ChatMessage(
        id: newId(),
        peerId: newId(),
        outgoing: true,
        kind: 'file',
        time: DateTime.now(),
        path: first.path,
        name: 'original.txt',
      ),
      folder,
    );
    final exportUri = (await (await clipboard.read()).readValue(
      Formats.fileUri,
    ))!;
    final exported = File.fromUri(exportUri);
    await cleanupClipboardDrafts(folder);
    expect(await stale.exists(), isFalse);
    expect(await foreign.exists(), isTrue);
    expect(await exported.readAsString(), 'one');
    final staged = (await clipboardAttachments(folder)).single;
    expect(staged.uri.pathSegments.last, 'original.txt');
    expect(
      await FileSystemEntity.identical(exported.path, staged.path),
      isFalse,
    );
    await clipboard.write([
      DataWriterItem()..add(Formats.plainText('new clipboard')),
    ]);
    final deadline = DateTime.now().add(const Duration(seconds: 6));
    while (await exported.exists() && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(await exported.exists(), isFalse);
    expect(await staged.readAsString(), 'one');
    await deleteClipboardImage(staged);
    expect(await staged.exists(), isFalse);
    expect(await first.exists(), isTrue);
  }, skip: !Platform.isMacOS);

  // Both fixtures contain the same red and green pixels. The PNG takes the
  // original-bytes path and the BMP exercises conversion to a clipboard PNG.
  const fixtures = {
    'png': 'iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAYAAAD0In+KAAAAEUlEQVR4nGP4z8Dwn+G/4H8AERoEDpUxifkAAAAASUVORK5CYII=',
    'bmp': 'Qk0+AAAAAAAAADYAAAAoAAAAAgAAAAEAAAABABgAAAAAAAgAAAAAAAAAAAAAAAAAAAAAAAAAAAD/Ef8AAAA=',
  };
  for (final fixture in fixtures.entries) {
    testWidgets(
      'copies original ${fixture.key} pixels through the native pasteboard',
      (_) async {
        const channel = MethodChannel('eggplant_chat/test_pasteboard');
        expect(await channel.invokeMethod<bool>('isIsolated'), isTrue);
        final folder = await Directory.systemTemp.createTemp('chat-clipboard-');
        addTearDown(() => folder.delete(recursive: true));
        final source = await File('${folder.path}/selected.${fixture.key}')
            .writeAsBytes(base64Decode(fixture.value));
        final message = ChatMessage(
          id: newId(),
          peerId: newId(),
          outgoing: false,
          kind: 'image',
          time: DateTime.now(),
          name: source.uri.pathSegments.last,
          path: source.path,
        );
        const limit = Duration(seconds: 10);
        await copyMessage(message, folder).timeout(
          limit,
          onTimeout: () => throw TestFailure(
            'copyMessage did not finish for ${fixture.key}',
          ),
        );
        final attachments = await clipboardAttachments(folder).timeout(
          limit,
          onTimeout: () => throw TestFailure(
            'Reading PNG from the pasteboard did not finish',
          ),
        );
        final pasted = attachments.single;
        final codec = await ui
            .instantiateImageCodec(await pasted.readAsBytes())
            .timeout(limit);
        try {
          final readBack = (await codec.getNextFrame().timeout(limit)).image;
          try {
            expect((readBack.width, readBack.height), (2, 1));
            final bytes = (await readBack.toByteData().timeout(limit))!;
            expect(
              bytes.buffer.asUint8List(),
              orderedEquals([255, 0, 0, 255, 0, 255, 17, 255]),
            );
          } finally {
            readBack.dispose();
          }
        } finally {
          codec.dispose();
        }
        await deleteClipboardImage(File(pasted.path));
        expect(await pasted.exists(), isTrue);
        await deleteClipboardImage(pasted);
        expect(await pasted.exists(), isFalse);
        await deleteClipboardImage(source);
        expect(await source.exists(), isTrue);
      },
      skip: !Platform.isMacOS,
    );
  }
}
