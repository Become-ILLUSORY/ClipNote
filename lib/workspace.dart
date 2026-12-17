import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import 'data.dart';
import 'spike_log.dart';

/// Split workspace: document left, mind map right, draggable divider.
/// Excerpt flow: select text in the document -> floating bar -> node appears
/// in the mind map and persists. Tap a node to jump back to its page.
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

  // Mind canvas transform + text cache (cache lives in State, not painter).
  double _scale = 0.85;
  Offset _offset = const Offset(24, 24);
  double _gScale = 1;
  Offset _gFocal = Offset.zero;
  Offset _gOffset = Offset.zero;
  final _textCache = <String, TextPainter>{};

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    _notes = widget.store.notesForBook(widget.book.id);
    _textCache.clear();
  }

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

  void _excerpt() {
    final text = _pendingText;
    if (text == null) return;
    final title = text.length > 80 ? '${text.substring(0, 80)}…' : text;
    final note = widget.store.addNote(
      bookId: widget.book.id,
      parentId: _selectedNoteId,
      title: title,
      page: _pendingPage,
      bounds: _pendingBounds,
    );
    SpikeLog.log('excerpt', 'note=${note.id} page=$_pendingPage chars=${text.length}');
    setState(() {
      _pendingText = null;
      _reload();
    });
  }

  Map<int, Offset> _layout() {
    final children = <int?, List<NoteNode>>{};
    for (final n in _notes) {
      children.putIfAbsent(n.parentId, () => []).add(n);
    }
    final pos = <int, Offset>{};
    var row = 0;
    double place(NoteNode n, int depth) {
      final kids = children[n.id] ?? const <NoteNode>[];
      final double y;
      if (kids.isEmpty) {
        y = row++ * 58.0;
      } else {
        final ys = kids.map((k) => place(k, depth + 1)).toList();
        y = (ys.first + ys.last) / 2;
      }
      pos[n.id] = Offset(depth * 264.0, y);
      return y;
    }

    for (final root in children[null] ?? const <NoteNode>[]) {
      place(root, 0);
    }
    return pos;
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
          Center(child: Text('${_notes.length} 个节点  ',
              style: const TextStyle(color: Color(0xFF7A8794)))),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final docWidth = constraints.maxWidth * _ratio;
          return Row(
            children: [
              SizedBox(
                width: docWidth,
                child: Stack(
                  children: [
                    PdfViewer.file(
                      widget.book.path,
                      controller: _pdf,
                      params: PdfViewerParams(
                        backgroundColor: const Color(0xFFF4F7FA),
                        textSelectionParams: PdfTextSelectionParams(
                          enabled: true,
                          onTextSelectionChange: _onSelection,
                        ),
                      ),
                    ),
                    if (_pendingText != null)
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
                ),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragUpdate: (d) => setState(() {
                  _ratio = (_ratio + d.delta.dx / constraints.maxWidth)
                      .clamp(0.25, 0.8);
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
              Expanded(child: _mindCanvas()),
            ],
          );
        },
      ),
    );
  }

  Widget _mindCanvas() {
    final pos = _layout();
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onScaleStart: (d) {
        _gScale = _scale;
        _gFocal = d.focalPoint;
        _gOffset = _offset;
      },
      onScaleUpdate: (d) => setState(() {
        _scale = (_gScale * d.scale).clamp(0.15, 2.5);
        _offset = _gOffset + (d.focalPoint - _gFocal);
      }),
      onTapUp: (d) {
        final p = (d.localPosition - _offset) / _scale;
        for (final n in _notes) {
          final rect = Rect.fromLTWH(pos[n.id]!.dx, pos[n.id]!.dy, 228, 46);
          if (rect.contains(p)) {
            setState(() => _selectedNoteId = n.id);
            if (n.page != null) {
              _pdf.goToPage(pageNumber: n.page!);
            }
            return;
          }
        }
        setState(() => _selectedNoteId = null);
      },
      onLongPressStart: (d) {
        final p = (d.localPosition - _offset) / _scale;
        for (final n in _notes) {
          final rect = Rect.fromLTWH(pos[n.id]!.dx, pos[n.id]!.dy, 228, 46);
          if (rect.contains(p)) {
            showModalBottomSheet<void>(
              context: context,
              builder: (context) => SafeArea(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListTile(
                      leading: const Icon(Icons.delete_outline, color: Colors.red),
                      title: const Text('删除节点'),
                      onTap: () {
                        widget.store.deleteNote(n.id);
                        Navigator.pop(context);
                        setState(_reload);
                      },
                    ),
                  ],
                ),
              ),
            );
            return;
          }
        }
      },
      child: Container(
        color: const Color(0xFFFBFCFE),
        child: _notes.isEmpty
            ? const Center(
                child: Text('在左侧选中文字，点「摘录到脑图」\n节点会出现在这里',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Color(0xFF7A8794), height: 1.8)),
              )
            : CustomPaint(
                painter: _MindCanvasPainter(
                  notes: _notes,
                  pos: pos,
                  scale: _scale,
                  offset: _offset,
                  selectedId: _selectedNoteId,
                  textCache: _textCache,
                ),
                size: Size.infinite,
              ),
      ),
    );
  }
}

class _MindCanvasPainter extends CustomPainter {
  _MindCanvasPainter({
    required this.notes,
    required this.pos,
    required this.scale,
    required this.offset,
    required this.selectedId,
    required this.textCache,
  });
  final List<NoteNode> notes;
  final Map<int, Offset> pos;
  final double scale;
  final Offset offset;
  final int? selectedId;
  final Map<String, TextPainter> textCache;

  static const _w = 228.0;
  static const _h = 46.0;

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
    ).inflate(260);
    final byId = {for (final n in notes) n.id: n};
    final line = Paint()
      ..color = const Color(0xFFB9D2EE)
      ..strokeWidth = 1.6 / scale
      ..style = PaintingStyle.stroke;

    for (final n in notes) {
      final rect = Rect.fromLTWH(pos[n.id]!.dx, pos[n.id]!.dy, _w, _h);
      if (!rect.overlaps(view)) continue;
      final parent = n.parentId == null ? null : byId[n.parentId];
      if (parent != null) {
        final from = Offset(pos[parent.id]!.dx + _w, pos[parent.id]!.dy + _h / 2);
        final to = Offset(rect.left, rect.center.dy);
        final midX = (from.dx + to.dx) / 2;
        canvas.drawPath(
          Path()
            ..moveTo(from.dx, from.dy)
            ..cubicTo(midX, from.dy, midX, to.dy, to.dx, to.dy),
          line,
        );
      }
      final selected = n.id == selectedId;
      final rr = RRect.fromRectAndRadius(rect, const Radius.circular(12));
      canvas.drawRRect(rr, Paint()..color = Colors.white);
      canvas.drawRRect(
        rr,
        Paint()
          ..color = selected ? const Color(0xFF0B6FE0) : const Color(0xFFD9E4F0)
          ..strokeWidth = (selected ? 2.0 : 1.0) / scale
          ..style = PaintingStyle.stroke,
      );
      if (scale > 0.3) {
        final tp = textCache.putIfAbsent(n.title, () {
          return TextPainter(
            text: TextSpan(
              text: n.title,
              style: const TextStyle(fontSize: 13, color: Color(0xFF1C2733), height: 1.25),
            ),
            textDirection: TextDirection.ltr,
            maxLines: 2,
            ellipsis: '…',
          )..layout(maxWidth: _w - 20);
        });
        tp.paint(canvas, rect.topLeft + const Offset(10, 7));
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MindCanvasPainter old) =>
      old.notes != notes ||
      old.scale != scale ||
      old.offset != offset ||
      old.selectedId != selectedId ||
      old.pos.length != pos.length ||
      math.max(0, 1) == 2;
}
