import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'data.dart';
import 'spike_log.dart';
import 'workspace.dart';

/// Bookshelf: import PDFs (copied into app storage, deduped by hash),
/// tap a book to open the split workspace.
class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});
  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  ClipStore? _store;
  List<Book> _books = [];
  List<StudySet> _sets = [];
  int? _filterSetId; // null = all, -1 = unset
  bool _importing = false;
  String _query = '';

  List<Book> get _visibleBooks => _query.isEmpty
      ? _books
      : _books.where((b) => b.title.contains(_query)).toList();

  void _refresh() {
    if (_store == null) return;
    _sets = _store!.studySets();
    _books = _filterSetId == null
        ? _store!.books()
        : _filterSetId == -1
            ? _store!.books(onlyUnset: true)
            : _store!.books(setId: _filterSetId);
  }

  @override
  void initState() {
    super.initState();
    ClipStore.open().then((store) {
      if (!mounted) return;
      setState(() {
        _store = store;
        _refresh();
      });
    });
  }

  Future<void> _import() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
    );
    final path = file?.path;
    if (path == null || _store == null) return;
    setState(() => _importing = true);
    try {
      final book = await _store!.importBook(path);
      SpikeLog.log('library', 'imported book=${book.id} title=${book.title}');
      SpikeState.lastPdfPath = book.path;
      if (!mounted) return;
      setState(_refresh);
      _open(book);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  void _open(Book book) {
    SpikeState.lastPdfPath = book.path;
    Navigator.of(context)
        .push(
          MaterialPageRoute(
            builder: (_) => WorkspacePage(store: _store!, book: book),
          ),
        )
        .then((_) {
      if (mounted) setState(_refresh);
    });
  }

  Future<void> _newSet() async {
    final controller = TextEditingController();
    final title = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('新建学习集'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '学习集名称，如：考研 408'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    if (title == null || title.isEmpty || _store == null) return;
    final set = _store!.addStudySet(title);
    setState(() {
      _filterSetId = set.id;
      _refresh();
    });
  }

  void _setMenu(StudySet set) {
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('重命名学习集'),
              onTap: () async {
                Navigator.pop(context);
                final controller = TextEditingController(text: set.title);
                final title = await showDialog<String>(
                  context: this.context,
                  builder: (context) => AlertDialog(
                    title: const Text('重命名学习集'),
                    content: TextField(controller: controller, autofocus: true),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('取消')),
                      FilledButton(
                        onPressed: () =>
                            Navigator.pop(context, controller.text.trim()),
                        child: const Text('保存'),
                      ),
                    ],
                  ),
                );
                if (title != null && title.isNotEmpty) {
                  _store!.renameStudySet(set.id, title);
                  setState(_refresh);
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: const Text('删除学习集（书保留）'),
              onTap: () {
                Navigator.pop(context);
                _store!.deleteStudySet(set.id);
                setState(() {
                  if (_filterSetId == set.id) _filterSetId = null;
                  _refresh();
                });
              },
            ),
          ],
        ),
      ),
    );
  }

  void _bookMenu(Book book) {
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.folder_outlined),
              title: const Text('移出学习集'),
              onTap: () {
                Navigator.pop(context);
                _store!.setBookSet(book.id, null);
                setState(_refresh);
              },
            ),
            for (final set in _sets)
              ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: Text('移入「${set.title}」'),
                trailing: book.setId == set.id ? const Icon(Icons.check) : null,
                onTap: () {
                  Navigator.pop(context);
                  _store!.setBookSet(book.id, set.id);
                  setState(_refresh);
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              FilledButton.icon(
                onPressed: _importing ? null : _import,
                icon: const Icon(Icons.add),
                label: Text(_importing ? '导入中…' : '导入 PDF'),
              ),
              const SizedBox(width: 10),
              Chip(label: Text('书架 ${_books.length} 本')),
              const SizedBox(width: 14),
              SizedBox(
                width: 260,
                child: TextField(
                  decoration: const InputDecoration(
                    hintText: '搜索书名',
                    prefixIcon: Icon(Icons.search, size: 20),
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.all(Radius.circular(999)),
                    ),
                  ),
                  onChanged: (v) => setState(() => _query = v.trim()),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ChoiceChip(
                  label: const Text('全部'),
                  selected: _filterSetId == null,
                  onSelected: (_) => setState(() {
                    _filterSetId = null;
                    _refresh();
                  }),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('未分组'),
                  selected: _filterSetId == -1,
                  onSelected: (_) => setState(() {
                    _filterSetId = -1;
                    _refresh();
                  }),
                ),
                for (final set in _sets) ...[
                  const SizedBox(width: 8),
                  GestureDetector(
                    onLongPress: () => _setMenu(set),
                    child: ChoiceChip(
                      label: Text(
                          '${set.title} · ${_store?.bookCountInSet(set.id) ?? 0}'),
                      selected: _filterSetId == set.id,
                      onSelected: (_) => setState(() {
                        _filterSetId = set.id;
                        _refresh();
                      }),
                    ),
                  ),
                ],
                const SizedBox(width: 8),
                ActionChip(
                  avatar: const Icon(Icons.add, size: 16),
                  label: const Text('学习集'),
                  onPressed: _newSet,
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Expanded(
            child: _books.isEmpty
                ? Center(
                    child: Text(_filterSetId == null ? '书架还是空的，导入一本 PDF 开始摘录' : '这个学习集里还没有书，长按书卡移入',
                        style: TextStyle(color: Color(0xFF7A8794))),
                  )
                : GridView.builder(
                    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 240,
                      mainAxisSpacing: 16,
                      crossAxisSpacing: 16,
                      childAspectRatio: 0.78,
                    ),
                    itemCount: _visibleBooks.length,
                    itemBuilder: (context, i) {
                      final book = _visibleBooks[i];
                      final notes = _store!.notesForBook(book.id).length;
                      return Card(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () => _open(book),
                          onLongPress: () => _bookMenu(book),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFDCE9F5),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: const Icon(Icons.menu_book_outlined,
                                      color: Color(0xFF0B6FE0)),
                                ),
                                const SizedBox(height: 14),
                                Text(
                                  book.title,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 15, fontWeight: FontWeight.w700, height: 1.35),
                                ),
                                const Spacer(),
                                Text('$notes 个节点 · 读到第 ${book.lastPage} 页',
                                    style: const TextStyle(
                                        fontSize: 12, color: Color(0xFF7A8794))),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
