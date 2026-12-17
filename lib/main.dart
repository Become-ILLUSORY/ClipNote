import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:pdfrx/pdfrx.dart';

import 'library.dart';
import 'review.dart';
import 'self_test.dart';
import 'spike_log.dart';

void main() {
  FlutterError.onError = (details) {
    SpikeLog.log('flutter-error', '${details.exception}\n${details.stack}');
    FlutterError.presentError(details);
  };
  SpikeLog.log('app', 'ClipNote spike started');
  runApp(const ClipNoteApp());
}

const kAccent = Color(0xFF0B6FE0);
const kSidebar = Color(0xFFDCE9F5);
const kSidebarDeep = Color(0xFFC9DDF2);
const kInk = Color(0xFF1C2733);
const kMuted = Color(0xFF7A8794);

class ClipNoteApp extends StatelessWidget {
  const ClipNoteApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ClipNote Spike',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: kAccent,
          brightness: Brightness.light,
        ).copyWith(primary: kAccent, surface: Colors.white),
        scaffoldBackgroundColor: Colors.white,
        cardTheme: CardThemeData(
          color: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFFE6ECF2)),
          ),
        ),
        chipTheme: ChipThemeData(
          backgroundColor: const Color(0xFFF0F4F8),
          selectedColor: const Color(0xFFDCE9F5),
          side: BorderSide.none,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
          ),
        ),
      ),
      home: const SpikeHome(),
    );
  }
}

class SpikeHome extends StatefulWidget {
  const SpikeHome({super.key});
  @override
  State<SpikeHome> createState() => _SpikeHomeState();
}

class _SpikeHomeState extends State<SpikeHome> {
  int _tab = 0;
  static const _items = [
    (Icons.home_outlined, '主页'),
    (Icons.style_outlined, '复习'),
    (Icons.draw_outlined, '手写'),
    (Icons.fact_check_outlined, '自测'),
  ];
  static const _titles = ['今天从哪里开始？', '间隔复习', '手写', '自动化自测'];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Row(
        children: [
          Container(
            width: 232,
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [kSidebar, kSidebarDeep],
              ),
            ),
            child: SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(20, 20, 20, 4),
                    child: Row(
                      children: [
                        Icon(Icons.edit_note, color: kAccent, size: 28),
                        SizedBox(width: 8),
                        Text('ClipNote',
                            style: TextStyle(
                                fontSize: 19, fontWeight: FontWeight.w800, color: kInk)),
                      ],
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(20, 2, 20, 16),
                    child: Text('摘录 · 脑图 · 复习',
                        style: TextStyle(fontSize: 12, color: kMuted)),
                  ),
                  for (var i = 0; i < _items.length; i++)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                      child: Material(
                        color: _tab == i ? Colors.white : Colors.transparent,
                        borderRadius: BorderRadius.circular(999),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: () => setState(() => _tab = i),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            child: Row(
                              children: [
                                Icon(_items[i].$1,
                                    size: 20,
                                    color: _tab == i ? kAccent : kMuted),
                                const SizedBox(width: 12),
                                Text(_items[i].$2,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight:
                                          _tab == i ? FontWeight.w700 : FontWeight.w500,
                                      color: kInk,
                                    )),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  const Spacer(),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(20, 0, 20, 6),
                    child: Text('我的笔记', style: TextStyle(fontSize: 13, color: kMuted)),
                  ),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(20, 0, 20, 6),
                    child: Text('收藏', style: TextStyle(fontSize: 13, color: kMuted)),
                  ),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(20, 0, 20, 20),
                    child: Text('设置', style: TextStyle(fontSize: 13, color: kMuted)),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: Column(
              children: [
                SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 18, 24, 6),
                    child: Row(
                      children: [
                        Text(_titles[_tab],
                            style: const TextStyle(
                                fontSize: 24, fontWeight: FontWeight.w800, color: kInk)),
                        const Spacer(),
                        const FpsMeter(),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: IndexedStack(
                    index: _tab,
                    children: const [LibraryPage(), ReviewPage(), InkSpike(), SelfTestSpike()],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Frame timing meter: avg fps + worst frame over the last ~90 frames.
class FpsMeter extends StatefulWidget {
  const FpsMeter({super.key});
  @override
  State<FpsMeter> createState() => _FpsMeterState();
}

class _FpsMeterState extends State<FpsMeter> {
  final _spans = <double>[];
  double _fps = 0;
  double _worstMs = 0;

  @override
  void initState() {
    super.initState();
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  @override
  void dispose() {
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    super.dispose();
  }

  void _onTimings(List<FrameTiming> timings) {
    for (final t in timings) {
      _spans.add(t.totalSpan.inMicroseconds / 1000.0);
    }
    if (_spans.length > 90) _spans.removeRange(0, _spans.length - 90);
    if (_spans.isEmpty || !mounted) return;
    final avg = _spans.reduce((a, b) => a + b) / _spans.length;
    setState(() {
      _fps = avg > 0 ? 1000.0 / avg : 0;
      _worstMs = _spans.reduce(math.max);
    });
  }

  @override
  Widget build(BuildContext context) {
    final refresh = View.of(context).display.refreshRate;
    return Center(
      child: Text(
        '${_fps.toStringAsFixed(0)} fps · worst ${_worstMs.toStringAsFixed(1)}ms · ${refresh.toStringAsFixed(0)}Hz',
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Spike 1: PDF text selection / excerpt geometry (pdfrx = PDFium)
// ---------------------------------------------------------------------------
class PdfSpike extends StatefulWidget {
  const PdfSpike({super.key});
  @override
  State<PdfSpike> createState() => _PdfSpikeState();
}

class _PdfSpikeState extends State<PdfSpike> {
  final _controller = PdfViewerController();
  String? _path;
  String _status = '选一个 PDF（最好是中文大文件）开始测试';
  String _selectionInfo = '长按/拖动选中一段文字，这里显示摘录文本与坐标';
  int _page = 1;
  DateTime? _pickTime;

  Future<void> _pick() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
    );
    final path = file?.path;
    if (path == null) return;
    SpikeState.lastPdfPath = path;
    setState(() {
      _path = path;
      _pickTime = DateTime.now();
      _status = '加载中…';
      _selectionInfo = '长按/拖动选中一段文字，这里显示摘录文本与坐标';
    });
  }

  Future<void> _onSelection(PdfTextSelection selection) async {
    if (!selection.hasSelectedText) {
      setState(() => _selectionInfo = '（无选中）');
      return;
    }
    final text = await selection.getSelectedText();
    final ranges = await selection.getSelectedTextRanges();
    final buf = StringBuffer()
      ..writeln('摘录 ${text.length} 字 · ${ranges.length} 个页段')
      ..writeln(text.length > 300 ? '${text.substring(0, 300)}…' : text);
    for (final r in ranges.take(5)) {
      final b = r.bounds;
      buf.writeln(
        'p${r.pageNumber} chars[${r.start},${r.end}) '
        'bounds=(${b.left.toStringAsFixed(1)},${b.top.toStringAsFixed(1)})-'
        '(${b.right.toStringAsFixed(1)},${b.bottom.toStringAsFixed(1)})',
      );
    }
    SpikeLog.log('pdf', 'selection ${text.length} chars ${ranges.length} ranges');
    if (mounted) setState(() => _selectionInfo = buf.toString().trim());
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Row(
            children: [
              FilledButton.icon(
                onPressed: _pick,
                icon: const Icon(Icons.folder_open),
                label: const Text('选 PDF'),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(_status, maxLines: 2, overflow: TextOverflow.ellipsis)),
              Text('第 $_page 页'),
            ],
          ),
        ),
        Expanded(
          child: _path == null
              ? const Center(child: Text('Spike 1：验证中文 PDF 摘录的字符坐标精度、跨页选择、大文件滚动帧率'))
              : PdfViewer.file(
                  _path!,
                  controller: _controller,
                  params: PdfViewerParams(
                    backgroundColor: const Color(0xFFF4F7FA),
                    textSelectionParams: PdfTextSelectionParams(
                      enabled: true,
                      onTextSelectionChange: _onSelection,
                    ),
                    onPageChanged: (page) => setState(() => _page = page ?? _page),
                    onDocumentLoadFinished: (ref, succeeded) {
                      final ms = _pickTime == null
                          ? -1
                          : DateTime.now().difference(_pickTime!).inMilliseconds;
                      SpikeLog.log('pdf', 'load succeeded=$succeeded ${ms}ms path=$_path');
                      setState(() => _status = succeeded ? '加载完成 ${ms}ms' : '加载失败');
                    },
                  ),
                ),
        ),
        Container(
          width: double.infinity,
          constraints: const BoxConstraints(maxHeight: 180),
          padding: const EdgeInsets.all(12),
          decoration: const BoxDecoration(
            color: Color(0xFFF4F8FC),
            border: Border(top: BorderSide(color: Color(0xFFE6ECF2))),
          ),
          child: SingleChildScrollView(
            child: SelectableText(_selectionInfo, style: const TextStyle(fontSize: 13)),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Spike 2: stylus ink — pressure/tilt/sampling-rate on real hardware.
// Device profile (OnePlus Pad 2 Pro OPD2413): pressure raw 0..16383,
// tilt ±60°, binary hover distance, BTN_STYLUS/STYLUS2, 144Hz panel.
// ---------------------------------------------------------------------------
class _InkPoint {
  _InkPoint(this.pos, this.pressure);
  final Offset pos;
  final double pressure;
}

class InkSpike extends StatefulWidget {
  const InkSpike({super.key});
  @override
  State<InkSpike> createState() => _InkSpikeState();
}

class _InkSpikeState extends State<InkSpike> {
  final _strokes = <List<_InkPoint>>[];
  List<_InkPoint>? _current;
  int? _activePointer;
  bool _stylusSeen = false;

  String _kind = '-';
  double _pressure = 0, _pressureMin = 1, _pressureMax = 0;
  double _tilt = 0, _orientation = 0, _distance = 0;
  int _buttons = 0;
  int _moveEvents = 0;
  final _intervalsUs = <int>[];
  Duration? _lastMoveTime;

  double get _samplingHz {
    if (_intervalsUs.length < 10) return 0;
    final sorted = [..._intervalsUs]..sort();
    final median = sorted[sorted.length ~/ 2];
    return median > 0 ? 1000000.0 / median : 0;
  }

  void _record(PointerEvent e) {
    _kind = e.kind.name;
    _pressure = e.pressure;
    if (e.pressure > 0) {
      _pressureMin = math.min(_pressureMin, e.pressure);
      _pressureMax = math.max(_pressureMax, e.pressure);
    }
    _tilt = e.tilt;
    _orientation = e.orientation;
    _distance = e.distance;
    _buttons = e.buttons;
  }

  void _down(PointerDownEvent e) {
    if (e.kind == ui.PointerDeviceKind.stylus ||
        e.kind == ui.PointerDeviceKind.invertedStylus) {
      _stylusSeen = true;
    } else if (_stylusSeen && e.kind == ui.PointerDeviceKind.touch) {
      return; // palm rejection
    }
    _activePointer = e.pointer;
    _current = [_InkPoint(e.localPosition, e.pressure)];
    _strokes.add(_current!);
    _lastMoveTime = e.timeStamp;
    setState(() => _record(e));
  }

  void _move(PointerMoveEvent e) {
    if (e.pointer != _activePointer || _current == null) return;
    _current!.add(_InkPoint(e.localPosition, e.pressure));
    _moveEvents++;
    if (_lastMoveTime != null) {
      final dt = (e.timeStamp - _lastMoveTime!).inMicroseconds;
      if (dt > 0 && dt < 100000) {
        _intervalsUs.add(dt);
        if (_intervalsUs.length > 600) _intervalsUs.removeAt(0);
      }
    }
    _lastMoveTime = e.timeStamp;
    setState(() => _record(e));
  }

  void _up(PointerEvent e) {
    if (e.pointer == _activePointer && _current != null) {
      SpikeLog.log('ink',
          'stroke end kind=${e.kind.name} points=${_current!.length} '
          'samplingHz=${_samplingHz.toStringAsFixed(0)} pressureMax=${_pressureMax.toStringAsFixed(3)} '
          'tiltDeg=${(_tilt * 180 / math.pi).toStringAsFixed(0)} buttons=$_buttons');
    }
    if (e.pointer == _activePointer) {
      _activePointer = null;
      _current = null;
    }
    setState(() => _record(e));
  }

  @override
  Widget build(BuildContext context) {
    final points = _strokes.fold<int>(0, (a, s) => a + s.length);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'kind=$_kind 压感=${_pressure.toStringAsFixed(3)} '
                  '(min ${_pressureMin.toStringAsFixed(3)} / max ${_pressureMax.toStringAsFixed(3)}) '
                  '倾斜=${(_tilt * 180 / math.pi).toStringAsFixed(0)}° '
                  '方位=${(_orientation * 180 / math.pi).toStringAsFixed(0)}° '
                  '悬停距离=$_distance 按键=$_buttons\n'
                  '采样≈${_samplingHz.toStringAsFixed(0)}Hz · move事件=$_moveEvents · '
                  '笔画=${_strokes.length} · 点=$points',
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(
                tooltip: '清空',
                onPressed: () => setState(() {
                  _strokes.clear();
                  _intervalsUs.clear();
                  _moveEvents = 0;
                  _pressureMin = 1;
                  _pressureMax = 0;
                }),
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
        ),
        Expanded(
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _down,
            onPointerMove: _move,
            onPointerUp: _up,
            onPointerCancel: _up,
            onPointerHover: (e) => setState(() => _record(e)),
            child: Container(
              color: Colors.white,
              child: CustomPaint(
                painter: _InkPainter(_strokes),
                size: Size.infinite,
              ),
            ),
          ),
        ),
        const Padding(
          padding: EdgeInsets.all(8),
          child: Text('Spike 2：用笔快速画圈/写字，看跟手程度、压感范围、采样率；手掌压屏应不产生笔画'),
        ),
      ],
    );
  }
}

class _InkPainter extends CustomPainter {
  _InkPainter(this.strokes);
  final List<List<_InkPoint>> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF111111)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    for (final stroke in strokes) {
      for (var i = 1; i < stroke.length; i++) {
        final a = stroke[i - 1], b = stroke[i];
        paint.strokeWidth = 1.0 + 5.0 * b.pressure.clamp(0.0, 1.0);
        canvas.drawLine(a.pos, b.pos, paint);
      }
      if (stroke.length == 1) {
        paint.strokeWidth = 1.0 + 5.0 * stroke.first.pressure.clamp(0.0, 1.0);
        canvas.drawPoints(ui.PointMode.points, [stroke.first.pos], paint);
      }
    }
  }

  @override
  bool shouldRepaint(_InkPainter old) => true;
}

// ---------------------------------------------------------------------------
// Spike 3: 5000-node mind-map canvas — viewport culling + LOD text.
// ---------------------------------------------------------------------------
class _Node {
  _Node(this.id, this.parent, this.depth, this.title);
  final int id;
  final int parent;
  final int depth;
  final String title;
  Offset pos = Offset.zero;
}

class MindSpike extends StatefulWidget {
  const MindSpike({super.key});
  @override
  State<MindSpike> createState() => _MindSpikeState();
}

class _MindSpikeState extends State<MindSpike> with SingleTickerProviderStateMixin {
  int _count = 5000;
  List<_Node> _nodes = [];
  double _scale = 0.6;
  Offset _offset = const Offset(40, 40);
  double _gestureScale = 1;
  Offset _gestureFocal = Offset.zero;
  Offset _gestureOffset = Offset.zero;
  int _visible = 0;
  late final AnimationController _anim;
  bool _autoPan = false;

  @override
  void initState() {
    super.initState();
    _build(_count);
    _anim = AnimationController(vsync: this, duration: const Duration(seconds: 8))
      ..addListener(() {
        if (!_autoPan) return;
        final t = _anim.value;
        setState(() {
          _offset = Offset(40 - t * 2600, 40 - math.sin(t * math.pi * 2) * 900);
        });
      });
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  void _build(int count) {
    final rnd = math.Random(42);
    final nodes = <_Node>[_Node(0, -1, 0, '根节点')];
    var next = 1;
    final queue = <int>[0];
    while (next < count && queue.isNotEmpty) {
      final parent = queue.removeAt(0);
      final kids = 2 + rnd.nextInt(4);
      for (var k = 0; k < kids && next < count; k++) {
        final depth = nodes[parent].depth + 1;
        nodes.add(_Node(next, parent, depth, '节点 $next · 摘录标题示例'));
        queue.add(next);
        next++;
      }
    }
    final children = <int, List<int>>{};
    for (final n in nodes) {
      if (n.parent >= 0) children.putIfAbsent(n.parent, () => []).add(n.id);
    }
    var row = 0;
    double layout(int id) {
      final kids = children[id] ?? const <int>[];
      final double y;
      if (kids.isEmpty) {
        y = row++ * 54.0;
      } else {
        final ys = kids.map(layout).toList();
        y = (ys.first + ys.last) / 2;
      }
      nodes[id].pos = Offset(nodes[id].depth * 280.0, y);
      return y;
    }

    layout(0);
    _nodes = nodes;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Row(
            children: [
              for (final c in [1000, 5000, 10000])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text('$c 节点'),
                    selected: _count == c,
                    onSelected: (_) => setState(() {
                      _count = c;
                      _build(c);
                      SpikeLog.log('mind', 'node count=$c');
                    }),
                  ),
                ),
              FilledButton.tonal(
                onPressed: () => setState(() {
                  _autoPan = !_autoPan;
                  if (_autoPan) {
                    _anim.repeat(reverse: true);
                  } else {
                    _anim.stop();
                  }
                }),
                child: Text(_autoPan ? '停' : '自动平移测帧率'),
              ),
              const SizedBox(width: 12),
              Text('缩放 ${_scale.toStringAsFixed(2)} · 可见 $_visible/${_nodes.length}'),
            ],
          ),
        ),
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onScaleStart: (d) {
              _gestureScale = _scale;
              _gestureFocal = d.focalPoint;
              _gestureOffset = _offset;
            },
            onScaleUpdate: (d) => setState(() {
              _scale = (_gestureScale * d.scale).clamp(0.05, 3.0);
              _offset = _gestureOffset + (d.focalPoint - _gestureFocal);
            }),
            child: Container(
              color: Colors.white,
              child: CustomPaint(
                painter: _MindPainter(
                  nodes: _nodes,
                  scale: _scale,
                  offset: _offset,
                  onVisible: (v) {
                    if (v != _visible) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) setState(() => _visible = v);
                      });
                    }
                  },
                ),
                size: Size.infinite,
              ),
            ),
          ),
        ),
        const Padding(
          padding: EdgeInsets.all(8),
          child: Text('Spike 3：双指缩放/拖动画布，或开自动平移，看右上角 fps 与 worst 帧时'),
        ),
      ],
    );
  }
}

class _MindPainter extends CustomPainter {
  _MindPainter({
    required this.nodes,
    required this.scale,
    required this.offset,
    required this.onVisible,
  });
  final List<_Node> nodes;
  final double scale;
  final Offset offset;
  final void Function(int) onVisible;

  static const _nodeW = 220.0;
  static const _nodeH = 40.0;
  final _textCache = <int, TextPainter>{};

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    canvas.scale(scale);
    final view = Rect.fromLTWH(
      -offset.dx / scale,
      -offset.dy / scale,
      size.width / scale,
      size.height / scale,
    ).inflate(300);

    final linePaint = Paint()
      ..color = const Color(0xFFB9D2EE)
      ..strokeWidth = 1.5 / scale
      ..style = PaintingStyle.stroke;
    final fillPaint = Paint()..color = Colors.white;
    final borderPaint = Paint()
      ..color = const Color(0xFFD9E4F0)
      ..strokeWidth = 1.0 / scale
      ..style = PaintingStyle.stroke;
    final showText = scale > 0.32;
    var visible = 0;

    for (final n in nodes) {
      final rect = Rect.fromLTWH(n.pos.dx, n.pos.dy, _nodeW, _nodeH);
      if (!rect.overlaps(view)) continue;
      visible++;
      if (n.parent >= 0) {
        final p = nodes[n.parent].pos;
        final from = Offset(p.dx + _nodeW, p.dy + _nodeH / 2);
        final to = Offset(n.pos.dx, n.pos.dy + _nodeH / 2);
        final midX = (from.dx + to.dx) / 2;
        final path = Path()
          ..moveTo(from.dx, from.dy)
          ..cubicTo(midX, from.dy, midX, to.dy, to.dx, to.dy);
        canvas.drawPath(path, linePaint);
      }
      final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(8));
      canvas.drawRRect(rrect, fillPaint);
      canvas.drawRRect(rrect, borderPaint);
      if (showText) {
        final tp = _textCache.putIfAbsent(n.id, () {
          return TextPainter(
            text: TextSpan(
              text: n.title,
              style: const TextStyle(fontSize: 14, color: Color(0xFF1A1A1A)),
            ),
            textDirection: TextDirection.ltr,
            maxLines: 1,
            ellipsis: '…',
          )..layout(maxWidth: _nodeW - 16);
        });
        tp.paint(canvas, rect.topLeft + const Offset(8, 11));
      }
    }
    canvas.restore();
    onVisible(visible);
  }

  @override
  bool shouldRepaint(_MindPainter old) =>
      old.scale != scale || old.offset != offset || old.nodes != nodes;
}
