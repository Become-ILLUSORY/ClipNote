import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

class Book {
  Book({required this.id, required this.title, required this.path, required this.hash, required this.addedAt});
  final int id;
  final String title;
  final String path;
  final String hash;
  final int addedAt;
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
  });
  final int id;
  final int bookId;
  final int? parentId;
  final String title;
  final int? page;
  final String? boundsJson;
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
    ''');
    return ClipStore._(db, docs);
  }

  List<Book> books() {
    final rows = _db.select('SELECT * FROM books ORDER BY added_at DESC');
    return [
      for (final r in rows)
        Book(
          id: r['id'] as int,
          title: r['title'] as String,
          path: r['path'] as String,
          hash: r['hash'] as String,
          addedAt: r['added_at'] as int,
        ),
    ];
  }

  /// Imports a PDF: hash, copy into books/HASH.pdf, dedupe by hash.
  Future<Book> importBook(String sourcePath) async {
    final bytes = await File(sourcePath).readAsBytes();
    final hash = sha256.convert(bytes).toString();
    final existing = _db.select('SELECT * FROM books WHERE hash = ?', [hash]);
    if (existing.isNotEmpty) {
      final r = existing.first;
      return Book(
        id: r['id'] as int,
        title: r['title'] as String,
        path: r['path'] as String,
        hash: hash,
        addedAt: r['added_at'] as int,
      );
    }
    final dir = Directory('${_docs.path}/books');
    await dir.create(recursive: true);
    final dest = '${dir.path}/$hash.pdf';
    await File(dest).writeAsBytes(bytes, flush: true);
    final title = sourcePath.split('/').last.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '');
    final now = DateTime.now().millisecondsSinceEpoch;
    _db.execute(
      'INSERT INTO books(title, path, hash, added_at) VALUES(?,?,?,?)',
      [title, dest, hash, now],
    );
    return Book(id: _db.lastInsertRowId, title: title, path: dest, hash: hash, addedAt: now);
  }

  List<NoteNode> notesForBook(int bookId) {
    final rows = _db.select(
      'SELECT * FROM notes WHERE book_id = ? ORDER BY created_at',
      [bookId],
    );
    return [
      for (final r in rows)
        NoteNode(
          id: r['id'] as int,
          bookId: bookId,
          parentId: r['parent_id'] as int?,
          title: r['title'] as String,
          page: r['page'] as int?,
          boundsJson: r['bounds_json'] as String?,
          createdAt: r['created_at'] as int,
        ),
    ];
  }

  NoteNode addNote({
    required int bookId,
    int? parentId,
    required String title,
    int? page,
    List<Map<String, Object?>>? bounds,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    _db.execute(
      'INSERT INTO notes(book_id, parent_id, title, page, bounds_json, created_at) VALUES(?,?,?,?,?,?)',
      [bookId, parentId, title, page, bounds == null ? null : jsonEncode(bounds), now],
    );
    return NoteNode(
      id: _db.lastInsertRowId,
      bookId: bookId,
      parentId: parentId,
      title: title,
      page: page,
      createdAt: now,
    );
  }

  void deleteNote(int id) {
    // Children re-parent to the deleted node's parent.
    final row = _db.select('SELECT parent_id FROM notes WHERE id = ?', [id]);
    final parent = row.isEmpty ? null : row.first['parent_id'];
    _db.execute('UPDATE notes SET parent_id = ? WHERE parent_id = ?', [parent, id]);
    _db.execute('DELETE FROM notes WHERE id = ?', [id]);
  }
}
