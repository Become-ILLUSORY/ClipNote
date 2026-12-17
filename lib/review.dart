import 'package:material_ui/material_ui.dart';

import 'data.dart';
import 'fsrs.dart';
import 'spike_log.dart';

/// FSRS review queue: cards are generated from mind-map notes.
/// Front = cloze-style prompt (book + page, key phrase blanked when possible),
/// back = full note title. Grade with Again/Hard/Good/Easy.
class ReviewPage extends StatefulWidget {
  const ReviewPage({super.key});
  @override
  State<ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends State<ReviewPage> {
  ClipStore? _store;
  List<ReviewCard> _queue = [];
  int _index = 0;
  bool _revealed = false;
  int _done = 0;

  @override
  void initState() {
    super.initState();
    ClipStore.open().then((store) {
      if (!mounted) return;
      setState(() {
        _store = store;
        _queue = store.dueCards();
      });
    });
  }

  void _reload() {
    if (_store == null) return;
    setState(() {
      _queue = _store!.dueCards();
      _index = 0;
      _revealed = false;
      _done = 0;
    });
  }

  String _cloze(String title) {
    // Blank the longest run of CJK/word chars in the middle as the recall cue.
    if (title.length < 8) return title;
    final start = title.length ~/ 3;
    final end = (title.length * 2 ~/ 3).clamp(start + 1, title.length);
    return '${title.substring(0, start)}＿＿＿＿${title.substring(end)}';
  }

  void _grade(int grade) {
    final card = _queue[_index];
    final now = DateTime.now().millisecondsSinceEpoch;
    Fsrs.review(card.fsrs, grade, now);
    _store!.saveCard(card);
    SpikeLog.log('review',
        'card=${card.id} grade=$grade stability=${card.fsrs.stability.toStringAsFixed(2)} dueInDays=${((card.fsrs.dueAt - now) / 86400000).toStringAsFixed(1)}');
    setState(() {
      _done++;
      _index++;
      _revealed = false;
      if (_index >= _queue.length) {
        // Pull newly-due (again cards come back in 10 min; show completion).
        _queue = _store!.dueCards();
        _index = 0;
      }
    });
  }

  String _intervalLabel(int days) =>
      days == 0 ? '10分钟' : days == 1 ? '1天' : days < 30 ? '$days天' : '${(days / 30).toStringAsFixed(1)}月';

  @override
  Widget build(BuildContext context) {
    if (_store == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_queue.isEmpty || _index >= _queue.length) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.celebration_outlined, size: 44, color: Color(0xFF0B6FE0)),
            const SizedBox(height: 14),
            Text(_done > 0 ? '本轮复习完成，共 $_done 张' : '暂无待复习卡片',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            const Text('在工作区摘录节点后，卡片会自动生成',
                style: TextStyle(color: Color(0xFF7A8794))),
            const SizedBox(height: 18),
            FilledButton.tonal(onPressed: _reload, child: const Text('刷新队列')),
          ],
        ),
      );
    }
    final card = _queue[_index];
    final now = DateTime.now().millisecondsSinceEpoch;
    final preview = Fsrs.preview(card.fsrs, now);
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 10, 28, 28),
      child: Column(
        children: [
          Row(
            children: [
              Chip(label: Text('待复习 ${_queue.length - _index}')),
              const SizedBox(width: 8),
              Chip(label: Text('已完成 $_done')),
              const Spacer(),
              IconButton(
                tooltip: '刷新队列',
                onPressed: _reload,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: Card(
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => setState(() => _revealed = true),
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              color: Color(card.note.color),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${card.bookTitle}${card.note.page != null ? ' · 第 ${card.note.page} 页' : ''}',
                              style: const TextStyle(color: Color(0xFF7A8794)),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(
                            card.fsrs.reps == 0 ? '新卡' : '复习 ${card.fsrs.reps} 次',
                            style: const TextStyle(color: Color(0xFF7A8794)),
                          ),
                        ],
                      ),
                      const Spacer(),
                      Text(
                        _revealed ? card.note.title : _cloze(card.note.title),
                        style: const TextStyle(
                            fontSize: 24, fontWeight: FontWeight.w700, height: 1.5),
                      ),
                      const Spacer(),
                      Text(
                        _revealed ? '按记忆程度评分' : '点卡片看答案',
                        style: const TextStyle(color: Color(0xFF7A8794)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (_revealed)
            Row(
              children: [
                for (final (grade, label, color) in [
                  (1, '重来', const Color(0xFFE5484D)),
                  (2, '困难', const Color(0xFFF5A524)),
                  (3, '良好', const Color(0xFF30A46C)),
                  (4, '简单', const Color(0xFF0B6FE0)),
                ]) ...[
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: color),
                      onPressed: () => _grade(grade),
                      child: Text('$label\n${_intervalLabel(preview[grade]!)}',
                          textAlign: TextAlign.center),
                    ),
                  ),
                  if (grade < 4) const SizedBox(width: 10),
                ],
              ],
            )
          else
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => setState(() => _revealed = true),
                child: const Text('显示答案'),
              ),
            ),
        ],
      ),
    );
  }
}
