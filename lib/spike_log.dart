import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// In-memory spike log with one-tap export (share sheet + clipboard fallback).
class SpikeLog {
  SpikeLog._();
  static final _entries = <String>[];
  static final _start = DateTime.now();

  static void log(String tag, String message) {
    final t = DateTime.now().difference(_start);
    final stamp =
        '${t.inMinutes.toString().padLeft(2, '0')}:${(t.inSeconds % 60).toString().padLeft(2, '0')}.${(t.inMilliseconds % 1000).toString().padLeft(3, '0')}';
    _entries.add('[$stamp][$tag] $message');
    if (_entries.length > 5000) _entries.removeAt(0);
  }

  static String get text => _entries.join('\n');
  static int get length => _entries.length;

  /// Writes the log to a file and opens the share sheet.
  /// Returns the file path, or null if sharing failed (log is then on clipboard).
  static Future<String?> export() async {
    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/clipnote-spike-log.txt');
    await file.writeAsString(
      'ClipNote spike log\nExported: ${DateTime.now().toIso8601String()}\n\n$text\n',
    );
    try {
      final result = await SharePlus.instance.share(
        ShareParams(files: [XFile(file.path)], title: 'ClipNote spike log'),
      );
      if (result.status == ShareResultStatus.success ||
          result.status == ShareResultStatus.dismissed) {
        return file.path;
      }
    } catch (_) {
      // fall through to clipboard
    }
    await Clipboard.setData(ClipboardData(text: text));
    return null;
  }
}

/// Shared spike state (e.g. last picked PDF so self tests can use real files).
class SpikeState {
  static String? lastPdfPath;
}
