import '../cloud/qiniu_client.dart';
import '../core/app_log.dart';
import '../models/memo.dart';
import '../models/note.dart';

/// 删除一条笔记在七牛上的文字、网页和照片。对齐安卓端 CloudDelete.java。
class CloudDelete {
  CloudDelete._();

  /// 返回删除成功的数量；返回失败的编号列表。
  static Future<({int deleted, List<String> failed})> deleteNote(Note note) async {
    if (note.status != 2 || note.remoteId.trim().isEmpty) {
      return (deleted: 0, failed: <String>[]);
    }

    final keys = <String>{
      QiniuClient.noteKey(note, 'json'),
      QiniuClient.noteKey(note, 'html'),
    };
    for (final b in note.blocks) {
      if (b.isImage && b.key.trim().isNotEmpty) keys.add(b.key.trim());
    }

    final failed = <String>[];
    var deleted = 0;
    for (final key in keys) {
      try {
        await QiniuClient.deleteObject(key);
        deleted++;
      } catch (e) {
        AppLog.instance.e('云端删除', '删除失败：$key', e);
        failed.add(key);
      }
    }
    return (deleted: deleted, failed: failed);
  }

  /// 删除一条备忘在七牛上的 JSON（对齐安卓 MemoCloud.deleteCloud，不删照片）。
  static Future<void> deleteMemo(Memo memo) async {
    if (memo.status != 2 || memo.remoteId.trim().isEmpty) return;
    final key = QiniuClient.memoJsonKey(memo);
    try {
      await QiniuClient.deleteObject(key);
    } catch (e) {
      AppLog.instance.w('备忘云端删除', '删除失败：$key，原因：$e');
    }
  }
}
