import 'dart:ui' show Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:clipnote/main.dart';

void main() {
  testWidgets('sidebar shows four sections', (tester) async {
    tester.view.physicalSize = const Size(2400, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ClipNoteApp());
    expect(find.text('主页'), findsOneWidget);
    expect(find.text('手写笔记'), findsOneWidget);
    expect(find.text('脑图'), findsOneWidget);
    expect(find.text('自测'), findsOneWidget);
  });
}
