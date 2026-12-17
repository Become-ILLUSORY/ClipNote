import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:share_plus/share_plus.dart';

import 'data.dart';
import 'ink.dart';
import 'spike_log.dart';

enum MindLayout { right, left, both }

const kNodeColors = <int>[
  0xFF0B6FE0, 0xFF12A594, 0xFF30A46C, 0xFFF5A524,
  0xFFE5484D, 0xFF8E4EC6, 0xFFE93D82, 0xFF5A6B7A,
];

/// Split workspace: document left, mind map right, draggable divider.
class WorkspacePage extends StatefulWidget {
  const WorkspacePage({super.key, required this.store, required this.book});
  final ClipStore store;
  final Book book;

  @override
  State<WorkspacePage> createState() => _WorkspacePageState();
}

class _WorkspacePageState extends State<WorkspacePage> {
  final _pdf = PdfViewerController();
  List<NoteNode> _notes = [];
  double _ratio = 0.55;
  String? _pendingText;
  int? _pendingPage;
  List<Map<String, Object?>>? _pendingBounds;
  int? _selectedNoteId;
  int _currentPage = 1;

  // Excerpt pen
  bool _excerptMode = false;
  bool _autoNode = true;
  bool _autoExtend = true;
  int? _penPage;
  PdfPageRawText? _penText;
  int? _penStart;
  int? _penEnd;
  final _pageTextCache = <int, PdfPageRawText?>{};
  int? _penPointer;
  final _touchPointers = <int, Offset>{};
  String? _lastExcerptKey;
  DateTime? _lastExcerptAt;

  // Mind canvas
  MindLayout _layoutMode = MindLayout.right;
  double _scale = 0.85;
  Offset _offset = const Offset(24, 24);
  final _textCache = <String, TextPainter>{};
  final _undoStack = <String>[];
  final _redoStack = <String>[];

  // Pointer tracking for mind canvas (pan / pinch / node drag)
  final _pointers = <int, Offset>{};
  Offset? _lastFocal;
  double? _lastPinchDist;
  int? _dragNoteId;
  Offset? _dragPos; // canvas coords of dragged node top-left
  Offset _dragGrab = Offset.zero;
  int? _dropTargetId;
  bool _dragMoved = false;
  DateTime? _downTime;
  Offset? _downPos;
  int? _downNoteId;

  // Ink layer
  InkTool _inkTool = InkTool.select;
  int _inkColor = 0xFF1C2733;
  double _inkWidth = 3;
  List<InkStroke> _strokes = [];
  List<List<double>> _curPoints = [];
  String? _curSurface;
  int? _curPage;
  List<Offset> _curScreen = [];
  List<Offset> _lasso = [];
  String? _lassoSurface;
  Set<int> _lassoSelected = {};
  Offset? _lassoDragLast;
  bool _stylusSeen = false;
  final _inkUndo = <void Function()>[];

  static const _nodeW = 228.0;
  static const _nodeH = 46.0;

  @override
  void initState() {
    super.initState();
    _currentPage = widget.book.lastPage;
    widget.store.touchBook(widget.book.id);
    _strokes = widget.store.strokesForBook(widget.book.id);
    _metaDoc().then((_) { if (mounted) setState(() {}); });
    _reload();
  }

  void _reload() {
    _notes = widget.store.notesForBook(widget.book.id);
    _textCache.clear();
  }

  void _pushUndo() {
    _undoStack.add(jsonEncode([for (final n in _notes) n.toJson()]));
    if (_undoStack.length > 60) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  void _restore(String snapshot) {
    final list = [
      for (final j in jsonDecode(snapshot) as List)
        NoteNode.fromJson(j as Map<String, dynamic>),
    ];
    widget.store.restoreNotes(widget.book.id, list);
    setState(() {
      _selectedNoteId = null;
      _reload();
    });
  }

  void _undo() {
    if (_undoStack.isEmpty) return;
    _redoStack.add(jsonEncode([for (final n in _notes) n.toJson()]));
    _restore(_undoStack.removeLast());
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    _undoStack.add(jsonEncode([for (final n in _notes) n.toJson()]));
    _restore(_redoStack.removeLast());
  }

  // ---------- excerpt (long-press selection + excerpt pen) ----------
  Future<void> _onSelection(PdfTextSelection selection) async {
    if (!selection.hasSelectedText) {
      setState(() => _pendingText = null);
      return;
    }
    final text = await selection.getSelectedText();
    final ranges = await selection.getSelectedTextRanges();
    if (!mounted || text.trim().isEmpty) return;
    setState(() {
      _pendingText = text.trim();
      _pendingPage = ranges.isEmpty ? _pdf.pageNumber : ranges.first.pageNumber;
      _pendingBounds = [
        for (final r in ranges)
          {
            'page': r.pageNumber,
            'start': r.start,
            'end': r.end,
            'l': r.bounds.left,
            't': r.bounds.top,
            'r': r.bounds.right,
            'b': r.bounds.bottom,
          },
      ];
    });
  }

  Future<PdfPageRawText?> _textOf(PdfPage page) async {
    if (_pageTextCache.containsKey(page.pageNumber)) {
      return _pageTextCache[page.pageNumber];
    }
    final t = await page.loadText();
    _pageTextCache[page.pageNumber] = t;
    return t;
  }

  int? _charAt(PdfPageRawText text, PdfPoint point) {
    var best = -1;
    var bestDist = double.infinity;
    for (var i = 0; i < text.charRects.length; i++) {
      final r = text.charRects[i];
      if (r.isEmpty) continue;
      final cx = (r.left + r.right) / 2;
      final cy = (r.top + r.bottom) / 2;
      final d = (point.x - cx).abs() + (point.y - cy).abs() * 4;
      if (d < bestDist) {
        bestDist = d;
        best = i;
      }
    }
    return best < 0 ? null : best;
  }

  bool _isPen(PointerEvent e) =>
      e.kind == ui.PointerDeviceKind.stylus ||
      e.kind == ui.PointerDeviceKind.invertedStylus;

  Future<void> _penDown(PointerDownEvent e) async {
    if (!_isPen(e)) {
      // Finger in excerpt mode pans the document, never selects.
      _touchPointers[e.pointer] = e.localPosition;
      return;
    }
    if (_penPointer != null) return;
    _penPointer = e.pointer;
    final local = e.localPosition;
    final hit = _pdf.getPdfPageHitTestResult(local, useDocumentLayoutCoordinates: false);
    if (hit == null) return;
    final text = await _textOf(hit.page);
    if (text == null || !mounted) return;
    final idx = _charAt(text, hit.offset);
    setState(() {
      _penPage = hit.page.pageNumber;
      _penText = text;
      _penStart = idx;
      _penEnd = idx;
    });
  }

  void _penMove(PointerMoveEvent e) {
    if (!_isPen(e)) {
      final prev = _touchPointers[e.pointer];
      if (prev != null && _touchPointers.length == 1) {
        final delta = e.localPosition - prev;
        _pdf.value = Matrix4.translationValues(delta.dx, delta.dy, 0) * _pdf.value;
      }
      _touchPointers[e.pointer] = e.localPosition;
      return;
    }
    if (e.pointer != _penPointer) return;
    final local = e.localPosition;
    if (_penText == null || _penPage == null) return;
    final hit = _pdf.getPdfPageHitTestResult(local, useDocumentLayoutCoordinates: false);
    if (hit == null || hit.page.pageNumber != _penPage) return;
    final idx = _charAt(_penText!, hit.offset);
    if (idx != null && idx != _penEnd) setState(() => _penEnd = idx);
  }

  void _penUp(PointerEvent e) {
    if (!_isPen(e)) {
      _touchPointers.remove(e.pointer);
      return;
    }
    if (e.pointer != _penPointer) return;
    _penPointer = null;
    final text = _penText;
    if (text == null || _penStart == null || _penEnd == null || _penPage == null) {
      setState(() {
        _penStart = null;
        _penEnd = null;
      });
      return;
    }
    var start = math.min(_penStart!, _penEnd!);
    var end = math.max(_penStart!, _penEnd!) + 1;
    if (_autoExtend) {
      const stops = '。！？；.!?;\n';
      while (start > 0 && !stops.contains(text.fullText[start - 1])) {
        start--;
      }
      while (end < text.fullText.length && !stops.contains(text.fullText[end - 1])) {
        end++;
      }
    }
    final excerpt = text.fullText.substring(start, end).trim();
    double? l, t, r, b;
    for (var i = start; i < end && i < text.charRects.length; i++) {
      final cr = text.charRects[i];
      if (cr.isEmpty) continue;
      l = l == null ? cr.left : math.min(l, cr.left);
      t = t == null ? cr.top : math.max(t, cr.top);
      r = r == null ? cr.right : math.max(r, cr.right);
      b = b == null ? cr.bottom : math.min(b, cr.bottom);
    }
    setState(() {
      _pendingText = excerpt.isEmpty ? null : excerpt;
      _pendingPage = _penPage;
      _pendingBounds = [
        {'page': _penPage, 'start': start, 'end': end, 'l': l, 't': t, 'r': r, 'b': b},
      ];
      _penStart = null;
      _penEnd = null;
    });
    SpikeLog.log('excerpt-pen', 'page=$_penPage chars=${excerpt.length} auto=$_autoNode');
    final key = '$_penPage:$start:$end';
    final now = DateTime.now();
    final duplicate = key == _lastExcerptKey &&
        _lastExcerptAt != null &&
        now.difference(_lastExcerptAt!).inSeconds < 3;
    _lastExcerptKey = key;
    _lastExcerptAt = now;
    if (duplicate) {
      setState(() => _pendingText = null);
      return;
    }
    if (_autoNode && excerpt.isNotEmpty) _excerpt();
  }

  List<Rect> _penPreviewRects() {
    final text = _penText;
    if (text == null || _penStart == null || _penEnd == null || _penPage == null) {
      return const [];
    }
    final start = math.min(_penStart!, _penEnd!);
    final end = math.max(_penStart!, _penEnd!);
    final rects = <Rect>[];
    for (var i = start; i <= end && i < text.charRects.length; i++) {
      final cr = text.charRects[i];
      if (cr.isEmpty) continue;
      final docRect = _pdf.calcRectForRectInsidePage(pageNumber: _penPage!, rect: cr);
      rects.add(MatrixUtils.transformRect(_pdf.value, docRect));
    }
    return rects;
  }

  void _excerpt() {
    final text = _pendingText;
    if (text == null) return;
    _pushUndo();
    final title = text.length > 80 ? '${text.substring(0, 80)}…' : text;
    final parent = _notes.where((n) => n.id == _selectedNoteId).firstOrNull;
    final note = widget.store.addNote(
      bookId: widget.book.id,
      parentId: _selectedNoteId,
      title: title,
      page: _pendingPage,
      bounds: _pendingBounds,
      color: parent?.color ?? 0xFF0B6FE0,
    );
    SpikeLog.log('excerpt', 'note=${note.id} page=$_pendingPage chars=${text.length}');
    setState(() {
      _pendingText = null;
      _reload();
    });
  }

  // ---------- mind layout ----------
  /// Returns node positions and the side (+1 right / -1 left) each node grows to.
  ({Map<int, Offset> pos, Map<int, int> side, Set<int> visible}) _layout() {
    final children = <int?, List<NoteNode>>{};
    for (final n in _notes) {
      children.putIfAbsent(n.parentId, () => []).add(n);
    }
    final pos = <int, Offset>{};
    final side = <int, int>{};
    final visible = <int>{};
    var rowRight = 0;
    var rowLeft = 0;

    double place(NoteNode n, int depth, int s) {
      visible.add(n.id);
      side[n.id] = s;
      final kids = n.folded ? const <NoteNode>[] : (children[n.id] ?? const <NoteNode>[]);
      final double y;
      if (kids.isEmpty) {
        if (s > 0) {
          y = rowRight++ * 58.0;
        } else {
          y = rowLeft++ * 58.0;
        }
      } else {
        final ys = kids.map((k) => place(k, depth + 1, s)).toList();
        y = (ys.first + ys.last) / 2;
      }
      pos[n.id] = Offset(s * depth * 264.0, y);
      return y;
    }

    final roots = children[null] ?? const <NoteNode>[];
    for (var i = 0; i < roots.length; i++) {
      final s = switch (_layoutMode) {
        MindLayout.right => 1,
        MindLayout.left => -1,
        MindLayout.both => i.isEven ? 1 : -1,
      };
      place(roots[i], 0, s);
    }
    return (pos: pos, side: side, visible: visible);
  }

  int _descendantCount(int id) {
    final children = <int?, List<NoteNode>>{};
    for (final n in _notes) {
      children.putIfAbsent(n.parentId, () => []).add(n);
    }
    var count = 0;
    void walk(int cur) {
      for (final k in children[cur] ?? const <NoteNode>[]) {
        count++;
        walk(k.id);
      }
    }

    walk(id);
    return count;
  }

  bool _hasChildren(int id) => _notes.any((n) => n.parentId == id);

  // ---------- highlight overlay ----------
  List<({Rect rect, int noteId, int color})> _highlightRects() {
    try {
      return _highlightRectsInner();
    } catch (_) {
      return const [];
    }
  }

  List<({Rect rect, int noteId, int color})> _highlightRectsInner() {
    if (!_pdf.isReady) return const [];
    final out = <({Rect rect, int noteId, int color})>[];
    final seen = <String>{};
    for (final n in _notes) {
      if (n.boundsJson == null) continue;
      try {
        final bounds = jsonDecode(n.boundsJson!) as List;
        for (final b in bounds) {
          final m = b as Map<String, dynamic>;
          final page = m['page'] as int?;
          final l = (m['l'] as num?)?.toDouble();
          final t = (m['t'] as num?)?.toDouble();
          final r = (m['r'] as num?)?.toDouble();
          final bo = (m['b'] as num?)?.toDouble();
          if (page == null || l == null || t == null || r == null || bo == null) {
            continue;
          }
          if (!seen.add('$page:$l:$t:$r:$bo')) continue;
          final docRect = _pdf.calcRectForRectInsidePage(
            pageNumber: page,
            rect: PdfRect(l, t, r, bo),
          );
          out.add((
            rect: MatrixUtils.transformRect(_pdf.value, docRect),
            noteId: n.id,
            color: n.color,
          ));
        }
      } catch (_) {
        // malformed bounds: skip
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        title: Text(widget.book.title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        actions: [
          IconButton(
            tooltip: '大纲',
            onPressed: _showOutline,
            icon: const Icon(Icons.list_alt_outlined),
          ),
          IconButton(
            tooltip: '全文搜索',
            onPressed: _showSearch,
            icon: const Icon(Icons.search),
          ),
          IconButton(
            tooltip: '跳到页',
            onPressed: _showPageJump,
            icon: const Icon(Icons.find_in_page_outlined),
          ),
          IconButton(
            tooltip: '撤销',
            onPressed: _undoStack.isEmpty ? null : _undo,
            icon: const Icon(Icons.undo),
          ),
          IconButton(
            tooltip: '重做',
            onPressed: _redoStack.isEmpty ? null : _redo,
            icon: const Icon(Icons.redo),
          ),
          Center(
            child: Text('第 $_currentPage 页 · ${_notes.length} 个节点  ',
                style: const TextStyle(color: Color(0xFF7A8794))),
          ),
        ],
      ),
      body: Stack(
        children: [
          LayoutBuilder(
        builder: (context, constraints) {
          final docWidth = constraints.maxWidth * _ratio;
          return Row(
            children: [
              SizedBox(width: docWidth, child: _docPane()),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragUpdate: (d) => setState(() {
                  _ratio = (_ratio + d.delta.dx / constraints.maxWidth).clamp(0.25, 0.8);
                }),
                onDoubleTap: () => setState(() => _ratio = _ratio > 0.7 ? 0.55 : 0.8),
                child: Container(
                  width: 10,
                  color: const Color(0xFFE3EDF7),
                  child: Center(
                    child: Container(
                      width: 3,
                      height: 44,
                      decoration: BoxDecoration(
                        color: const Color(0xFFB9D2EE),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(child: _mindPane()),
            ],
          );
        },
          ),
          Positioned(
            right: 12,
            top: 0,
            bottom: 0,
            child: Center(child: _inkToolbar()),
          ),
        ],
      ),
    );
  }

  Widget _docPane() {
    return Stack(
      children: [
        PdfViewer.file(
          widget.book.path,
          controller: _pdf,
          initialPageNumber: widget.book.lastPage,
          params: PdfViewerParams(
            backgroundColor: const Color(0xFFF4F7FA),
            textSelectionParams: PdfTextSelectionParams(
              enabled: true,
              onTextSelectionChange: _onSelection,
            ),
            onPageChanged: (page) {
              if (page == null) return;
              _currentPage = page;
              widget.store.setLastPage(widget.book.id, page);
              if (mounted) setState(() {});
            },
          ),
        ),
        // Persistent excerpt highlights; tap one to select its node.
        Positioned.fill(
          child: ValueListenableBuilder<Matrix4>(
            valueListenable: _pdf,
            builder: (context, _, _) {
              final rects = _highlightRects();
              return GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTapUp: _excerptMode
                    ? null
                    : (d) {
                        for (final h in rects) {
                          if (h.rect.contains(d.localPosition)) {
                            setState(() => _selectedNoteId = h.noteId);
                            return;
                          }
                        }
                      },
                child: CustomPaint(
                  painter: _HighlightPainter(rects, _selectedNoteId),
                  size: Size.infinite,
                ),
              );
            },
          ),
        ),
        if (_inkActive) _inkOverlay('doc') else _inkDisplay('doc'),
        if (_excerptMode)
          Positioned.fill(
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: _penDown,
              onPointerMove: _penMove,
              onPointerUp: _penUp,
              onPointerCancel: _penUp,
              child: CustomPaint(
                painter: _PenPreviewPainter(_penPreviewRects()),
                size: Size.infinite,
              ),
            ),
          ),
        Positioned(
          left: 14,
          top: 14,
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.94),
              borderRadius: BorderRadius.circular(999),
              boxShadow: const [
                BoxShadow(color: Color(0x220B3A66), blurRadius: 16, offset: Offset(0, 5)),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _modeChip('阅读', !_excerptMode, () => setState(() => _excerptMode = false)),
                _modeChip('摘录笔', _excerptMode, () => setState(() => _excerptMode = true)),
                if (_excerptMode) ...[
                  const SizedBox(width: 4),
                  _toggleChip('自动成节点', _autoNode, (v) => setState(() => _autoNode = v)),
                  _toggleChip('扩到整句', _autoExtend, (v) => setState(() => _autoExtend = v)),
                ],
              ],
            ),
          ),
        ),
        if (_pendingText != null && !_autoNode)
          Positioned(
            left: 0,
            right: 0,
            bottom: 22,
            child: Center(
              child: Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(999),
                  boxShadow: const [
                    BoxShadow(color: Color(0x220B3A66), blurRadius: 18, offset: Offset(0, 6)),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FilledButton.icon(
                      onPressed: _excerpt,
                      icon: const Icon(Icons.account_tree_outlined, size: 18),
                      label: const Text('摘录到脑图'),
                    ),
                    const SizedBox(width: 4),
                    TextButton(
                      onPressed: () => setState(() => _pendingText = null),
                      child: const Text('取消'),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _modeChip(String label, bool selected, VoidCallback onTap) {
    return Material(
      color: selected ? const Color(0xFF0B6FE0) : Colors.transparent,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Text(label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: selected ? Colors.white : const Color(0xFF5A6B7A),
              )),
        ),
      ),
    );
  }

  Widget _toggleChip(String label, bool value, ValueChanged<bool> onChanged) {
    return Padding(
      padding: const EdgeInsets.only(left: 2),
      child: FilterChip(
        label: Text(label, style: const TextStyle(fontSize: 12)),
        selected: value,
        onSelected: onChanged,
        visualDensity: VisualDensity.compact,
      ),
    );
  }

  // ---------- ink layer ----------
  bool get _inkActive => _inkTool != InkTool.select && !_excerptMode;

  PdfDocument? _meta;

  Future<PdfDocument?> _metaDoc() async {
    _meta ??= await PdfDocument.openFile(widget.book.path);
    return _meta;
  }

  List<({InkStroke stroke, List<Offset> pts})> _docStrokesMapped() {
    if (!_pdf.isReady || _meta == null) return const [];
    final out = <({InkStroke stroke, List<Offset> pts})>[];
    for (final st in _strokes.where((s) => s.surface == 'doc')) {
      if (st.page == null || st.page! < 1 || st.page! > _meta!.pages.length) continue;
      final page = _meta!.pages[st.page! - 1];
      final pts = <Offset>[];
      for (final p in st.points) {
        final rect = _pdf.calcRectForRectInsidePage(
          pageNumber: st.page!,
          rect: PdfRect(p[0] * page.width, p[1] * page.height, p[0] * page.width, p[1] * page.height),
        );
        pts.add(MatrixUtils.transformRect(_pdf.value, rect).center);
      }
      out.add((stroke: st, pts: pts));
    }
    return out;
  }

  List<({InkStroke stroke, List<Offset> pts})> _mindStrokesMapped() {
    return [
      for (final st in _strokes.where((s) => s.surface == 'mind'))
        (
          stroke: st,
          pts: [for (final p in st.points) Offset(p[0], p[1]) * _scale + _offset],
        ),
    ];
  }

  bool _inkPointerOk(PointerEvent e) {
    if (e.kind == ui.PointerDeviceKind.stylus ||
        e.kind == ui.PointerDeviceKind.invertedStylus) {
      _stylusSeen = true;
      return true;
    }
    // Palm rejection: once a stylus is in use, touch does not draw.
    if (_stylusSeen && e.kind == ui.PointerDeviceKind.touch) return false;
    return true;
  }

  void _inkDown(PointerDownEvent e, String surface) {
    if (!_inkPointerOk(e)) return;
    if (_inkTool == InkTool.eraser) {
      _eraseAt(e.localPosition, surface);
      return;
    }
    if (_inkTool == InkTool.lasso) {
      // Dragging inside an existing selection moves it.
      if (_lassoSelected.isNotEmpty && _lassoSurface == surface) {
        _lassoDragLast = e.localPosition;
        return;
      }
      setState(() {
        _lasso = [e.localPosition];
        _lassoSurface = surface;
        _lassoSelected = {};
      });
      return;
    }
    _curSurface = surface;
    _curPoints = [];
    _curScreen = [e.localPosition];
    _curPage = null;
    _inkAddPoint(e, surface);
  }

  void _inkAddPoint(PointerEvent e, String surface) {
    if (surface == 'doc') {
      final hit = _pdf.getPdfPageHitTestResult(e.localPosition,
          useDocumentLayoutCoordinates: false);
      if (hit == null) return;
      _curPage ??= hit.page.pageNumber;
      if (hit.page.pageNumber != _curPage) return;
      _curPoints.add([
        hit.offset.x / hit.page.width,
        hit.offset.y / hit.page.height,
        e.pressure,
      ]);
    } else {
      final c = _toCanvas(e.localPosition);
      _curPoints.add([c.dx, c.dy, e.pressure]);
    }
    _curScreen.add(e.localPosition);
    setState(() {});
  }

  void _inkMove(PointerMoveEvent e, String surface) {
    if (!_inkPointerOk(e)) return;
    if (_inkTool == InkTool.eraser) {
      _eraseAt(e.localPosition, surface);
      return;
    }
    if (_inkTool == InkTool.lasso) {
      if (_lassoDragLast != null && _lassoSelected.isNotEmpty) {
        final delta = e.localPosition - _lassoDragLast!;
        _lassoDragLast = e.localPosition;
        setState(() {
          _strokes = [
            for (final st in _strokes)
              if (_lassoSelected.contains(st.id))
                InkStroke(
                  id: st.id,
                  bookId: st.bookId,
                  surface: st.surface,
                  page: st.page,
                  tool: st.tool,
                  color: st.color,
                  width: st.width,
                  points: [
                    for (final p in st.points)
                      surface == 'mind'
                          ? [p[0] + delta.dx / _scale, p[1] + delta.dy / _scale, p[2]]
                          : [p[0] + delta.dx / 800, p[1] - delta.dy / 1100, p[2]],
                  ],
                  createdAt: st.createdAt,
                )
              else
                st,
          ];
        });
        return;
      }
      setState(() => _lasso = [..._lasso, e.localPosition]);
      return;
    }
    if (_curSurface == surface) _inkAddPoint(e, surface);
  }

  void _inkUp(PointerEvent e, String surface) {
    if (_inkTool == InkTool.lasso) {
      if (_lassoDragLast != null) {
        _lassoDragLast = null;
        for (final st in _strokes.where((s) => _lassoSelected.contains(s.id))) {
          widget.store.updateStrokePoints(st.id, st.points);
        }
        return;
      }
      if (_lasso.length > 2) {
        final mapped = surface == 'doc' ? _docStrokesMapped() : _mindStrokesMapped();
        final selected = <int>{};
        for (final m in mapped) {
          final inside =
              m.pts.where((p) => pointInPolygon(p, _lasso)).length;
          if (m.pts.isNotEmpty && inside / m.pts.length > 0.5) {
            selected.add(m.stroke.id);
          }
        }
        setState(() {
          _lassoSelected = selected;
          _lasso = [];
        });
        if (selected.isNotEmpty) _snack('已套索选中 ${selected.length} 笔，拖动移动，长按工具栏橡皮删除');
      } else {
        setState(() => _lasso = []);
      }
      return;
    }
    if (_curSurface != surface || _curPoints.length < 2) {
      setState(() {
        _curPoints = [];
        _curScreen = [];
        _curSurface = null;
      });
      return;
    }
    final stroke = widget.store.addStroke(
      bookId: widget.book.id,
      surface: surface,
      page: surface == 'doc' ? _curPage : null,
      tool: _inkTool == InkTool.marker ? 'marker' : 'pen',
      color: _inkColor,
      width: _inkWidth,
      points: _curPoints,
    );
    _inkUndo.add(() {
      widget.store.deleteStroke(stroke.id);
      _strokes = widget.store.strokesForBook(widget.book.id);
    _metaDoc().then((_) { if (mounted) setState(() {}); });
    });
    SpikeLog.log('ink-layer',
        'stroke surface=$surface page=$_curPage points=${_curPoints.length} tool=${stroke.tool}');
    setState(() {
      _strokes = widget.store.strokesForBook(widget.book.id);
    _metaDoc().then((_) { if (mounted) setState(() {}); });
      _curPoints = [];
      _curScreen = [];
      _curSurface = null;
    });
  }

  void _eraseAt(Offset local, String surface) {
    final mapped = surface == 'doc' ? _docStrokesMapped() : _mindStrokesMapped();
    // Lasso selection + eraser tap deletes the selection.
    if (_lassoSelected.isNotEmpty && _lassoSurface == surface) {
      final removed = _strokes.where((s) => _lassoSelected.contains(s.id)).toList();
      for (final st in removed) {
        widget.store.deleteStroke(st.id);
      }
      _inkUndo.add(() {
        for (final st in removed) {
          widget.store.addStroke(
            bookId: st.bookId,
            surface: st.surface,
            page: st.page,
            tool: st.tool,
            color: st.color,
            width: st.width,
            points: st.points,
          );
        }
        _strokes = widget.store.strokesForBook(widget.book.id);
    _metaDoc().then((_) { if (mounted) setState(() {}); });
      });
      setState(() {
        _lassoSelected = {};
        _strokes = widget.store.strokesForBook(widget.book.id);
    _metaDoc().then((_) { if (mounted) setState(() {}); });
      });
      return;
    }
    for (final m in mapped) {
      if (strokeNearPoint(m.pts, local, 18)) {
        final st = m.stroke;
        widget.store.deleteStroke(st.id);
        _inkUndo.add(() {
          widget.store.addStroke(
            bookId: st.bookId,
            surface: st.surface,
            page: st.page,
            tool: st.tool,
            color: st.color,
            width: st.width,
            points: st.points,
          );
          _strokes = widget.store.strokesForBook(widget.book.id);
    _metaDoc().then((_) { if (mounted) setState(() {}); });
        });
        setState(() => _strokes = widget.store.strokesForBook(widget.book.id));
        return;
      }
    }
  }

  Widget _inkOverlay(String surface) {
    return Positioned.fill(
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => _inkDown(e, surface),
        onPointerMove: (e) => _inkMove(e, surface),
        onPointerUp: (e) => _inkUp(e, surface),
        onPointerCancel: (e) => _inkUp(e, surface),
        child: ValueListenableBuilder<Matrix4>(
          valueListenable: _pdf,
          builder: (context, _, _) => CustomPaint(
            painter: InkPainter(
              mapped: surface == 'doc' ? _docStrokesMapped() : _mindStrokesMapped(),
              currentPoints: _curSurface == surface ? _curScreen : const [],
              currentColor: _inkColor,
              currentWidth: _inkWidth,
              currentTool: _inkTool == InkTool.marker ? 'marker' : 'pen',
              lassoPolygon: _lassoSurface == surface ? _lasso : const [],
              selectedIds: _lassoSurface == surface ? _lassoSelected : const {},
            ),
            size: Size.infinite,
          ),
        ),
      ),
    );
  }

  /// Read-only ink rendering when ink tools are off (strokes stay visible).
  Widget _inkDisplay(String surface) {
    return Positioned.fill(
      child: IgnorePointer(
        child: ValueListenableBuilder<Matrix4>(
          valueListenable: _pdf,
          builder: (context, _, _) => CustomPaint(
            painter: InkPainter(
              mapped: surface == 'doc' ? _docStrokesMapped() : _mindStrokesMapped(),
            ),
            size: Size.infinite,
          ),
        ),
      ),
    );
  }

  Widget _inkToolbar() {
    Widget toolBtn(InkTool tool, IconData icon, String tip) {
      final selected = _inkTool == tool;
      return IconButton(
        tooltip: tip,
        onPressed: () => setState(() {
          _inkTool = tool;
          if (tool != InkTool.select) _excerptMode = false;
        }),
        icon: Icon(icon, color: selected ? Colors.white : const Color(0xFF5A6B7A)),
        style: IconButton.styleFrom(
          backgroundColor: selected ? const Color(0xFF0B6FE0) : Colors.transparent,
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(999),
        boxShadow: const [
          BoxShadow(color: Color(0x220B3A66), blurRadius: 18, offset: Offset(0, 6)),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          toolBtn(InkTool.select, Icons.pan_tool_alt_outlined, '选择/平移'),
          toolBtn(InkTool.pen, Icons.edit_outlined, '钢笔'),
          toolBtn(InkTool.marker, Icons.border_color_outlined, '荧光笔'),
          toolBtn(InkTool.eraser, Icons.cleaning_services_outlined, '橡皮（整笔）'),
          toolBtn(InkTool.lasso, Icons.gesture_outlined, '套索'),
          const Divider(height: 14),
          for (final c in kInkColors)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: InkWell(
                onTap: () => setState(() => _inkColor = c),
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: Color(c),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: _inkColor == c ? Colors.black54 : Colors.transparent,
                      width: 2,
                    ),
                  ),
                ),
              ),
            ),
          const Divider(height: 14),
          IconButton(
            tooltip: '线宽 ${_inkWidth.toStringAsFixed(0)}',
            onPressed: () => setState(() {
              _inkWidth = _inkWidth >= 6 ? 1.5 : _inkWidth + 1.5;
            }),
            icon: Icon(Icons.line_weight, size: 12 + _inkWidth * 2),
          ),
          IconButton(
            tooltip: '撤销笔画',
            onPressed: _inkUndo.isEmpty
                ? null
                : () => setState(() => _inkUndo.removeLast()()),
            icon: const Icon(Icons.undo),
          ),
        ],
      ),
    );
  }

  // ---------- reading: outline / search / page jump ----------
  Future<void> _showOutline() async {
    final doc = await _metaDoc();
    if (doc == null || !mounted) return;
    final outline = await doc.loadOutline();
    if (!mounted) return;
    final flat = <({String title, int depth, PdfDest? dest})>[];
    void walk(List<PdfOutlineNode> nodes, int depth) {
      for (final n in nodes) {
        flat.add((title: n.title, depth: depth, dest: n.dest));
        walk(n.children, depth + 1);
      }
    }

    walk(outline, 0);
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: flat.isEmpty
            ? const Padding(
                padding: EdgeInsets.all(28),
                child: Text('这本书没有内置大纲'),
              )
            : ListView.builder(
                shrinkWrap: true,
                itemCount: flat.length,
                itemBuilder: (context, i) {
                  final item = flat[i];
                  return ListTile(
                    contentPadding: EdgeInsets.only(left: 20.0 + item.depth * 22, right: 20),
                    title: Text(item.title),
                    trailing: item.dest == null
                        ? null
                        : Text('${item.dest!.pageNumber}',
                            style: const TextStyle(color: Color(0xFF7A8794))),
                    onTap: () {
                      Navigator.pop(context);
                      if (item.dest != null) {
                        _pdf.goToDest(item.dest);
                      }
                    },
                  );
                },
              ),
      ),
    );
  }

  Future<void> _showPageJump() async {
    final controller = TextEditingController(text: '$_currentPage');
    final total = _pdf.isReady ? _pdf.pageCount : 0;
    final result = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('跳到页（共 $total 页）'),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(hintText: '页码'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
            onPressed: () =>
                Navigator.pop(context, int.tryParse(controller.text.trim())),
            child: const Text('跳转'),
          ),
        ],
      ),
    );
    if (result != null && total > 0) {
      _pdf.goToPage(pageNumber: result.clamp(1, total));
    }
  }

  Future<void> _showSearch() async {
    final controller = TextEditingController();
    final results = <({int page, String snippet})>[];
    var searching = false;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: controller,
                        autofocus: true,
                        decoration: const InputDecoration(
                          hintText: '全文搜索',
                          prefixIcon: Icon(Icons.search),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.all(Radius.circular(999)),
                          ),
                        ),
                        onSubmitted: (_) async {
                          final q = controller.text.trim();
                          if (q.isEmpty) return;
                          setSheet(() {
                            searching = true;
                            results.clear();
                          });
                          final doc = await _metaDoc();
                          if (doc != null) {
                            for (var i = 0; i < doc.pages.length && results.length < 100; i++) {
                              final t = await doc.pages[i].loadText();
                              if (t == null) continue;
                              var from = 0;
                              while (results.length < 100) {
                                final idx = t.fullText.indexOf(q, from);
                                if (idx < 0) break;
                                final s = math.max(0, idx - 18);
                                final e = math.min(t.fullText.length, idx + q.length + 18);
                                results.add((
                                  page: i + 1,
                                  snippet: t.fullText
                                      .substring(s, e)
                                      .replaceAll('\n', ' '),
                                ));
                                from = idx + q.length;
                              }
                            }
                          }
                          SpikeLog.log('search', 'q=$q hits=${results.length}');
                          setSheet(() => searching = false);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (searching) const LinearProgressIndicator(),
                if (!searching && results.isNotEmpty)
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: results.length,
                      itemBuilder: (context, i) {
                        final r = results[i];
                        return ListTile(
                          leading: Chip(label: Text('${r.page}')),
                          title: Text(r.snippet, maxLines: 2, overflow: TextOverflow.ellipsis),
                          onTap: () {
                            Navigator.pop(context);
                            _pdf.goToPage(pageNumber: r.page);
                          },
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ---------- mind pane ----------
  Widget _mindPane() {
    final layout = _layout();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
          child: Row(
            children: [
              SegmentedButton<MindLayout>(
                segments: const [
                  ButtonSegment(value: MindLayout.right, label: Text('右向')),
                  ButtonSegment(value: MindLayout.both, label: Text('双向')),
                  ButtonSegment(value: MindLayout.left, label: Text('左向')),
                ],
                selected: {_layoutMode},
                onSelectionChanged: (s) => setState(() => _layoutMode = s.first),
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
              ),
              const Spacer(),
              IconButton(
                tooltip: '新建根节点',
                onPressed: () => _editNode(null, createParentId: null, create: true),
                icon: const Icon(Icons.add_circle_outline),
              ),
              PopupMenuButton<String>(
                tooltip: '导出脑图',
                enabled: _notes.isNotEmpty,
                icon: const Icon(Icons.ios_share),
                onSelected: (v) {
                  if (v == 'png') _exportPng();
                  if (v == 'md') _exportText(markdown: true);
                  if (v == 'opml') _exportText(markdown: false);
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'png', child: Text('导出 PNG 图片')),
                  PopupMenuItem(value: 'md', child: Text('导出 Markdown')),
                  PopupMenuItem(value: 'opml', child: Text('导出 OPML')),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: Stack(
            children: [
              Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (e) => _mindDown(e, layout),
            onPointerMove: (e) => _mindMove(e, layout),
            onPointerUp: (e) => _mindUp(e, layout),
            onPointerCancel: (e) => _mindUp(e, layout),
            child: Container(
              color: const Color(0xFFFBFCFE),
              child: _notes.isEmpty
                  ? const Center(
                      child: Text('用摘录笔涂抹左侧文字\n节点会出现在这里',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Color(0xFF7A8794), height: 1.8)),
                    )
                  : CustomPaint(
                      painter: _MindCanvasPainter(
                        notes: _notes,
                        pos: layout.pos,
                        side: layout.side,
                        visible: layout.visible,
                        scale: _scale,
                        offset: _offset,
                        selectedId: _selectedNoteId,
                        dragNoteId: _dragNoteId,
                        dragPos: _dragPos,
                        dropTargetId: _dropTargetId,
                        childCounts: {
                          for (final n in _notes)
                            if (_hasChildren(n.id)) n.id: _descendantCount(n.id),
                        },
                        textCache: _textCache,
                      ),
                      size: Size.infinite,
                    ),
            ),
              ),
              if (_inkActive) _inkOverlay('mind') else _inkDisplay('mind'),
            ],
          ),
        ),
      ],
    );
  }

  Offset _toCanvas(Offset local) => (local - _offset) / _scale;

  NoteNode? _nodeAt(Offset canvas, ({Map<int, Offset> pos, Map<int, int> side, Set<int> visible}) layout) {
    for (final n in _notes.reversed) {
      if (!layout.visible.contains(n.id)) continue;
      final p = layout.pos[n.id]!;
      if (Rect.fromLTWH(p.dx, p.dy, _nodeW, _nodeH).contains(canvas)) return n;
    }
    return null;
  }

  bool _onFoldBadge(NoteNode n, Offset canvas, Map<int, Offset> pos, Map<int, int> side) {
    if (!_hasChildren(n.id)) return false;
    final p = pos[n.id]!;
    final cx = side[n.id]! > 0 ? p.dx + _nodeW + 2 : p.dx - 2;
    final center = Offset(cx, p.dy + _nodeH / 2);
    return (canvas - center).distance < 16;
  }

  void _mindDown(PointerDownEvent e, ({Map<int, Offset> pos, Map<int, int> side, Set<int> visible}) layout) {
    _pointers[e.pointer] = e.localPosition;
    _downTime = DateTime.now();
    _downPos = e.localPosition;
    _dragMoved = false;
    if (_pointers.length == 1) {
      final canvas = _toCanvas(e.localPosition);
      final node = _nodeAt(canvas, layout);
      _downNoteId = node?.id;
      if (node != null && _onFoldBadge(node, canvas, layout.pos, layout.side)) {
        widget.store.setNoteFolded(node.id, !node.folded);
        setState(_reload);
        _downNoteId = null;
        return;
      }
      if (node != null) {
        _dragNoteId = node.id;
        _dragPos = layout.pos[node.id];
        _dragGrab = canvas - layout.pos[node.id]!;
      }
    } else {
      // Second finger: cancel node drag, start pinch.
      _dragNoteId = null;
      _dragPos = null;
      _dropTargetId = null;
    }
    _lastFocal = _focal();
    _lastPinchDist = _pinchDist();
  }

  Offset _focal() {
    final pts = _pointers.values.toList();
    return pts.reduce((a, b) => a + b) / pts.length.toDouble();
  }

  double? _pinchDist() {
    if (_pointers.length < 2) return null;
    final pts = _pointers.values.toList();
    return (pts[0] - pts[1]).distance;
  }

  void _mindMove(PointerMoveEvent e, ({Map<int, Offset> pos, Map<int, int> side, Set<int> visible}) layout) {
    if (!_pointers.containsKey(e.pointer)) return;
    _pointers[e.pointer] = e.localPosition;
    final focal = _focal();
    if (_pointers.length >= 2) {
      final dist = _pinchDist();
      setState(() {
        if (_lastFocal != null) _offset += focal - _lastFocal!;
        if (dist != null && _lastPinchDist != null && _lastPinchDist! > 0) {
          _scale = (_scale * dist / _lastPinchDist!).clamp(0.15, 2.5);
        }
      });
      _lastFocal = focal;
      _lastPinchDist = dist;
      return;
    }
    if (_downPos != null && (e.localPosition - _downPos!).distance > 8) {
      _dragMoved = true;
    }
    if (_dragNoteId != null && _dragMoved) {
      final canvas = _toCanvas(e.localPosition);
      setState(() {
        _dragPos = canvas - _dragGrab;
        final target = _nodeAt(canvas, layout);
        _dropTargetId =
            (target == null || target.id == _dragNoteId) ? null : target.id;
      });
    } else if (_dragNoteId == null && _lastFocal != null) {
      setState(() => _offset += focal - _lastFocal!);
    }
    _lastFocal = focal;
  }

  void _mindUp(PointerEvent e, ({Map<int, Offset> pos, Map<int, int> side, Set<int> visible}) layout) {
    final wasSingle = _pointers.length == 1;
    _pointers.remove(e.pointer);
    if (!wasSingle) {
      _lastFocal = _pointers.isEmpty ? null : _focal();
      _lastPinchDist = _pinchDist();
      return;
    }
    final heldMs = _downTime == null
        ? 0
        : DateTime.now().difference(_downTime!).inMilliseconds;
    if (_dragNoteId != null && _dragMoved) {
      // Drop: reparent to target, or to root when dropped on empty canvas.
      final id = _dragNoteId!;
      final target = _dropTargetId;
      final node = _notes.where((n) => n.id == id).firstOrNull;
      if (node != null && node.parentId != target) {
        _pushUndo();
        if (!widget.store.reparentNote(id, target)) {
          _undoStack.removeLast();
          _snack('不能拖到自己的子节点下');
        } else {
          SpikeLog.log('mind', 'reparent note=$id parent=$target');
        }
      }
      setState(() {
        _dragNoteId = null;
        _dragPos = null;
        _dropTargetId = null;
        _reload();
      });
    } else if (!_dragMoved) {
      final node = _notes.where((n) => n.id == _downNoteId).firstOrNull;
      if (node != null && heldMs > 450) {
        _nodeMenu(node);
      } else if (node != null) {
        setState(() => _selectedNoteId = node.id);
        if (node.page != null) _pdf.goToPage(pageNumber: node.page!);
      } else {
        setState(() => _selectedNoteId = null);
      }
      setState(() {
        _dragNoteId = null;
        _dragPos = null;
        _dropTargetId = null;
      });
    }
    _downNoteId = null;
    _lastFocal = null;
    _lastPinchDist = null;
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  void _nodeMenu(NoteNode node) {
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('编辑标题'),
              onTap: () {
                Navigator.pop(context);
                _editNode(node);
              },
            ),
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('添加子节点'),
              onTap: () {
                Navigator.pop(context);
                _editNode(null, createParentId: node.id, create: true);
              },
            ),
            if (_hasChildren(node.id))
              ListTile(
                leading: Icon(node.folded ? Icons.unfold_more : Icons.unfold_less),
                title: Text(node.folded ? '展开子节点' : '折叠子节点'),
                onTap: () {
                  Navigator.pop(context);
                  widget.store.setNoteFolded(node.id, !node.folded);
                  setState(_reload);
                },
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              child: Row(
                children: [
                  const Text('颜色'),
                  const SizedBox(width: 14),
                  for (final c in kNodeColors)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: InkWell(
                        onTap: () {
                          Navigator.pop(context);
                          _pushUndo();
                          widget.store.setNoteColor(node.id, c);
                          setState(_reload);
                        },
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: Color(c),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: node.color == c ? Colors.black54 : Colors.transparent,
                              width: 2,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: const Text('删除节点'),
              onTap: () {
                Navigator.pop(context);
                _pushUndo();
                widget.store.deleteNote(node.id);
                setState(() {
                  if (_selectedNoteId == node.id) _selectedNoteId = null;
                  _reload();
                });
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editNode(NoteNode? node, {int? createParentId, bool create = false}) async {
    final controller = TextEditingController(text: node?.title ?? '');
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(create ? '新建节点' : '编辑标题'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 3,
          decoration: const InputDecoration(hintText: '节点标题'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (result == null || result.isEmpty || !mounted) return;
    _pushUndo();
    if (create) {
      final parent = _notes.where((n) => n.id == createParentId).firstOrNull;
      widget.store.addNote(
        bookId: widget.book.id,
        parentId: createParentId,
        title: result,
        color: parent?.color ?? 0xFF0B6FE0,
      );
    } else if (node != null) {
      widget.store.updateNoteTitle(node.id, result);
    }
    setState(_reload);
  }

  Future<void> _exportText({required bool markdown}) async {
    final children = <int?, List<NoteNode>>{};
    for (final n in _notes) {
      children.putIfAbsent(n.parentId, () => []).add(n);
    }
    final buf = StringBuffer();
    if (markdown) {
      buf.writeln('# ${widget.book.title}');
      void walk(NoteNode n, int depth) {
        buf.writeln(
            '${'  ' * depth}- ${n.title}${n.page != null ? ' (p${n.page})' : ''}');
        for (final k in children[n.id] ?? const <NoteNode>[]) {
          walk(k, depth + 1);
        }
      }

      for (final r in children[null] ?? const <NoteNode>[]) {
        walk(r, 0);
      }
    } else {
      String esc(String t) => t
          .replaceAll('&', '&amp;')
          .replaceAll('<', '&lt;')
          .replaceAll('>', '&gt;')
          .replaceAll('"', '&quot;');
      buf.writeln('<?xml version="1.0" encoding="UTF-8"?>');
      buf.writeln('<opml version="2.0"><head><title>${esc(widget.book.title)}</title></head><body>');
      void walk(NoteNode n, int depth) {
        final kids = children[n.id] ?? const <NoteNode>[];
        final indent = '  ' * (depth + 1);
        if (kids.isEmpty) {
          buf.writeln('$indent<outline text="${esc(n.title)}"/>');
        } else {
          buf.writeln('$indent<outline text="${esc(n.title)}">');
          for (final k in kids) {
            walk(k, depth + 1);
          }
          buf.writeln('$indent</outline>');
        }
      }

      for (final r in children[null] ?? const <NoteNode>[]) {
        walk(r, 0);
      }
      buf.writeln('</body></opml>');
    }
    final dir = await getApplicationDocumentsDirectory();
    final ext = markdown ? 'md' : 'opml';
    final file = File(
        '${dir.path}/clipnote-mindmap-${DateTime.now().millisecondsSinceEpoch}.$ext');
    await file.writeAsString(buf.toString(), flush: true);
    SpikeLog.log('mind', 'export $ext -> ${file.path}');
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path)], title: 'ClipNote 脑图导出'),
    );
  }

  Future<void> _exportPng() async {
    final layout = _layout();
    if (layout.visible.isEmpty) return;
    var minX = double.infinity, minY = double.infinity;
    var maxX = -double.infinity, maxY = -double.infinity;
    for (final id in layout.visible) {
      final p = layout.pos[id]!;
      minX = math.min(minX, p.dx);
      minY = math.min(minY, p.dy);
      maxX = math.max(maxX, p.dx + _nodeW);
      maxY = math.max(maxY, p.dy + _nodeH);
    }
    const pad = 40.0;
    final w = (maxX - minX + pad * 2).ceil();
    final h = (maxY - minY + pad * 2).ceil();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      Paint()..color = const Color(0xFFFBFCFE),
    );
    _MindCanvasPainter(
      notes: _notes,
      pos: layout.pos,
      side: layout.side,
      visible: layout.visible,
      scale: 1,
      offset: Offset(pad - minX, pad - minY),
      selectedId: null,
      dragNoteId: null,
      dragPos: null,
      dropTargetId: null,
      childCounts: {
        for (final n in _notes)
          if (_hasChildren(n.id)) n.id: _descendantCount(n.id),
      },
      textCache: _textCache,
    ).paint(canvas, Size(w.toDouble(), h.toDouble()));
    final image = await recorder.endRecording().toImage(w, h);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) return;
    final dir = await getApplicationDocumentsDirectory();
    final file = File(
        '${dir.path}/clipnote-mindmap-${DateTime.now().millisecondsSinceEpoch}.png');
    await file.writeAsBytes(bytes.buffer.asUint8List(), flush: true);
    SpikeLog.log('mind', 'export png ${w}x$h -> ${file.path}');
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path)], title: 'ClipNote 脑图'),
    );
  }
}

class _HighlightPainter extends CustomPainter {
  _HighlightPainter(this.rects, this.selectedNoteId);
  final List<({Rect rect, int noteId, int color})> rects;
  final int? selectedNoteId;

  @override
  void paint(Canvas canvas, Size size) {
    for (final h in rects) {
      final selected = h.noteId == selectedNoteId;
      canvas.drawRRect(
        RRect.fromRectAndRadius(h.rect.inflate(1), const Radius.circular(3)),
        Paint()..color = Color(h.color).withValues(alpha: selected ? 0.42 : 0.24),
      );
      if (selected) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(h.rect.inflate(1), const Radius.circular(3)),
          Paint()
            ..color = Color(h.color)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_HighlightPainter old) =>
      old.rects.length != rects.length || old.selectedNoteId != selectedNoteId;
}

class _PenPreviewPainter extends CustomPainter {
  _PenPreviewPainter(this.rects);
  final List<Rect> rects;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0xFF0B6FE0).withValues(alpha: 0.28);
    for (final r in rects) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(r.inflate(1), const Radius.circular(3)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_PenPreviewPainter old) => old.rects.length != rects.length;
}

class _MindCanvasPainter extends CustomPainter {
  _MindCanvasPainter({
    required this.notes,
    required this.pos,
    required this.side,
    required this.visible,
    required this.scale,
    required this.offset,
    required this.selectedId,
    required this.dragNoteId,
    required this.dragPos,
    required this.dropTargetId,
    required this.childCounts,
    required this.textCache,
  });
  final List<NoteNode> notes;
  final Map<int, Offset> pos;
  final Map<int, int> side;
  final Set<int> visible;
  final double scale;
  final Offset offset;
  final int? selectedId;
  final int? dragNoteId;
  final Offset? dragPos;
  final int? dropTargetId;
  final Map<int, int> childCounts;
  final Map<String, TextPainter> textCache;

  static const _w = 228.0;
  static const _h = 46.0;

  Offset _posOf(NoteNode n) =>
      (n.id == dragNoteId && dragPos != null) ? dragPos! : pos[n.id]!;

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
    final byId = {for (final n in notes) n.id: n};

    for (final n in notes) {
      if (!visible.contains(n.id)) continue;
      final p = _posOf(n);
      final rect = Rect.fromLTWH(p.dx, p.dy, _w, _h);
      if (!rect.overlaps(view) && n.id != dragNoteId) continue;
      final parent = n.parentId == null ? null : byId[n.parentId];
      if (parent != null && visible.contains(parent.id)) {
        final pp = _posOf(parent);
        final s = side[n.id] ?? 1;
        final from = Offset(s > 0 ? pp.dx + _w : pp.dx, pp.dy + _h / 2);
        final to = Offset(s > 0 ? rect.left : rect.right, rect.center.dy);
        final midX = (from.dx + to.dx) / 2;
        canvas.drawPath(
          Path()
            ..moveTo(from.dx, from.dy)
            ..cubicTo(midX, from.dy, midX, to.dy, to.dx, to.dy),
          Paint()
            ..color = Color(n.color).withValues(alpha: 0.55)
            ..strokeWidth = 1.6 / scale
            ..style = PaintingStyle.stroke,
        );
      }
      final selected = n.id == selectedId;
      final isDrop = n.id == dropTargetId;
      final rr = RRect.fromRectAndRadius(rect, const Radius.circular(12));
      canvas.drawRRect(
        rr,
        Paint()..color = Color(n.color).withValues(alpha: isDrop ? 0.22 : 0.08),
      );
      canvas.drawRRect(rr, Paint()..color = Colors.white.withValues(alpha: 0.72));
      canvas.drawRRect(
        rr,
        Paint()
          ..color = isDrop
              ? const Color(0xFF30A46C)
              : selected
                  ? const Color(0xFF0B6FE0)
                  : Color(n.color).withValues(alpha: 0.45)
          ..strokeWidth = (selected || isDrop ? 2.2 : 1.1) / scale
          ..style = PaintingStyle.stroke,
      );
      // Color accent bar on the side facing the parent.
      final s = side[n.id] ?? 1;
      final barRect = s > 0
          ? Rect.fromLTWH(rect.left, rect.top + 8, 4, _h - 16)
          : Rect.fromLTWH(rect.right - 4, rect.top + 8, 4, _h - 16);
      canvas.drawRRect(
        RRect.fromRectAndRadius(barRect, const Radius.circular(2)),
        Paint()..color = Color(n.color),
      );
      if (scale > 0.3) {
        final tp = textCache.putIfAbsent('${n.id}:${n.title}', () {
          return TextPainter(
            text: TextSpan(
              text: n.title,
              style: const TextStyle(fontSize: 13, color: Color(0xFF1C2733), height: 1.25),
            ),
            textDirection: TextDirection.ltr,
            maxLines: 2,
            ellipsis: '…',
          )..layout(maxWidth: _w - 24);
        });
        tp.paint(canvas, rect.topLeft + const Offset(12, 7));
      }
      // Fold badge
      final count = childCounts[n.id];
      if (count != null) {
        final cx = s > 0 ? rect.right + 2 : rect.left - 2;
        final center = Offset(cx, rect.center.dy);
        canvas.drawCircle(center, 10, Paint()..color = Colors.white);
        canvas.drawCircle(
          center,
          10,
          Paint()
            ..color = Color(n.color)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2 / scale,
        );
        final label = n.folded ? '$count' : '−';
        final tp = TextPainter(
          text: TextSpan(
            text: label,
            style: TextStyle(fontSize: 10, color: Color(n.color), fontWeight: FontWeight.w700),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _MindCanvasPainter old) => true;
}
