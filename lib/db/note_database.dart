import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/block.dart';
import '../models/memo.dart';
import '../models/note.dart';

/// 本地数据库：笔记表、备忘表。对齐安卓端 NoteDbHelper.java 的字段和排序。
/// 全新 iOS 端直接建最终表结构；云端换机恢复走 JSON 拉取。
class NoteDatabase {
  NoteDatabase._();
  static final NoteDatabase instance = NoteDatabase._();

  Database? _db;

  Future<Database> _open() async {
    if (_db != null) return _db!;
    final dir = await getDatabasesPath();
    final path = p.join(dir, 'notes.db');
    _db = await openDatabase(
      path,
      version: 7,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE notes (
            _id INTEGER PRIMARY KEY AUTOINCREMENT,
            remote_id TEXT,
            title TEXT,
            location TEXT,
            type TEXT,
            event_time INTEGER,
            body TEXT,
            blocks TEXT,
            people TEXT,
            photo_paths TEXT,
            photo_keys TEXT,
            status INTEGER,
            starred INTEGER,
            last_error TEXT,
            created_at INTEGER,
            updated_at INTEGER,
            cloud_put_time INTEGER
          )''');
        await db.execute('''
          CREATE TABLE memos (
            _id INTEGER PRIMARY KEY AUTOINCREMENT,
            remote_id TEXT,
            title TEXT,
            body TEXT,
            blocks TEXT,
            photo_paths TEXT,
            photo_keys TEXT,
            content TEXT,
            done INTEGER,
            status INTEGER,
            last_error TEXT,
            created_at INTEGER,
            updated_at INTEGER
          )''');
      },
    );
    return _db!;
  }

  // ===== 笔记 =====

  Future<int> insert(Note n) async {
    final db = await _open();
    n.syncPhotoLists();
    final id = await db.insert('notes', _noteValues(n));
    n.id = id;
    return id;
  }

  Future<void> update(Note n) async {
    final db = await _open();
    n.syncPhotoLists();
    await db.update('notes', _noteValues(n),
        where: '_id=?', whereArgs: [n.id]);
  }

  Future<Note?> get(int id) async {
    final db = await _open();
    final rows = await db.query('notes', where: '_id=?', whereArgs: [id]);
    return rows.isEmpty ? null : _noteFromRow(rows.first);
  }

  Future<Note?> findByRemoteId(String remoteId) async {
    if (remoteId.trim().isEmpty) return null;
    final db = await _open();
    final rows = await db.query('notes',
        where: 'remote_id=?', whereArgs: [remoteId], limit: 1);
    return rows.isEmpty ? null : _noteFromRow(rows.first);
  }

  Future<List<Note>> all() async {
    final db = await _open();
    final rows = await db.query('notes',
        orderBy: 'event_time DESC, _id DESC');
    return rows.map(_noteFromRow).toList();
  }

  Future<void> delete(int id) async {
    final db = await _open();
    await db.delete('notes', where: '_id=?', whereArgs: [id]);
  }

  Map<String, Object?> _noteValues(Note n) {
    // 旧版兼容：没有图文块时，把正文和照片填进 blocks。
    if (n.blocks.isEmpty) {
      if (n.body.trim().isNotEmpty) {
        n.blocks.add(Block(type: 'text', text: n.body));
      }
      for (var i = 0; i < n.photoPaths.length; i++) {
        final key = i < n.photoKeys.length ? n.photoKeys[i] : '';
        n.blocks.add(Block(
            type: 'image', localPath: n.photoPaths[i], key: key));
      }
    }
    n.syncPhotoLists();
    return {
      'remote_id': n.remoteId,
      'title': n.title,
      'location': n.location,
      'type': n.type,
      'event_time': n.eventTime,
      'body': n.body,
      'blocks': jsonEncode(n.blocks.map((b) => b.toJson()).toList()),
      'people': jsonEncode(n.people),
      'photo_paths': jsonEncode(n.photoPaths),
      'photo_keys': jsonEncode(n.photoKeys),
      'status': n.status,
      'starred': n.starred,
      'last_error': n.lastError,
      'created_at': n.createdAt,
      'updated_at': n.updatedAt,
      'cloud_put_time': n.cloudPutTime,
    };
  }

  Note _noteFromRow(Map<String, Object?> c) {
    final n = Note();
    n.id = (c['_id'] as num? ?? 0).toInt();
    n.remoteId = (c['remote_id'] as String? ?? '');
    n.title = (c['title'] as String? ?? '');
    n.location = (c['location'] as String? ?? '');
    n.type = (c['type'] as String? ?? '巡检');
    if (n.type == '保修') n.type = '报修';
    n.eventTime = (c['event_time'] as num? ?? n.eventTime).toInt();
    n.body = (c['body'] as String? ?? '');

    final blocksJson = c['blocks'] as String?;
    n.blocks = blocksJson == null
        ? []
        : (jsonDecode(blocksJson) as List)
            .map((e) => Block.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();

    n.people = _decodeStrList(c['people'] as String?);
    n.lastError = (c['last_error'] as String? ?? '');

    if (n.blocks.isEmpty) {
      if (n.body.trim().isNotEmpty) {
        n.blocks.add(Block(type: 'text', text: n.body));
      }
      n.photoPaths = _decodeStrList(c['photo_paths'] as String?);
      n.photoKeys = _decodeStrList(c['photo_keys'] as String?);
      for (var i = 0; i < n.photoPaths.length; i++) {
        final key = i < n.photoKeys.length ? n.photoKeys[i] : '';
        n.blocks.add(Block(
            type: 'image', localPath: n.photoPaths[i], key: key));
      }
    }
    n.syncPhotoLists();

    n.status = (c['status'] as num? ?? 0).toInt();
    n.starred = (c['starred'] as num? ?? 0).toInt();
    n.createdAt = (c['created_at'] as num? ?? n.createdAt).toInt();
    n.updatedAt = (c['updated_at'] as num? ?? n.updatedAt).toInt();
    n.cloudPutTime = (c['cloud_put_time'] as num? ?? 0).toInt();
    return n;
  }

  // ===== 备忘 =====

  Future<int> insertMemo(Memo m) async {
    final db = await _open();
    final id = await db.insert('memos', _memoValues(m));
    m.id = id;
    return id;
  }

  Future<void> updateMemo(Memo m) async {
    final db = await _open();
    await db.update('memos', _memoValues(m),
        where: '_id=?', whereArgs: [m.id]);
  }

  Future<Memo?> getMemo(int id) async {
    final db = await _open();
    final rows = await db.query('memos', where: '_id=?', whereArgs: [id]);
    return rows.isEmpty ? null : _memoFromRow(rows.first);
  }

  Future<Memo?> memoByRemoteId(String remoteId) async {
    if (remoteId.trim().isEmpty) return null;
    final db = await _open();
    final rows = await db.query('memos',
        where: 'remote_id=?', whereArgs: [remoteId], limit: 1);
    return rows.isEmpty ? null : _memoFromRow(rows.first);
  }

  Future<List<Memo>> allMemos() async {
    final db = await _open();
    final rows = await db.query('memos',
        orderBy: 'created_at DESC, _id DESC');
    return rows.map(_memoFromRow).toList();
  }

  Future<void> deleteMemo(int id) async {
    final db = await _open();
    await db.delete('memos', where: '_id=?', whereArgs: [id]);
  }

  Map<String, Object?> _memoValues(Memo m) {
    final paths = m.blocks.where((b) => b.isImage).map((b) => b.localPath).toList();
    final keys = m.blocks.where((b) => b.isImage).map((b) => b.key).toList();
    return {
      'remote_id': m.remoteId,
      'title': m.title,
      'body': m.body,
      'blocks': jsonEncode(m.blocks.map((b) => b.toJson()).toList()),
      'photo_paths': jsonEncode(paths),
      'photo_keys': jsonEncode(keys),
      'content': m.content,
      'done': m.done,
      'status': m.status,
      'last_error': m.lastError,
      'created_at': m.createdAt,
      'updated_at': m.updatedAt,
    };
  }

  Memo _memoFromRow(Map<String, Object?> c) {
    final m = Memo();
    m.id = (c['_id'] as num? ?? 0).toInt();
    m.remoteId = (c['remote_id'] as String? ?? '');
    m.title = (c['title'] as String? ?? '');
    m.body = (c['body'] as String? ?? '');
    final blocksJson = c['blocks'] as String?;
    m.blocks = blocksJson == null
        ? []
        : (jsonDecode(blocksJson) as List)
            .map((e) => Block.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
    m.content = (c['content'] as String? ?? '');

    // 兼容旧版纯文字备忘：没有图文块时，把旧文字放进正文。
    if (m.blocks.isEmpty && m.content.trim().isNotEmpty) {
      m.blocks.add(Block(type: 'text', text: m.content));
      if (m.body.isEmpty) m.body = m.content;
    }

    m.done = (c['done'] as num? ?? 0).toInt();
    m.status = (c['status'] as num? ?? 0).toInt();
    m.lastError = (c['last_error'] as String? ?? '');
    m.createdAt = (c['created_at'] as num? ?? m.createdAt).toInt();
    m.updatedAt = (c['updated_at'] as num? ?? m.updatedAt).toInt();
    return m;
  }

  List<String> _decodeStrList(String? s) {
    if (s == null || s.trim().isEmpty) return [];
    try {
      return (jsonDecode(s) as List).map((e) => e.toString()).toList();
    } catch (_) {
      return [];
    }
  }
}
