import 'dart:math' as math;

/// FSRS scheduler (v5 default weights, desired retention 0.9).
/// Grades: 1 again, 2 hard, 3 good, 4 easy.
class FsrsState {
  FsrsState({
    this.stability = 0,
    this.difficulty = 0,
    this.reps = 0,
    this.lapses = 0,
    this.state = 0, // 0 new, 1 learning, 2 review, 3 relearning
    this.dueAt = 0,
    this.lastReviewAt = 0,
  });
  double stability;
  double difficulty;
  int reps;
  int lapses;
  int state;
  int dueAt;
  int lastReviewAt;
}

class Fsrs {
  static const w = <double>[
    0.40255, 1.18385, 3.173, 15.69105, 7.1949, 0.5345, 1.4604, 0.0046,
    1.54575, 0.1192, 1.01925, 1.9395, 0.11, 0.29605, 2.2698, 0.2315,
    2.9898, 0.51655, 0.6621,
  ];
  static const decay = -0.5;
  static final factor = math.pow(0.9, 1 / decay) - 1;

  static double _clampD(double d) => d.clamp(1.0, 10.0);
  static double _initStability(int grade) => math.max(w[grade - 1], 0.1);
  static double _initDifficulty(int grade) =>
      _clampD(w[4] - math.exp(w[5] * (grade - 1)) + 1);

  static double retrievability(double elapsedDays, double stability) {
    if (stability <= 0) return 0;
    return math.pow(1 + factor * elapsedDays / stability, decay).toDouble();
  }

  static int intervalDays(double stability) {
    final days = stability / factor * (math.pow(0.9, 1 / decay) - 1);
    return days.round().clamp(1, 36500);
  }

  /// Preview interval in days for each grade without mutating [s].
  static Map<int, int> preview(FsrsState s, int nowMs) {
    return {
      for (final g in [1, 2, 3, 4])
        g: _next(
          FsrsState(
            stability: s.stability,
            difficulty: s.difficulty,
            reps: s.reps,
            lapses: s.lapses,
            state: s.state,
            dueAt: s.dueAt,
            lastReviewAt: s.lastReviewAt,
          ),
          g,
          nowMs,
        ).$2,
    };
  }

  static (FsrsState, int) _next(FsrsState s, int grade, int nowMs) {
    final elapsedDays = s.lastReviewAt == 0
        ? 0.0
        : (nowMs - s.lastReviewAt) / 86400000.0;
    int interval;
    if (s.state == 0) {
      s.stability = _initStability(grade);
      s.difficulty = _initDifficulty(grade);
      if (grade == 1) {
        s.state = 1;
        interval = 0; // relearn in minutes, handled by caller as same-day
      } else if (grade == 4) {
        s.state = 2;
        interval = intervalDays(s.stability);
      } else {
        s.state = 1;
        interval = grade == 2 ? 0 : 1;
        if (grade == 3) s.state = 2;
      }
    } else {
      final r = retrievability(elapsedDays, s.stability);
      // Difficulty update with mean reversion.
      final deltaD = -w[6] * (grade - 3);
      final dPrime = s.difficulty + deltaD * (10 - s.difficulty) / 9;
      s.difficulty = _clampD(w[7] * _initDifficulty(4) + (1 - w[7]) * dPrime);
      if (grade == 1) {
        s.lapses += 1;
        s.state = 3;
        s.stability = math.max(
          0.1,
          w[11] *
              math.pow(s.difficulty, -w[12]) *
              (math.pow(s.stability + 1, w[13]) - 1) *
              math.exp(w[14] * (1 - r)),
        );
        interval = 0;
      } else {
        final hardPenalty = grade == 2 ? w[15] : 1.0;
        final easyBonus = grade == 4 ? w[16] : 1.0;
        s.stability = s.stability *
            (1 +
                math.exp(w[8]) *
                    (11 - s.difficulty) *
                    math.pow(s.stability, -w[9]) *
                    (math.exp(w[10] * (1 - r)) - 1) *
                    hardPenalty *
                    easyBonus);
        s.state = 2;
        interval = intervalDays(s.stability);
      }
    }
    s.reps += 1;
    s.lastReviewAt = nowMs;
    s.dueAt = nowMs + (interval == 0 ? 10 * 60 * 1000 : interval * 86400000);
    return (s, interval);
  }

  static FsrsState review(FsrsState s, int grade, int nowMs) =>
      _next(s, grade, nowMs).$1;
}
