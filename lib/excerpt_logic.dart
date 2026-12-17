import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:pdfrx/pdfrx.dart';

/// The five document tools. The pen executes the active tool; fingers
/// always pan/zoom regardless of tool (except in read mode, where both do).
enum ExcerptTool { read, text, rect, lasso }

bool isPenPointer(ui.PointerDeviceKind kind) =>
    kind == ui.PointerDeviceKind.stylus ||
    kind == ui.PointerDeviceKind.invertedStylus;

enum PointerRole { tool, pan, ignore }

/// Gesture arbitration shared by every document overlay:
/// pen -> active tool, finger -> pan, mouse -> tool in excerpt modes
/// (desktop has no pen), everything pans in read mode.
PointerRole arbitrate(ExcerptTool tool, ui.PointerDeviceKind kind) {
  if (tool == ExcerptTool.read) return PointerRole.pan;
  if (isPenPointer(kind)) return PointerRole.tool;
  if (kind == ui.PointerDeviceKind.mouse) return PointerRole.tool;
  if (kind == ui.PointerDeviceKind.touch) return PointerRole.pan;
  return PointerRole.ignore;
}

/// Extend [start, end) to sentence boundaries.
(int, int) extendToSentence(String text, int start, int end) {
  const stops = '。！？；.!?;\n';
  var s = start.clamp(0, text.length);
  var e = end.clamp(s, text.length);
  while (s > 0 && !stops.contains(text[s - 1])) {
    s--;
  }
  while (e < text.length && !stops.contains(text[e - 1])) {
    e++;
  }
  return (s, e);
}

/// Suppresses the same excerpt fired twice in quick succession
/// (pointer up + cancel, double trigger, repeated tap on same range).
class ExcerptDeduper {
  String? _key;
  DateTime? _at;

  bool accept(String key, {DateTime? now, Duration window = const Duration(seconds: 3)}) {
    final t = now ?? DateTime.now();
    final duplicate =
        key == _key && _at != null && t.difference(_at!) < window;
    _key = key;
    _at = t;
    return !duplicate;
  }
}

/// Indices of chars whose center lies inside [rect] (PDF coordinates,
/// top >= bottom), in reading order.
List<int> charsInRect(PdfPageRawText text, PdfRect rect) {
  final out = <int>[];
  for (var i = 0; i < text.charRects.length; i++) {
    final r = text.charRects[i];
    if (r.isEmpty) continue;
    final cx = (r.left + r.right) / 2;
    final cy = (r.top + r.bottom) / 2;
    if (cx >= rect.left && cx <= rect.right && cy <= rect.top && cy >= rect.bottom) {
      out.add(i);
    }
  }
  return out;
}

/// Indices of chars whose center lies inside [polygon] (PDF coordinates
/// as x/y offsets, y up).
List<int> charsInPolygon(PdfPageRawText text, List<ui.Offset> polygon) {
  if (polygon.length < 3) return const [];
  final out = <int>[];
  for (var i = 0; i < text.charRects.length; i++) {
    final r = text.charRects[i];
    if (r.isEmpty) continue;
    final c = ui.Offset((r.left + r.right) / 2, (r.top + r.bottom) / 2);
    if (pointInPolygon(c, polygon)) out.add(i);
  }
  return out;
}

bool pointInPolygon(ui.Offset p, List<ui.Offset> polygon) {
  var inside = false;
  for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
    final a = polygon[i];
    final b = polygon[j];
    if ((a.dy > p.dy) != (b.dy > p.dy) &&
        p.dx < (b.dx - a.dx) * (p.dy - a.dy) / (b.dy - a.dy) + a.dx) {
      inside = !inside;
    }
  }
  return inside;
}

/// Text for a set of char indices. When the indices cover most of their
/// span, take the raw substring (keeps spacing/punctuation); otherwise
/// join the picked chars, breaking lines where the source does.
String textForIndices(PdfPageRawText text, List<int> indices) {
  if (indices.isEmpty) return '';
  final sorted = [...indices]..sort();
  final span = sorted.last - sorted.first + 1;
  if (sorted.length / span > 0.7) {
    return text.fullText.substring(sorted.first, sorted.last + 1).trim();
  }
  final buf = StringBuffer();
  var prev = -2;
  for (final i in sorted) {
    if (prev >= 0 && i > prev + 1) buf.write(' ');
    buf.write(text.fullText[i]);
    prev = i;
  }
  return buf.toString().trim();
}

/// Union bounds of the given char indices, or null when none have geometry.
PdfRect? boundsForIndices(PdfPageRawText text, List<int> indices) {
  double? l, t, r, b;
  for (final i in indices) {
    if (i < 0 || i >= text.charRects.length) continue;
    final cr = text.charRects[i];
    if (cr.isEmpty) continue;
    l = l == null ? cr.left : math.min(l, cr.left);
    t = t == null ? cr.top : math.max(t, cr.top);
    r = r == null ? cr.right : math.max(r, cr.right);
    b = b == null ? cr.bottom : math.min(b, cr.bottom);
  }
  if (l == null) return null;
  return PdfRect(l, t!, r!, b!);
}

/// Nearest char index to a PDF point; vertical distance is weighted so
/// dragging stays on the current line.
int? nearestChar(PdfPageRawText text, PdfPoint point) {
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
