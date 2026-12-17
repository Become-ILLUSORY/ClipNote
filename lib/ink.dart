import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'data.dart';

enum InkTool { select, pen, marker, eraser, lasso }

const kInkColors = <int>[
  0xFF1C2733, 0xFF0B6FE0, 0xFFE5484D, 0xFF30A46C, 0xFFF5A524, 0xFF8E4EC6,
];

/// Paints strokes whose points are already mapped to screen offsets.
/// [mapped] pairs each stroke with its screen-space points.
class InkPainter extends CustomPainter {
  InkPainter({
    required this.mapped,
    this.currentPoints = const [],
    this.currentColor = 0xFF1C2733,
    this.currentWidth = 3,
    this.currentTool = 'pen',
    this.lassoPolygon = const [],
    this.selectedIds = const {},
  });

  final List<({InkStroke stroke, List<Offset> pts})> mapped;
  final List<Offset> currentPoints;
  final int currentColor;
  final double currentWidth;
  final String currentTool;
  final List<Offset> lassoPolygon;
  final Set<int> selectedIds;

  void _drawStroke(Canvas canvas, List<Offset> pts, List<List<double>> raw,
      int color, double width, String tool, bool selected) {
    if (pts.isEmpty) return;
    final isMarker = tool == 'marker';
    final paint = Paint()
      ..color = Color(color).withValues(alpha: isMarker ? 0.35 : 0.92)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    if (selected) {
      final halo = Paint()
        ..color = const Color(0xFF0B6FE0).withValues(alpha: 0.25)
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke
        ..strokeWidth = width * 3 + 6;
      final path = Path()..moveTo(pts.first.dx, pts.first.dy);
      for (final p in pts.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(path, halo);
    }
    if (pts.length == 1) {
      paint.strokeWidth = width;
      canvas.drawPoints(ui.PointMode.points, pts, paint);
      return;
    }
    for (var i = 1; i < pts.length; i++) {
      final pressure = i < raw.length && raw[i].length > 2 ? raw[i][2] : 0.5;
      paint.strokeWidth =
          isMarker ? width * 4 : width * (0.35 + pressure.clamp(0.0, 1.0));
      canvas.drawLine(pts[i - 1], pts[i], paint);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    for (final m in mapped) {
      _drawStroke(canvas, m.pts, m.stroke.points, m.stroke.color,
          m.stroke.width, m.stroke.tool, selectedIds.contains(m.stroke.id));
    }
    if (currentPoints.isNotEmpty) {
      _drawStroke(
        canvas,
        currentPoints,
        [for (final _ in currentPoints) [0, 0, 0.6]],
        currentColor,
        currentWidth,
        currentTool,
        false,
      );
    }
    if (lassoPolygon.length > 1) {
      final path = Path()..moveTo(lassoPolygon.first.dx, lassoPolygon.first.dy);
      for (final p in lassoPolygon.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      path.close();
      canvas.drawPath(
        path,
        Paint()
          ..color = const Color(0xFF0B6FE0).withValues(alpha: 0.10)
          ..style = PaintingStyle.fill,
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = const Color(0xFF0B6FE0)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
    }
  }

  @override
  bool shouldRepaint(covariant InkPainter old) => true;
}

bool pointInPolygon(Offset p, List<Offset> polygon) {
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

double distToSegment(Offset p, Offset a, Offset b) {
  final ab = b - a;
  final len2 = ab.dx * ab.dx + ab.dy * ab.dy;
  if (len2 == 0) return (p - a).distance;
  final t = (((p - a).dx * ab.dx + (p - a).dy * ab.dy) / len2).clamp(0.0, 1.0);
  return (p - (a + ab * t)).distance;
}

bool strokeNearPoint(List<Offset> pts, Offset p, double radius) {
  if (pts.isEmpty) return false;
  if (pts.length == 1) return (pts.first - p).distance <= radius;
  for (var i = 1; i < pts.length; i++) {
    if (distToSegment(p, pts[i - 1], pts[i]) <= radius) return true;
  }
  return math.min((pts.first - p).distance, (pts.last - p).distance) <= radius;
}
