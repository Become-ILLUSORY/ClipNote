import 'package:clipnote/fsrs.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('new card good grade schedules days ahead', () {
    final now = DateTime(2026, 12, 17).millisecondsSinceEpoch;
    final s = Fsrs.review(FsrsState(), 3, now);
    expect(s.stability, greaterThan(0));
    expect(s.dueAt, greaterThan(now));
    expect(s.reps, 1);
  });

  test('easy interval longer than hard', () {
    final now = DateTime(2026, 12, 17).millisecondsSinceEpoch;
    final preview = Fsrs.preview(FsrsState(), now);
    expect(preview[4]!, greaterThan(preview[2]!));
    expect(preview[1], 0);
  });

  test('again after review counts lapse and shortens', () {
    final now = DateTime(2026, 12, 17).millisecondsSinceEpoch;
    final s = Fsrs.review(FsrsState(), 3, now);
    final later = now + 3 * 86400000;
    final s2 = Fsrs.review(s, 1, later);
    expect(s2.lapses, 1);
    expect(s2.dueAt - later, lessThan(86400000));
  });
}
