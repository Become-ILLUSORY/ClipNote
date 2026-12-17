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
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    ClipStore.open().then((store) {
      if (!mounted) return;
      setState(() {
        _store = store;
        _books = store.books();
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
      setState(() => _books = _store!.books());
      _open(book);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  void _open(Book book) {
    SpikeState.lastPdfPath = book.path;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => WorkspacePage(store: _store!, book: book),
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
            ],
          ),
          const SizedBox(height: 18),
          Expanded(
            child: _books.isEmpty
                ? const Center(
                    child: Text('书架还是空的，导入一本 PDF 开始摘录',
                        style: TextStyle(color: Color(0xFF7A8794))),
                  )
                : GridView.builder(
                    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 240,
                      mainAxisSpacing: 16,
                      crossAxisSpacing: 16,
                      childAspectRatio: 0.78,
                    ),
                    itemCount: _books.length,
                    itemBuilder: (context, i) {
                      final book = _books[i];
                      final notes = _store!.notesForBook(book.id).length;
                      return Card(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () => _open(book),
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
                                Text('$notes 个节点',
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
