import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:pdfrx/pdfrx.dart';

import 'spike_log.dart';

class _Result {
  _Result(this.name, this.ok, this.detail, this.ms);
  final String name;
  final bool ok;
  final String detail;
  final int ms;
}

/// Automated on-device benchmarks against real paths: the user's own PDF,
/// real frame timings under animated canvas load, memory, render timings.
/// Every result is written to SpikeLog so one export captures the whole run.
class SelfTestSpike extends StatefulWidget {
  const SelfTestSpike({super.key});
  @override
  State<SelfTestSpike> createState() => _SelfTestSpikeState();
}

class _SelfTestSpikeState extends State<SelfTestSpike>
    with SingleTickerProviderStateMixin {
  final _results = <_Result>[];
  bool _running = false;
  late final AnimationController _probe;
  bool _probing = false;

  @override
  void initState() {
    super.initState();
    _probe = AnimationController(vsync: this, duration: const Duration(seconds: 3));
  }

  @override
  void dispose() {
    _probe.dispose();
    super.dispose();
  }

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

  String _pct(List<double> sorted, double p) =>
      sorted[math.min(sorted.length - 1, (sorted.length * p).floor())]
          .toStringAsFixed(1);

  Future<void> _runAll() async {
    setState(() {
      _running = true;
      _results.clear();
    });
    SpikeLog.log('selftest', '=== run started ===');

    await _run('设备/屏幕/内存', () async {
      final view = View.of(context);
      final size = view.physicalSize;
      final rssMb = ProcessInfo.currentRss / 1024 / 1024;
      return 'refresh=${view.display.refreshRate.toStringAsFixed(1)}Hz '
          'physical=${size.width.toInt()}x${size.height.toInt()} '
          'dpr=${view.devicePixelRatio} rss=${rssMb.toStringAsFixed(0)}MB '
          '${Platform.operatingSystemVersion}';
    });

    await _run('真实 PDF：打开/页数/取字/中文占比', () async {
      final path = SpikeState.lastPdfPath;
      if (path == null || !File(path).existsSync()) {
        throw '还没在主页选过 PDF，先去选一个真实文件再跑';
      }
      final sw = Stopwatch()..start();
      final doc = await PdfDocument.openFile(path);
      final openMs = sw.elapsedMilliseconds;
      try {
        final pages = doc.pages.length;
        var chars = 0, cjk = 0, rects = 0;
        final sample = math.min(pages, 5);
        final textSw = Stopwatch()..start();
        for (var i = 0; i < sample; i++) {
          final t = await doc.pages[i].loadText();
          if (t == null) continue;
          chars += t.fullText.length;
          rects += t.charRects.length;
          cjk += t.fullText.runes
              .where((r) => r >= 0x4E00 && r <= 0x9FFF)
              .length;
        }
        final fileMb = File(path).lengthSync() / 1024 / 1024;
        return 'file=${fileMb.toStringAsFixed(1)}MB pages=$pages open=${openMs}ms '
            'samplePages=$sample chars=$chars cjk=${chars == 0 ? 0 : (cjk * 100 ~/ chars)}% '
            'charRects=$rects textMs=${textSw.elapsedMilliseconds}';
      } finally {
        await doc.dispose();
      }
    });

    await _run('真实 PDF：页面渲染 1200px / 2400px', () async {
      final path = SpikeState.lastPdfPath;
      if (path == null || !File(path).existsSync()) throw '无真实 PDF';
      final doc = await PdfDocument.openFile(path);
      try {
        final page = doc.pages.first;
        Future<int> renderAt(double w) async {
          final sw = Stopwatch()..start();
          final img = await page.render(
            fullWidth: w,
            fullHeight: w * page.height / page.width,
          );
          final ms = sw.elapsedMilliseconds;
          img?.dispose();
          return ms;
        }

        final a = await renderAt(1200);
        final b = await renderAt(2400);
        final c = await renderAt(2400);
        return 'page=${page.width.toStringAsFixed(0)}x${page.height.toStringAsFixed(0)}pt '
            'render1200=${a}ms render2400=${b}ms render2400again=${c}ms';
      } finally {
        await doc.dispose();
      }
    });

    await _run('脑图布局 5000/10000（5 次中位数）', () async {
      int medianMs(int count) {
        final times = <int>[];
        for (var i = 0; i < 5; i++) {
          final sw = Stopwatch()..start();
          _layoutBench(count);
          times.add(sw.elapsedMilliseconds);
        }
        times.sort();
        return times[2];
      }

      return 'layout5000=${medianMs(5000)}ms layout10000=${medianMs(10000)}ms';
    });

    await _run('画布帧时：5000 节点动画平移 3 秒', () async {
      final spans = <double>[];
      void onTimings(List<FrameTiming> timings) {
        for (final t in timings) {
          spans.add(t.totalSpan.inMicroseconds / 1000.0);
        }
      }

      SchedulerBinding.instance.addTimingsCallback(onTimings);
      setState(() => _probing = true);
      _probe.reset();
      await _probe.forward();
      setState(() => _probing = false);
      SchedulerBinding.instance.removeTimingsCallback(onTimings);
      if (spans.length < 30) throw '只采到 ${spans.length} 帧';
      final sorted = [...spans]..sort();
      final avg = spans.reduce((a, b) => a + b) / spans.length;
      final jank16 = spans.where((s) => s > 16.7).length;
      final jank33 = spans.where((s) => s > 33.3).length;
      return 'frames=${spans.length} fps=${(1000 / avg).toStringAsFixed(0)} '
          'p50=${_pct(sorted, 0.5)}ms p95=${_pct(sorted, 0.95)}ms '
          'worst=${sorted.last.toStringAsFixed(1)}ms '
          'jank>16.7ms=$jank16 jank>33ms=$jank33';
    });

    await _run('墨迹管线：250Hz 输入按帧批处理', () async {
      // Simulate 10s of 250Hz stylus input processed in 120fps frame batches:
      // smoothing + width + path building must fit in the frame budget.
      final frameTimes = <double>[];
      var prev = const Offset(0, 0);
      var i = 0;
      for (var frame = 0; frame < 600; frame++) {
        final sw = Stopwatch()..start();
        final path = Path();
        for (var k = 0; k < 2; k++, i++) {
          final p = Offset(i * 0.5, math.sin(i / 50) * 100);
          final smoothed = Offset(
            prev.dx + (p.dx - prev.dx) * 0.6,
            prev.dy + (p.dy - prev.dy) * 0.6,
          );
          path.lineTo(smoothed.dx, smoothed.dy);
          prev = smoothed;
        }
        frameTimes.add(sw.elapsedMicroseconds / 1000.0);
      }
      frameTimes.sort();
      return 'perFrame p50=${_pct(frameTimes, 0.5)}ms p95=${_pct(frameTimes, 0.95)}ms '
          'worst=${frameTimes.last.toStringAsFixed(2)}ms (预算 8.3ms@120Hz)';
    });

    SpikeLog.log('selftest', '=== run finished: '
        '${_results.where((r) => r.ok).length}/${_results.length} passed ===');
    setState(() => _running = false);
  }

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
    return (depth.reduce(math.max) * 280.0, ys.reduce(math.max));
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
        if (_probing)
          SizedBox(
            height: 220,
            child: AnimatedBuilder(
              animation: _probe,
              builder: (context, _) => CustomPaint(
                painter: _ProbePainter(_probe.value),
                size: Size.infinite,
              ),
            ),
          ),
        Expanded(
          child: _results.isEmpty
              ? const Center(
                  child: Text('先在主页选一个真实 PDF，再跑自测：真实文件取字/渲染、画布帧时分位数、内存'),
                )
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

/// Paints 5000 culled nodes with text while panning — the frame probe load.
class _ProbePainter extends CustomPainter {
  _ProbePainter(this.t);
  final double t;
  final _cache = <int, TextPainter>{};

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(40 - t * 2600, 20 - math.sin(t * math.pi * 2) * 500);
    canvas.scale(0.6);
    final view = Rect.fromLTWH(
      (t * 2600 - 40) / 0.6,
      (math.sin(t * math.pi * 2) * 500 - 20) / 0.6,
      size.width / 0.6,
      size.height / 0.6,
    ).inflate(300);
    final fill = Paint()..color = Colors.white;
    final border = Paint()
      ..color = const Color(0xFFD9E4F0)
      ..style = PaintingStyle.stroke;
    for (var i = 0; i < 5000; i++) {
      final rect = Rect.fromLTWH((i % 8) * 280.0, (i ~/ 8) * 54.0, 220, 40);
      if (!rect.overlaps(view)) continue;
      final rr = RRect.fromRectAndRadius(rect, const Radius.circular(8));
      canvas.drawRRect(rr, fill);
      canvas.drawRRect(rr, border);
      final tp = _cache.putIfAbsent(i, () {
        return TextPainter(
          text: TextSpan(
            text: '节点 $i · 摘录标题示例',
            style: const TextStyle(fontSize: 14, color: Color(0xFF1C2733)),
          ),
          textDirection: ui.TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: 204);
      });
      tp.paint(canvas, rect.topLeft + const Offset(8, 11));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ProbePainter old) => old.t != t;
}
