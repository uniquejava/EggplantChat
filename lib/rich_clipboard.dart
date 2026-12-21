import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:super_clipboard/super_clipboard.dart';
import 'package:vsc_quill_delta_to_html/vsc_quill_delta_to_html.dart';

import 'models.dart';

final _ownedClipboardFiles = Expando<FileSystemEntity>();

Future<void> deleteClipboardImage(File file) async {
  final owned = _ownedClipboardFiles[file];
  if (owned == null) return;
  await _discard(owned);
  _ownedClipboardFiles[file] = null;
}

final _cacheId = RegExp(r'^[a-f0-9]{32}$');
final _oldScreenshot = RegExp(r'^[a-f0-9]{32}\.png$');

Future<void> _discard(FileSystemEntity entry) async {
  try {
    await entry.delete(recursive: entry is Directory);
  } on FileSystemException {
    // Cleanup is best-effort and retried at startup.
  }
}

Future<String> _directoryKey(Directory folder) async {
  final path = await folder.resolveSymbolicLinks();
  return Platform.isWindows ? path.toLowerCase() : path;
}

// A clipboard manager can republish the same file URI after native ownership
// changes. Keep the export while that URI is still on the system clipboard.
Future<Set<String>?> _clipboardDirectories() async {
  try {
    final clipboard = SystemClipboard.instance;
    if (clipboard == null) return null;
    final parents = <String>{};
    final reader = await clipboard.read();
    for (final item in reader.items) {
      final uri = await item.readValue(Formats.fileUri);
      if (uri != null) {
        final parent = File.fromUri(uri).parent;
        if (await parent.exists()) {
          parents.add(await _directoryKey(parent));
        }
      }
    }
    return parents;
  } on Object {
    return null;
  }
}

Future<void> _discardUnusedExport(Directory folder) async {
  final retained = await _clipboardDirectories();
  if (retained == null || !await folder.exists()) return;
  try {
    if (!retained.contains(await _directoryKey(folder))) {
      await _discard(folder);
    }
  } on FileSystemException {
    // Startup cleanup may already have removed the export.
  }
}

Future<void> cleanupClipboardDrafts(Directory directory) async {
  final staging = Directory('${directory.path}/clipboard');
  try {
    if (await staging.exists()) {
      await for (final entry in staging.list(followLinks: false)) {
        final name = entry.uri.pathSegments.where((s) => s.isNotEmpty).last;
        if ((entry is File && _oldScreenshot.hasMatch(name)) ||
            (entry is Directory && _cacheId.hasMatch(name))) {
          await _discard(entry);
        }
      }
    }
    final exports = Directory('${directory.path}/clipboard-exports');
    if (!await exports.exists()) return;
    final retained = await _clipboardDirectories();
    if (retained == null) return;
    await for (final entry in exports.list(followLinks: false)) {
      if (entry is Directory &&
          _cacheId.hasMatch(
            entry.uri.pathSegments.where((s) => s.isNotEmpty).last,
          ) &&
          !retained.contains(await _directoryKey(entry))) {
        await _discard(entry);
      }
    }
  } on Exception {
    // A busy clipboard or inaccessible cache must not prevent startup.
  }
}

String richTextHtml(List<dynamic> delta) => QuillDeltaToHtmlConverter(
  delta.map((op) => Map<String, dynamic>.from(op)).toList(),
  ConverterOptions.forEmail(),
).convert();

Future<void> copyRichText(ChatMessage message) async {
  final clipboard = SystemClipboard.instance;
  if (clipboard == null) throw UnsupportedError('系统剪贴板暂不可用');
  final item = DataWriterItem()
    ..add(Formats.plainText(message.plainText))
    ..add(Formats.htmlText(richTextHtml(message.delta!)));
  await clipboard.write([item]);
}

Future<void> copyMessage(ChatMessage message, Directory directory) async {
  if (message.kind == 'text') return copyRichText(message);
  final clipboard = SystemClipboard.instance;
  if (clipboard == null) throw UnsupportedError('系统剪贴板暂不可用');
  final source = File(message.path!);
  final item = DataWriterItem();
  if (message.kind == 'image') {
    final bytes = await source.readAsBytes();
    const pngHeader = [137, 80, 78, 71, 13, 10, 26, 10];
    if (bytes.length >= pngHeader.length &&
        pngHeader.asMap().entries.every(
          (entry) => bytes[entry.key] == entry.value,
        )) {
      item.add(Formats.png(bytes));
      await clipboard.write([item]);
      return;
    }
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      final frame = await codec.getNextFrame();
      try {
        final bytes = await frame.image.toByteData(
          format: ui.ImageByteFormat.png,
        );
        if (bytes == null) throw StateError('无法读取图片');
        item.add(Formats.png(bytes.buffer.asUint8List()));
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  } else {
    final folder = Directory('${directory.path}/clipboard-exports/${newId()}');
    var name = (message.name ?? '附件')
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
        .replaceFirst(RegExp(r'[. ]+$'), '');
    if (name.isEmpty) name = '附件';
    await folder.create(recursive: true);
    try {
      final copy = await source.copy('${folder.path}/$name');
      item.add(Formats.fileUri(copy.uri));
      item.onDisposed.addListener(
        () => unawaited(_discardUnusedExport(folder)),
      );
      await clipboard.write([item]);
    } catch (_) {
      await _discard(folder);
      rethrow;
    }
    return;
  }
  await clipboard.write([item]);
}

Future<List<File>> clipboardAttachments(Directory directory) async {
  final clipboard = SystemClipboard.instance;
  if (clipboard == null) return [];
  final reader = await clipboard.read();
  final files = <File>[];
  try {
    for (final item in reader.items) {
      final uri = await item.readValue(Formats.fileUri);
      if (uri == null) continue;
      final file = File.fromUri(uri);
      if (!await FileSystemEntity.isFile(file.path)) {
        throw const FormatException('请选择文件；文件夹可压缩后发送');
      }
      // Our clipboard exports disappear when the clipboard changes. Give the
      // pending draft its own copy so it can be sent after another paste.
      final exports = Directory('${directory.path}/clipboard-exports');
      if (await exports.exists() &&
          await FileSystemEntity.identical(
            file.parent.parent.path,
            exports.path,
          )) {
        final folder = Directory('${directory.path}/clipboard/${newId()}');
        await folder.create(recursive: true);
        try {
          final copy = await file.copy(
            '${folder.path}/${file.uri.pathSegments.last}',
          );
          _ownedClipboardFiles[copy] = folder;
          files.add(copy);
        } catch (_) {
          await _discard(folder);
          rethrow;
        }
      } else {
        files.add(file);
      }
    }
    if (files.isNotEmpty) return files;
  } catch (_) {
    for (final file in files) {
      await deleteClipboardImage(file);
    }
    rethrow;
  }
  // Prefer rich text when an application offers both HTML and an image preview.
  if (reader.canProvide(Formats.htmlText) || !reader.canProvide(Formats.png)) {
    return [];
  }
  final result = Completer<File>();
  final progress = reader.getFile(Formats.png, (image) async {
    File? file;
    try {
      final folder = Directory('${directory.path}/clipboard');
      await folder.create(recursive: true);
      file = File('${folder.path}/${newId()}.png');
      await file.create(exclusive: true);
      _ownedClipboardFiles[file] = file;
      final sink = file.openWrite();
      try {
        await sink.addStream(image.getStream());
      } finally {
        await sink.close();
      }
      result.complete(file);
    } on Object catch (error, stack) {
      if (file != null) await deleteClipboardImage(file);
      result.completeError(error, stack);
    }
  }, onError: (error) => result.completeError(error));
  return progress == null ? [] : [await result.future];
}
