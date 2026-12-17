import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import 'package:clipnote/excerpt_logic.dart';
import 'package:clipnote/excerpt_toolbar.dart';

/// Synthetic page: two lines of 10 chars, char i at x=i*10 (line 0, y 90..100)
/// and x=(i-10)*10 (line 1, y 70..80). PDF coords, y up.
PdfPageRawText fakePage() {
  const text = '0123456789ABCDEFGHIJ';
  final rects = <PdfRect>[
    for (var i = 0; i < 20; i++)
      i < 10
          ? PdfRect(i * 10.0, 100, i * 10.0 + 9, 90)
          : PdfRect((i - 10) * 10.0, 80, (i - 10) * 10.0 + 9, 70),
  ];
  return PdfPageRawText(text, rects);
}

void main() {
  group('gesture arbitration', () {
    test('pen executes tool, finger pans, in every excerpt tool', () {
      for (final tool in [ExcerptTool.text, ExcerptTool.rect, ExcerptTool.lasso]) {
        expect(arbitrate(tool, ui.PointerDeviceKind.stylus), PointerRole.tool);
        expect(arbitrate(tool, ui.PointerDeviceKind.invertedStylus),
            PointerRole.tool);
        expect(arbitrate(tool, ui.PointerDeviceKind.touch), PointerRole.pan);
      }
    });
    test('read mode: everything pans', () {
      expect(arbitrate(ExcerptTool.read, ui.PointerDeviceKind.stylus),
          PointerRole.pan);
      expect(arbitrate(ExcerptTool.read, ui.PointerDeviceKind.touch),
          PointerRole.pan);
    });
  });

  group('sentence extension', () {
    test('extends partial selection to whole sentence', () {
      const text = '前一句。中间这一句是目标。后一句。';
      final (s, e) = extendToSentence(text, 6, 9);
      expect(text.substring(s, e), '中间这一句是目标。');
    });
    test('clamps at text edges', () {
      const text = '只有一句没有句号';
      final (s, e) = extendToSentence(text, 2, 4);
      expect((s, e), (0, text.length));
    });
  });

  group('dedupe', () {
    test('same range within window accepted once', () {
      final d = ExcerptDeduper();
      final t0 = DateTime(2026, 12, 17, 20);
      expect(d.accept('text:1:0:5', now: t0), isTrue);
      expect(
          d.accept('text:1:0:5', now: t0.add(const Duration(seconds: 1))),
          isFalse);
      expect(
          d.accept('text:1:0:5', now: t0.add(const Duration(seconds: 5))),
          isTrue);
      expect(
          d.accept('text:1:6:9', now: t0.add(const Duration(seconds: 5))),
          isTrue);
    });
  });

  group('rect / lasso char picking', () {
    test('rect picks chars by center, reading order', () {
      final page = fakePage();
      // Cover first line chars 2..5 only.
      final idx = charsInRect(page, const PdfRect(20, 100, 59, 90));
      expect(idx, [2, 3, 4, 5]);
      expect(textForIndices(page, idx), '2345');
    });
    test('rect spanning both lines', () {
      final page = fakePage();
      final idx = charsInRect(page, const PdfRect(0, 100, 35, 70));
      expect(idx, [0, 1, 2, 3, 10, 11, 12, 13]);
    });
    test('lasso polygon picks enclosed chars', () {
      final page = fakePage();
      final polygon = [
        const ui.Offset(15, 105),
        const ui.Offset(65, 105),
        const ui.Offset(65, 85),
        const ui.Offset(15, 85),
      ];
      expect(charsInPolygon(page, polygon), [2, 3, 4, 5, 6]);
    });
    test('empty region picks nothing', () {
      final page = fakePage();
      expect(charsInRect(page, const PdfRect(200, 50, 300, 10)), isEmpty);
      expect(charsInPolygon(page, const [ui.Offset(0, 0), ui.Offset(1, 1)]),
          isEmpty);
    });
    test('bounds union', () {
      final page = fakePage();
      final b = boundsForIndices(page, [2, 3, 12])!;
      expect((b.left, b.top, b.right, b.bottom), (20.0, 100.0, 39.0, 70.0));
    });
    test('nearest char stays on line', () {
      final page = fakePage();
      // Point nearer line 1 horizontally but on line 0 vertically.
      expect(nearestChar(page, const PdfPoint(44, 96)), 4);
      expect(nearestChar(page, const PdfPoint(44, 74)), 14);
    });
  });

  group('toolbar widget', () {
    testWidgets('tools switch, color and switches are tappable',
        (tester) async {
      var tool = ExcerptTool.text;
      var color = 0xFF0B6FE0;
      var continuous = true;
      var extend = true;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => ExcerptToolbar(
              tool: tool,
              onTool: (t) => setState(() => tool = t),
              color: color,
              colors: const [0xFF0B6FE0, 0xFFE5484D],
              onColor: (c) => setState(() => color = c),
              continuous: continuous,
              onContinuous: (v) => setState(() => continuous = v),
              autoExtend: extend,
              onAutoExtend: (v) => setState(() => extend = v),
            ),
          ),
        ),
      ));
      // Switch back to read (the regression: overlay used to block this).
      await tester.tap(find.byKey(const ValueKey('excerpt-tool-read')));
      await tester.pump();
      expect(tool, ExcerptTool.read);
      // Switches hidden in read mode, visible in excerpt tools.
      expect(find.text('连续摘录'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('excerpt-tool-rect')));
      await tester.pump();
      expect(tool, ExcerptTool.rect);
      await tester.tap(find.byKey(const ValueKey('excerpt-color-${0xFFE5484D}')));
      await tester.pump();
      expect(color, 0xFFE5484D);
      await tester.tap(find.text('连续摘录'));
      await tester.pump();
      expect(continuous, isFalse);
      await tester.tap(find.text('扩到整句'));
      await tester.pump();
      expect(extend, isFalse);
      await tester.tap(find.byKey(const ValueKey('excerpt-tool-lasso')));
      await tester.pump();
      expect(tool, ExcerptTool.lasso);
    });
  });

  group('pointer simulation through arbitration', () {
    testWidgets('finger drag never excerpts; pen drag excerpts once',
        (tester) async {
      var excerpts = 0;
      var pans = 0;
      final deduper = ExcerptDeduper();
      const tool = ExcerptTool.text;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) {
              if (arbitrate(tool, e.kind) == PointerRole.pan) pans++;
            },
            onPointerUp: (e) {
              if (arbitrate(tool, e.kind) == PointerRole.tool &&
                  deduper.accept('text:1:0:5')) {
                excerpts++;
              }
            },
            child: const SizedBox.expand(),
          ),
        ),
      ));
      // Finger drag.
      final finger = await tester.startGesture(const Offset(100, 100),
          kind: ui.PointerDeviceKind.touch);
      await finger.moveTo(const Offset(300, 100));
      await finger.up();
      await tester.pump();
      expect(excerpts, 0);
      expect(pans, 1);
      // Pen drag twice over the same range: one excerpt only.
      for (var i = 0; i < 2; i++) {
        final pen = await tester.startGesture(const Offset(100, 200),
            kind: ui.PointerDeviceKind.stylus);
        await pen.moveTo(const Offset(300, 200));
        await pen.up();
        await tester.pump();
      }
      expect(excerpts, 1);
    });
  });
}
