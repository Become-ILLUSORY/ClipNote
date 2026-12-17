import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';

import 'spike_log.dart';

class _Result {
  _Result(this.name, this.ok, this.detail, this.ms);
  final String name;
  final bool ok;
  final String detail;
  final int ms;
}

/// Automated on-device self tests: device, PDF engine, layout, ink math, paint.
/// Every result is written to SpikeLog so one export captures the whole run.
class SelfTestSpike extends StatefulWidget {
  const SelfTestSpike({super.key});
  @override
  State<SelfTestSpike> createState() => _SelfTestSpikeState();
}

class _SelfTestSpikeState extends State<SelfTestSpike> {
  final _results = <_Result>[];
  bool _running = false;

  Future<void> _run(String name, Future<String> Function() body) async {
    final sw = Stopwatch()..start();
    try {
      final detail = await body();
      sw.stop();
      _results.add(_Result(name, true, detail, sw.elapsedMilliseconds));
      SpikeLog.log('selftest', 'PASS $name ${sw.elapsedMilliseconds}ms $detail');
    } catch (e) {
      sw.stop();
      _results.add(_Result(name, false, '$e', sw.elapsedMilliseconds));
      SpikeLog.log('selftest', 'FAIL $name ${sw.elapsedMilliseconds}ms $e');
    }
    if (mounted) setState(() {});
  }

  Future<void> _runAll() async {
    setState(() {
      _running = true;
      _results.clear();
    });
    SpikeLog.log('selftest', '=== run started ===');

    await _run('设备与屏幕', () async {
      final view = View.of(context);
      final size = view.physicalSize;
      return 'refresh=${view.display.refreshRate.toStringAsFixed(1)}Hz '
          'physical=${size.width.toInt()}x${size.height.toInt()} '
          'dpr=${view.devicePixelRatio} platform=${Platform.operatingSystem} '
          '${Platform.operatingSystemVersion}';
    });

    await _run('PDF 引擎：生成/打开/取字/坐标', () async {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/clipnote-selftest.pdf');
      await file.writeAsBytes(_makePdf(pages: 3));
      final doc = await PdfDocument.openFile(file.path);
      try {
        if (doc.pages.length != 3) throw 'pages=${doc.pages.length} != 3';
        final text = await doc.pages.first.loadText();
        if (text == null) throw 'loadText returned null';
        if (!text.fullText.contains('ClipNote')) {
          throw 'text missing marker: ${text.fullText.substring(0, math.min(60, text.fullText.length))}';
        }
        if (text.charRects.length < text.fullText.length * 0.8) {
          throw 'charRects=${text.charRects.length} vs chars=${text.fullText.length}';
        }
        final r = text.charRects.first;
        return 'pages=3 chars=${text.fullText.length} charRects=${text.charRects.length} '
            'firstRect=(${r.left.toStringAsFixed(1)},${r.top.toStringAsFixed(1)})-'
            '(${r.right.toStringAsFixed(1)},${r.bottom.toStringAsFixed(1)})';
      } finally {
        await doc.dispose();
      }
    });

    for (final count in [5000, 10000]) {
      await _run('脑图布局 $count 节点', () async {
        final pos = _layoutBench(count);
        return 'nodes=$count maxX=${pos.$1.toStringAsFixed(0)} maxY=${pos.$2.toStringAsFixed(0)}';
      });
    }

    await _run('墨迹数学 10000 点平滑+线宽', () async {
      var acc = 0.0;
      var prev = const Offset(0, 0);
      for (var i = 0; i < 10000; i++) {
        final p = Offset(i * 0.5, math.sin(i / 50) * 100);
        final pressure = 0.5 + 0.5 * math.sin(i / 200);
        final smoothed = Offset(
          prev.dx + (p.dx - prev.dx) * 0.6,
          prev.dy + (p.dy - prev.dy) * 0.6,
        );
        acc += (smoothed - prev).distance * (1.0 + 5.0 * pressure);
        prev = smoothed;
      }
      return 'checksum=${acc.toStringAsFixed(1)}';
    });

    await _run('画布绘制 5000 节点（离屏）', () async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final paint = Paint()..color = Colors.white;
      final border = Paint()
        ..color = const Color(0xFFD5DCEF)
        ..style = PaintingStyle.stroke;
      var drawn = 0;
      for (var i = 0; i < 5000; i++) {
        final rect = Rect.fromLTWH((i % 50) * 280.0, (i ~/ 50) * 54.0, 220, 40);
        if (!rect.overlaps(const Rect.fromLTWH(0, 0, 3392, 2400))) continue;
        canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(8)), paint);
        canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(8)), border);
        drawn++;
      }
      recorder.endRecording().dispose();
      return 'visibleDrawn=$drawn/5000';
    });

    SpikeLog.log('selftest', '=== run finished: '
        '${_results.where((r) => r.ok).length}/${_results.length} passed ===');
    setState(() => _running = false);
  }

  /// Deterministic tree + tidy layout, returns (maxX, maxY).
  (double, double) _layoutBench(int count) {
    final rnd = math.Random(42);
    final parents = <int>[-1];
    final queue = <int>[0];
    while (parents.length < count && queue.isNotEmpty) {
      final parent = queue.removeAt(0);
      final kids = 2 + rnd.nextInt(4);
      for (var k = 0; k < kids && parents.length < count; k++) {
        parents.add(parent);
        queue.add(parents.length - 1);
      }
    }
    final children = <int, List<int>>{};
    final depth = List<int>.filled(parents.length, 0);
    for (var i = 1; i < parents.length; i++) {
      children.putIfAbsent(parents[i], () => []).add(i);
      depth[i] = depth[parents[i]] + 1;
    }
    final ys = List<double>.filled(parents.length, 0);
    var row = 0;
    double layout(int id) {
      final kids = children[id] ?? const <int>[];
      final double y;
      if (kids.isEmpty) {
        y = row++ * 54.0;
      } else {
        final kidYs = kids.map(layout).toList();
        y = (kidYs.first + kidYs.last) / 2;
      }
      ys[id] = y;
      return y;
    }

    layout(0);
    return (
      depth.reduce(math.max) * 280.0,
      ys.reduce(math.max),
    );
  }

  /// Minimal valid PDF with extractable text, built byte-exact with xref.
  List<int> _makePdf({required int pages}) {
    final objects = <String>[];
    // 1 catalog, 2 pages, 3 font, then per page: page obj + content obj
    final pageObjIds = [for (var i = 0; i < pages; i++) 4 + i * 2];
    objects.add('<< /Type /Catalog /Pages 2 0 R >>');
    objects.add(
      '<< /Type /Pages /Kids [${pageObjIds.map((id) => '$id 0 R').join(' ')}] /Count $pages >>',
    );
    objects.add('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>');
    for (var i = 0; i < pages; i++) {
      final contentId = 5 + i * 2;
      objects.add(
        '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] '
        '/Contents $contentId 0 R /Resources << /Font << /F1 3 0 R >> >> >>',
      );
      final lines = [
        'ClipNote spike page ${i + 1}',
        'excerpt geometry test 0123456789',
        'The quick brown fox jumps over the lazy dog.',
      ];
      final stream = StringBuffer('BT /F1 18 Tf 56 760 Td 28 TL ');
      for (final line in lines) {
        stream.write('($line) Tj T* ');
      }
      stream.write('ET');
      final s = stream.toString();
      objects.add('<< /Length ${s.length} >>\nstream\n$s\nendstream');
    }

    final out = StringBuffer('%PDF-1.4\n');
    final offsets = <int>[];
    for (var i = 0; i < objects.length; i++) {
      offsets.add(out.length);
      out.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
    }
    final xrefPos = out.length;
    out.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
    for (final off in offsets) {
      out.write('${off.toString().padLeft(10, '0')} 00000 n \n');
    }
    out.write(
      'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n$xrefPos\n%%EOF',
    );
    return out.toString().codeUnits;
  }

  @override
  Widget build(BuildContext context) {
    final passed = _results.where((r) => r.ok).length;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Row(
            children: [
              FilledButton.icon(
                onPressed: _running ? null : _runAll,
                icon: const Icon(Icons.play_arrow),
                label: Text(_running ? '运行中…' : '运行全部自测'),
              ),
              const SizedBox(width: 12),
              FilledButton.tonalIcon(
                onPressed: () async {
                  final path = await SpikeLog.export();
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(path != null ? '日志已导出：$path' : '分享失败，日志已复制到剪贴板'),
                    ),
                  );
                },
                icon: const Icon(Icons.ios_share),
                label: Text('导出日志 (${SpikeLog.length})'),
              ),
              const SizedBox(width: 12),
              if (_results.isNotEmpty)
                Text('$passed/${_results.length} 通过',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
            ],
          ),
        ),
        Expanded(
          child: _results.isEmpty
              ? const Center(child: Text('Spike 4：自动化自测（设备/PDF引擎/布局/墨迹/绘制），结果自动进日志'))
              : ListView.builder(
                  itemCount: _results.length,
                  itemBuilder: (context, i) {
                    final r = _results[i];
                    return ListTile(
                      leading: Icon(
                        r.ok ? Icons.check_circle : Icons.error,
                        color: r.ok ? Colors.green : Colors.red,
                      ),
                      title: Text('${r.name} · ${r.ms}ms'),
                      subtitle: Text(r.detail),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
