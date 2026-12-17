import 'package:flutter_test/flutter_test.dart';
import 'package:clipnote/main.dart';

void main() {
  testWidgets('spike home shows four tabs', (tester) async {
    await tester.pumpWidget(const ClipNoteApp());
    expect(find.text('PDF 摘录'), findsOneWidget);
    expect(find.text('手写'), findsOneWidget);
    expect(find.text('脑图 5000'), findsOneWidget);
    expect(find.text('自测'), findsOneWidget);
  });
}
