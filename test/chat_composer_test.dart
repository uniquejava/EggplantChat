import 'dart:async';
import 'dart:io';

import 'package:eggplant_chat/chat_composer.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_quill/quill_delta.dart' show Delta;
import 'package:shadcn_ui/shadcn_ui.dart';

void main() {
  final delta = [
    {
      'insert': '你好',
      'attributes': {'bold': true},
    },
    {'insert': '\n'},
  ];

  Future<quill.QuillEditor> showComposer(
    WidgetTester tester, {
    required Future<void> Function(List<dynamic>) onSendText,
    Future<void> Function(File)? onSendFile,
    List<File> files = const [],
    void Function(String)? onError,
  }) async {
    await tester.pumpWidget(
      ShadApp(
        localizationsDelegates: const [
          quill.FlutterQuillLocalizations.delegate,
        ],
        home: Scaffold(
          body: ChatComposer(
            directory: Directory.systemTemp,
            draft: ChatDraft(delta: delta, files: files),
            onSendText: onSendText,
            onSendFile: onSendFile ?? (_) async {},
            onError: onError ?? (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
    final editor = tester.widget<quill.QuillEditor>(
      find.byType(quill.QuillEditor),
    );
    editor.focusNode.requestFocus();
    editor.controller.updateSelection(
      const TextSelection.collapsed(offset: 2),
      quill.ChangeSource.local,
    );
    await tester.pump();
    return editor;
  }

  testWidgets(
    'mixed rich paste keeps styled text and excludes embedded images',
    (tester) async {
      final errors = <String>[];
      final editor = await showComposer(
        tester,
        onSendText: (_) async {},
        onError: errors.add,
      );
      final mixed = Delta()
        ..insert('text', {'bold': true})
        ..insert({'image': 'inline.png'})
        ..insert(' after');
      // Exercise the same callback and null-fallback used by Quill rich paste.
      // ignore: experimental_member_use
      final filter = editor.controller.config.clipboardConfig!.onRichTextPaste!;
      final pasted = await filter(mixed, true) ?? mixed;
      expect(pasted.toJson(), [
        {
          'insert': 'text',
          'attributes': {'bold': true},
        },
        {'insert': ' after'},
      ]);
      final selectedText = editor.controller.document.toPlainText();
      final onlyImage = Delta()
        ..insert({'image': 'inline.png'})
        ..insert('\n');
      final rejected = await filter(onlyImage, true) ?? onlyImage;
      editor.controller.replaceText(
        0,
        2,
        rejected,
        const TextSelection.collapsed(offset: 0),
      );
      expect(editor.controller.document.toPlainText(), selectedText);
      expect(errors, hasLength(2));
    },
  );

  testWidgets(
    'bulk attachments scroll while the send button remains reachable',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(476, 420));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final files = List.generate(
        35,
        (i) => File('/tmp/long-attachment-file-name-$i.pdf'),
      );
      final sent = <File>[];
      await showComposer(
        tester,
        onSendText: (_) async {},
        onSendFile: (f) async => sent.add(f),
        files: files,
      );
      expect(tester.takeException(), isNull);
      final lastChip = find.text('long-attachment-file-name-34.pdf');
      await tester.ensureVisible(lastChip);
      await tester.tap(lastChip);
      await tester.pump();
      await tester.tap(find.text('发送'));
      await tester.pump();
      expect(sent, files.take(34).toList());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Enter clears immediately while delivery is pending', (
    tester,
  ) async {
    final delivery = Completer<void>();
    final sent = <List<dynamic>>[];
    final editor = await showComposer(
      tester,
      onSendText: (text) {
        sent.add(text);
        return delivery.future;
      },
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(sent.single, delta);
    expect(editor.controller.document.toPlainText(), '\n');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(sent, hasLength(1));
    delivery.complete();
    await tester.pump();
    expect(editor.controller.document.toPlainText(), '\n');
  });

  testWidgets('Shift Enter inserts a newline without sending', (tester) async {
    var sends = 0;
    final editor = await showComposer(
      tester,
      onSendText: (_) async {
        sends++;
      },
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(sends, 0);
    expect(editor.controller.document.toPlainText(), '你好\n\n');
  });

  testWidgets('IME confirmation does not send a message', (tester) async {
    var sends = 0;
    await showComposer(
      tester,
      onSendText: (_) async {
        sends++;
      },
    );
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '你好',
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange(start: 0, end: 2),
      ),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(sends, 0);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '你好',
        selection: TextSelection.collapsed(offset: 2),
      ),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(sends, 1);
  });

  testWidgets('failed handoff restores rich text and attachments', (
    tester,
  ) async {
    final delivery = Completer<void>();
    final errors = <String>[];
    final file = File('/tmp/draft.png');
    final editor = await showComposer(
      tester,
      files: [file],
      onSendText: (_) => delivery.future,
      onError: errors.add,
    );
    await tester.tap(find.text('发送'));
    await tester.pump();
    expect(editor.controller.document.toPlainText(), '\n');
    expect(find.text('draft.png'), findsNothing);
    delivery.completeError(StateError('test failure'));
    await tester.pump();
    expect(editor.controller.document.toDelta().toJson(), delta);
    expect(find.text('draft.png'), findsOneWidget);
    expect(errors.single, contains('发送失败'));
  });

  testWidgets('retry only sends the unaccepted remainder of a batch', (
    tester,
  ) async {
    final first = File('/tmp/accepted.png');
    final second = File('/tmp/failed.png');
    final third = File('/tmp/waiting.png');
    final attempts = <File>[];
    var texts = 0;
    final editor = await showComposer(
      tester,
      files: [first, second, third],
      onSendText: (_) async => texts++,
      onSendFile: (file) async {
        attempts.add(file);
        if (file == second && attempts.length == 2) {
          throw StateError('test failure');
        }
      },
    );
    await tester.tap(find.text('发送'));
    await tester.pump();
    expect(editor.controller.document.toPlainText(), '\n');
    expect(find.text('accepted.png'), findsNothing);
    expect(find.text('failed.png'), findsOneWidget);
    expect(find.text('waiting.png'), findsOneWidget);
    expect(attempts, [first, second]);

    await tester.tap(find.text('发送'));
    await tester.pump();
    expect(texts, 1);
    expect(attempts, [first, second, second, third]);
    expect(find.text('failed.png'), findsNothing);
    expect(find.text('waiting.png'), findsNothing);
  });
}
