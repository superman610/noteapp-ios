import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/app_log.dart';
import '../db/note_database.dart';
import '../models/block.dart';

/// 清理整理：剔除已经找不到文件、又没有云端编号的失效图片块；
/// 删掉缓存目录里没被任何笔记/备忘引用的照片。
class Cleanup {
  Cleanup._();

  static Future<Directory> _photoDir() async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'photos'));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  /// 图片块还能用：本地文件在，或云端有编号可补。
  static bool _alive(Block b) =>
      b.key.isNotEmpty ||
      (b.localPath.isNotEmpty && File(b.localPath).existsSync());

  /// 剔除失效图片块，返回剔除了多少块。
  static Future<int> pruneOrphanBlocks() async {
    final db = NoteDatabase.instance;
    var removed = 0;

    final notes = await db.all();
    for (final n in notes) {
      final kept = n.blocks.where((b) => !b.isImage || _alive(b)).toList();
      if (kept.length != n.blocks.length) {
        removed += n.blocks.length - kept.length;
        n.blocks = kept;
        n.syncPhotoLists();
        await db.update(n);
      }
    }

    final memos = await db.allMemos();
    for (final m in memos) {
      final kept = m.blocks.where((b) => !b.isImage || _alive(b)).toList();
      if (kept.length != m.blocks.length) {
        removed += m.blocks.length - kept.length;
        m.blocks = kept;
        await db.updateMemo(m);
      }
    }

    if (removed > 0) {
      AppLog.instance.i('清理', '剔除失效图片块 $removed 个');
    }
    return removed;
  }

  /// 删掉缓存目录里没被引用的照片，返回删除了几张。
  static Future<int> cleanOrphanCache() async {
    final db = NoteDatabase.instance;
    final used = <String>{};
    for (final n in await db.all()) {
      for (final b in n.blocks) {
        if (b.localPath.isNotEmpty) used.add(File(b.localPath).absolute.path);
        if (b.thumbLocal.isNotEmpty) used.add(File(b.thumbLocal).absolute.path);
      }
    }
    for (final m in await db.allMemos()) {
      for (final b in m.blocks) {
        if (b.localPath.isNotEmpty) used.add(File(b.localPath).absolute.path);
        if (b.thumbLocal.isNotEmpty) used.add(File(b.thumbLocal).absolute.path);
      }
    }

    final dir = await _photoDir();
    var removed = 0;
    for (final f in dir.listSync()) {
      if (f is! File) continue;
      if (!used.contains(f.absolute.path)) {
        try {
          f.deleteSync();
          removed++;
        } catch (e) {
          AppLog.instance.w('清理', '缓存照片删除失败：${f.path}，原因：$e');
        }
      }
    }
    if (removed > 0) {
      AppLog.instance.i('清理', '清掉未引用缓存照片 $removed 张');
    }
    return removed;
  }
}
