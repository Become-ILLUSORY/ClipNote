import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fsrs.dart';

class Book {
  Book({
    required this.id,
    required this.title,
    required this.path,
    required this.hash,
    required this.addedAt,
    this.lastPage = 1,
    this.lastOpenedAt,
    this.setId,
  });
  final int id;
  final String title;
  final String path;
  final String hash;
  final int addedAt;
  final int lastPage;
  final int? lastOpenedAt;
  final int? setId;
}

class StudySet {
  StudySet({required this.id, required this.title, required this.createdAt});
  final int id;
  final String title;
  final int createdAt;
}

class NoteNode {
  NoteNode({
    required this.id,
    required this.bookId,
    this.parentId,
    required this.title,
    this.page,
    this.boundsJson,
    required this.createdAt,
    this.color = 0xFF0B6FE0,
    this.folded = false,
    this.imagePath,
  });
  final int id;
  final int bookId;
  final int? parentId;
  final String title;
  final int? page;
  final String? boundsJson;
  final int createdAt;
  final int color;
  final bool folded;
  final String? imagePath;

  Map<String, Object?> toJson() => {
        'id': id,
        'bookId': bookId,
        'parentId': parentId,
        'title': title,
        'page': page,
        'boundsJson': boundsJson,
        'createdAt': createdAt,
        'color': color,
        'folded': folded ? 1 : 0,
        'imagePath': imagePath,
      };

  factory NoteNode.fromJson(Map<String, dynamic> j) => NoteNode(
        id: j['id'] as int,
        bookId: j['bookId'] as int,
        parentId: j['parentId'] as int?,
        title: j['title'] as String,
        page: j['page'] as int?,
        boundsJson: j['boundsJson'] as String?,
        createdAt: j['createdAt'] as int,
        color: (j['color'] as int?) ?? 0xFF0B6FE0,
        folded: ((j['folded'] as int?) ?? 0) != 0,
        imagePath: j['imagePath'] as String?,
      );
}

/// One ink stroke. Points are [x, y, pressure] triples.
/// For surface 'doc', x/y are normalized to the page (0..1) and page is set.
/// For surface 'mind', x/y are mind-canvas coordinates.
class InkStroke {
  InkStroke({
    required this.id,
    required this.bookId,
    required this.surface,
    this.page,
    required this.tool,
    required this.color,
    required this.width,
    required this.points,
    required this.createdAt,
  });
  final int id;
  final int bookId;
  final String surface;
  final int? page;
  final String tool; // pen | marker
  final int color;
  final double width;
  final List<List<double>> points;
  final int createdAt;
}

/// Local store: SQLite + content-addressed book files in app documents.
class ClipStore {
  ClipStore._(this._db, this._docs);
  final Database _db;
  final Directory _docs;

  static Future<ClipStore> open() async {
    final docs = await getApplicationDocumentsDirectory();
    final db = sqlite3.open('${docs.path}/clipnote.db');
    db.execute('''
      CREATE TABLE IF NOT EXISTS books(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        path TEXT NOT NULL,
        hash TEXT NOT NULL UNIQUE,
        added_at INTEGER NOT NULL
      );
      CREATE TABLE IF NOT EXISTS notes(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        book_id INTEGER NOT NULL REFERENCES books(id),
        parent_id INTEGER,
        title TEXT NOT NULL,
        page INTEGER,
        bounds_json TEXT,
        created_at INTEGER NOT NULL
      );
      CREATE TABLE IF NOT EXISTS study_sets(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        created_at INTEGER NOT NULL
      );
      CREATE TABLE IF NOT EXISTS cards(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        note_id INTEGER NOT NULL UNIQUE REFERENCES notes(id),
        stability REAL NOT NULL DEFAULT 0,
        difficulty REAL NOT NULL DEFAULT 0,
        reps INTEGER NOT NULL DEFAULT 0,
        lapses INTEGER NOT NULL DEFAULT 0,
        state INTEGER NOT NULL DEFAULT 0,
        due_at INTEGER NOT NULL DEFAULT 0,
        last_review_at INTEGER NOT NULL DEFAULT 0
      );
      CREATE TABLE IF NOT EXISTS settings(
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      );
      CREATE TABLE IF NOT EXISTS strokes(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        book_id INTEGER NOT NULL REFERENCES books(id),
        surface TEXT NOT NULL,
        page INTEGER,
        tool TEXT NOT NULL,
        color INTEGER NOT NULL,
        width REAL NOT NULL,
        points_json TEXT NOT NULL,
        created_at INTEGER NOT NULL
      );
    ''');
    // Additive migrations for existing installs.
    void addColumn(String table, String column, String type) {
      final cols = db.select('PRAGMA table_info($table)');
      if (!cols.any((r) => r['name'] == column)) {
        db.execute('ALTER TABLE $table ADD COLUMN $column $type');
      }
    }

    addColumn('books', 'last_page', 'INTEGER NOT NULL DEFAULT 1');
    addColumn('books', 'last_opened_at', 'INTEGER');
    addColumn('books', 'set_id', 'INTEGER');
    addColumn('notes', 'color', 'INTEGER NOT NULL DEFAULT 4280318176');
    addColumn('notes', 'folded', 'INTEGER NOT NULL DEFAULT 0');
    addColumn('notes', 'image_path', 'TEXT');
    return ClipStore._(db, docs);
  }

  Book _bookFromRow(Row r) => Book(
        id: r['id'] as int,
        title: r['title'] as String,
        path: r['path'] as String,
        hash: r['hash'] as String,
        addedAt: r['added_at'] as int,
        lastPage: (r['last_page'] as int?) ?? 1,
        lastOpenedAt: r['last_opened_at'] as int?,
        setId: r['set_id'] as int?,
      );

  List<Book> books({int? setId, bool onlyUnset = false}) {
    final rows = onlyUnset
        ? _db.select(
            'SELECT * FROM books WHERE set_id IS NULL ORDER BY COALESCE(last_opened_at, added_at) DESC')
        : setId != null
            ? _db.select(
                'SELECT * FROM books WHERE set_id = ? ORDER BY COALESCE(last_opened_at, added_at) DESC',
                [setId])
            : _db.select(
                'SELECT * FROM books ORDER BY COALESCE(last_opened_at, added_at) DESC');
    return [for (final r in rows) _bookFromRow(r)];
  }

  Future<Book> importBook(String sourcePath) async {
    final bytes = await File(sourcePath).readAsBytes();
    final hash = sha256.convert(bytes).toString();
    final existing = _db.select('SELECT * FROM books WHERE hash = ?', [hash]);
    if (existing.isNotEmpty) return _bookFromRow(existing.first);
    final dir = Directory('${_docs.path}/books');
    await dir.create(recursive: true);
    final dest = '${dir.path}/$hash.pdf';
    await File(dest).writeAsBytes(bytes, flush: true);
    final title = sourcePath
        .split('/')
        .last
        .replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '');
    final now = DateTime.now().millisecondsSinceEpoch;
    _db.execute(
      'INSERT INTO books(title, path, hash, added_at) VALUES(?,?,?,?)',
      [title, dest, hash, now],
    );
    return Book(
        id: _db.lastInsertRowId, title: title, path: dest, hash: hash, addedAt: now);
  }

  void setLastPage(int bookId, int page) {
    _db.execute(
      'UPDATE books SET last_page = ?, last_opened_at = ? WHERE id = ?',
      [page, DateTime.now().millisecondsSinceEpoch, bookId],
    );
  }

  void touchBook(int bookId) {
    _db.execute('UPDATE books SET last_opened_at = ? WHERE id = ?',
        [DateTime.now().millisecondsSinceEpoch, bookId]);
  }

  String? setting(String key) {
    final rows = _db.select('SELECT value FROM settings WHERE key = ?', [key]);
    return rows.isEmpty ? null : rows.first['value'] as String;
  }

  void setSetting(String key, String value) => _db.execute(
        'INSERT INTO settings(key, value) VALUES(?,?) '
        'ON CONFLICT(key) DO UPDATE SET value = excluded.value',
        [key, value],
      );

  Directory get docsDir => _docs;

  // ---- study sets ----
  List<StudySet> studySets() {
    final rows = _db.select('SELECT * FROM study_sets ORDER BY created_at');
    return [
      for (final r in rows)
        StudySet(
          id: r['id'] as int,
          title: r['title'] as String,
          createdAt: r['created_at'] as int,
        ),
    ];
  }

  StudySet addStudySet(String title) {
    final now = DateTime.now().millisecondsSinceEpoch;
    _db.execute('INSERT INTO study_sets(title, created_at) VALUES(?,?)', [title, now]);
    return StudySet(id: _db.lastInsertRowId, title: title, createdAt: now);
  }

  void renameStudySet(int id, String title) =>
      _db.execute('UPDATE study_sets SET title = ? WHERE id = ?', [title, id]);

  void deleteStudySet(int id) {
    _db.execute('UPDATE books SET set_id = NULL WHERE set_id = ?', [id]);
    _db.execute('DELETE FROM study_sets WHERE id = ?', [id]);
  }

  void setBookSet(int bookId, int? setId) =>
      _db.execute('UPDATE books SET set_id = ? WHERE id = ?', [setId, bookId]);

  int bookCountInSet(int setId) =>
      _db.select('SELECT COUNT(*) c FROM books WHERE set_id = ?', [setId]).first['c'] as int;

  // ---- notes ----
  NoteNode _noteFromRow(Row r, int bookId) => NoteNode(
        id: r['id'] as int,
        bookId: bookId,
        parentId: r['parent_id'] as int?,
        title: r['title'] as String,
        page: r['page'] as int?,
        boundsJson: r['bounds_json'] as String?,
        createdAt: r['created_at'] as int,
        color: (r['color'] as int?) ?? 0xFF0B6FE0,
        folded: ((r['folded'] as int?) ?? 0) != 0,
        imagePath: r['image_path'] as String?,
      );

  List<NoteNode> notesForBook(int bookId) {
    final rows = _db.select(
      'SELECT * FROM notes WHERE book_id = ? ORDER BY created_at',
      [bookId],
    );
    return [for (final r in rows) _noteFromRow(r, bookId)];
  }

  NoteNode addNote({
    required int bookId,
    int? parentId,
    required String title,
    int? page,
    List<Map<String, Object?>>? bounds,
    int color = 0xFF0B6FE0,
    String? imagePath,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    _db.execute(
      'INSERT INTO notes(book_id, parent_id, title, page, bounds_json, created_at, color, image_path) VALUES(?,?,?,?,?,?,?,?)',
      [bookId, parentId, title, page, bounds == null ? null : jsonEncode(bounds), now, color, imagePath],
    );
    return NoteNode(
      id: _db.lastInsertRowId,
      bookId: bookId,
      parentId: parentId,
      title: title,
      page: page,
      createdAt: now,
      color: color,
      imagePath: imagePath,
    );
  }

  void updateNoteTitle(int id, String title) =>
      _db.execute('UPDATE notes SET title = ? WHERE id = ?', [title, id]);

  void setNoteColor(int id, int color) =>
      _db.execute('UPDATE notes SET color = ? WHERE id = ?', [color, id]);

  void setNoteFolded(int id, bool folded) =>
      _db.execute('UPDATE notes SET folded = ? WHERE id = ?', [folded ? 1 : 0, id]);

  /// Reparent; returns false if it would create a cycle.
  bool reparentNote(int id, int? newParentId) {
    if (newParentId == id) return false;
    var cursor = newParentId;
    final seen = <int>{};
    while (cursor != null && seen.add(cursor)) {
      if (cursor == id) return false;
      final row = _db.select('SELECT parent_id FROM notes WHERE id = ?', [cursor]);
      cursor = row.isEmpty ? null : row.first['parent_id'] as int?;
    }
    _db.execute('UPDATE notes SET parent_id = ? WHERE id = ?', [newParentId, id]);
    return true;
  }

  void deleteNote(int id) {
    final row = _db.select('SELECT parent_id FROM notes WHERE id = ?', [id]);
    final parent = row.isEmpty ? null : row.first['parent_id'];
    _db.execute('UPDATE notes SET parent_id = ? WHERE parent_id = ?', [parent, id]);
    _db.execute('DELETE FROM notes WHERE id = ?', [id]);
  }

  /// Replace all notes of a book with a snapshot (undo/redo), preserving ids.
  void restoreNotes(int bookId, List<NoteNode> snapshot) {
    _db.execute('BEGIN');
    try {
      _db.execute('DELETE FROM notes WHERE book_id = ?', [bookId]);
      for (final n in snapshot) {
        _db.execute(
          'INSERT INTO notes(id, book_id, parent_id, title, page, bounds_json, created_at, color, folded, image_path) VALUES(?,?,?,?,?,?,?,?,?,?)',
          [
            n.id,
            bookId,
            n.parentId,
            n.title,
            n.page,
            n.boundsJson,
            n.createdAt,
            n.color,
            n.folded ? 1 : 0,
            n.imagePath,
          ],
        );
      }
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  // ---- ink strokes ----
  InkStroke addStroke({
    required int bookId,
    required String surface,
    int? page,
    required String tool,
    required int color,
    required double width,
    required List<List<double>> points,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    _db.execute(
      'INSERT INTO strokes(book_id, surface, page, tool, color, width, points_json, created_at) VALUES(?,?,?,?,?,?,?,?)',
      [bookId, surface, page, tool, color, width, jsonEncode(points), now],
    );
    return InkStroke(
      id: _db.lastInsertRowId,
      bookId: bookId,
      surface: surface,
      page: page,
      tool: tool,
      color: color,
      width: width,
      points: points,
      createdAt: now,
    );
  }

  List<InkStroke> strokesForBook(int bookId) {
    final rows = _db.select(
      'SELECT * FROM strokes WHERE book_id = ? ORDER BY created_at',
      [bookId],
    );
    return [
      for (final r in rows)
        InkStroke(
          id: r['id'] as int,
          bookId: bookId,
          surface: r['surface'] as String,
          page: r['page'] as int?,
          tool: r['tool'] as String,
          color: r['color'] as int,
          width: (r['width'] as num).toDouble(),
          points: [
            for (final p in jsonDecode(r['points_json'] as String) as List)
              [for (final v in p as List) (v as num).toDouble()],
          ],
          createdAt: r['created_at'] as int,
        ),
    ];
  }

  void deleteStroke(int id) => _db.execute('DELETE FROM strokes WHERE id = ?', [id]);

  void updateStrokePoints(int id, List<List<double>> points) => _db.execute(
        'UPDATE strokes SET points_json = ? WHERE id = ?',
        [jsonEncode(points), id],
      );
}

class ReviewCard {
  ReviewCard({
    required this.id,
    required this.note,
    required this.bookTitle,
    required this.fsrs,
  });
  final int id;
  final NoteNode note;
  final String bookTitle;
  final FsrsState fsrs;
}

extension ClipStoreCards on ClipStore {
  List<ReviewCard> dueCards({int limit = 50}) {
    _db.execute('INSERT OR IGNORE INTO cards(note_id) SELECT id FROM notes');
    final now = DateTime.now().millisecondsSinceEpoch;
    final rows = _db.select(
      'SELECT c.*, n.book_id, n.parent_id, n.title, n.page, n.bounds_json, '
      'n.created_at AS note_created, n.color, n.folded, n.image_path, b.title AS book_title '
      'FROM cards c JOIN notes n ON n.id = c.note_id '
      'JOIN books b ON b.id = n.book_id '
      'WHERE c.due_at <= ? ORDER BY c.due_at LIMIT ?',
      [now, limit],
    );
    return [
      for (final r in rows)
        ReviewCard(
          id: r['id'] as int,
          bookTitle: r['book_title'] as String,
          note: NoteNode(
            id: r['note_id'] as int,
            bookId: r['book_id'] as int,
            parentId: r['parent_id'] as int?,
            title: r['title'] as String,
            page: r['page'] as int?,
            boundsJson: r['bounds_json'] as String?,
            createdAt: r['note_created'] as int,
            color: (r['color'] as int?) ?? 0xFF0B6FE0,
            folded: ((r['folded'] as int?) ?? 0) != 0,
            imagePath: r['image_path'] as String?,
          ),
          fsrs: FsrsState(
            stability: (r['stability'] as num).toDouble(),
            difficulty: (r['difficulty'] as num).toDouble(),
            reps: r['reps'] as int,
            lapses: r['lapses'] as int,
            state: r['state'] as int,
            dueAt: r['due_at'] as int,
            lastReviewAt: r['last_review_at'] as int,
          ),
        ),
    ];
  }

  int dueCount() {
    _db.execute('INSERT OR IGNORE INTO cards(note_id) SELECT id FROM notes');
    final now = DateTime.now().millisecondsSinceEpoch;
    return _db
        .select('SELECT COUNT(*) c FROM cards WHERE due_at <= ?', [now])
        .first['c'] as int;
  }

  void saveCard(ReviewCard card) {
    final f = card.fsrs;
    _db.execute(
      'UPDATE cards SET stability=?, difficulty=?, reps=?, lapses=?, state=?, due_at=?, last_review_at=? WHERE id=?',
      [f.stability, f.difficulty, f.reps, f.lapses, f.state, f.dueAt, f.lastReviewAt, card.id],
    );
  }
}
