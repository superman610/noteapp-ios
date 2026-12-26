import 'dart:convert';
import 'dart:io';

import 'package:uuid/uuid.dart';

import '../cloud/qiniu_client.dart';
import '../core/app_log.dart';
import '../core/image_util.dart';
import '../db/note_database.dart';
import '../models/memo.dart';

/// 备忘上传编排。对齐安卓端 MemoCloud.java：
/// 先传还没传过的照片，再传备忘 JSON，最后回写本地状态；失败记状态 3 和错误原因。
class MemoUploader {
  MemoUploader._();

  static final Set<int> _active = {};
  static final List<void Function()> _listeners = [];

  static bool isUploading(int memoId) => _active.contains(memoId);

  /// 备忘上传状态（开始/完成/失败）落库后，监听的页面顺手重读列表。
  static void addListener(void Function() listener) => _listeners.add(listener);
  static void removeListener(void Function() listener) => _listeners.remove(listener);
  static void _notifyListeners() {
    for (final l in List.of(_listeners)) {
      l();
    }
  }

  /// 进入 App 后自动补传还没传上去、失败或卡在“上传中”的备忘。
  static Future<void> retryPending() async {
    final all = await NoteDatabase.instance.allMemos();
    for (final m in all) {
      if (m.status == 0 || m.status == 1 || m.status == 3) {
        upload(m.id);
      }
    }
  }

  static Future<void> upload(int memoId,
      {void Function(Memo memo)? onDone,
      void Function(String message)? onError}) async {
    if (!_active.add(memoId)) {
      AppLog.instance.w('备忘上传', '备忘 $memoId 已在上传中，忽略重复触发');
      onError?.call('这条备忘已经在上传中');
      return;
    }

    final db = NoteDatabase.instance;
    try {
      var m = await db.getMemo(memoId);
      if (m == null) {
        AppLog.instance.e('备忘上传', '本地备忘不存在，id=$memoId');
        onError?.call('备忘不存在');
        return;
      }

      if (m.remoteId.trim().isEmpty) {
        m.remoteId = const Uuid().v4().replaceAll('-', '');
      }

      m.status = 1;
      m.updatedAt = DateTime.now().millisecondsSinceEpoch;
      await db.updateMemo(m);
      _notifyListeners();

      // 照片上传：本地文件存在、还没编号的才传，编号回写图文块。
      for (final b in m.blocks) {
        if (!b.isImage) continue;
        if (b.key.isNotEmpty) continue;
        final file = File(b.localPath);
        if (!file.existsSync()) {
          AppLog.instance.w('备忘上传', '这张照片本地文件不存在，先跳过：${b.localPath}');
          continue;
        }
        final photoKey = QiniuClient.memoPhotoKey(m);
        final bytes = await file.readAsBytes();
        final token = await QiniuClient.fetchToken(photoKey);
        await QiniuClient.uploadBytes(bytes, photoKey, token);
        b.key = photoKey;
        // 从高清压一份小图传上去；小图失败不阻断高清。
        try {
          final thumb = ImageUtil.makeThumb(bytes, 960, 70);
          if (thumb != null) {
            final thumbKey = QiniuClient.thumbKeyFor(photoKey);
            final thumbToken = await QiniuClient.fetchToken(thumbKey);
            await QiniuClient.uploadBytes(thumb, thumbKey, thumbToken);
            b.thumbKey = thumbKey;
          }
        } catch (e) {
          AppLog.instance.w('备忘上传', '小图压缩上传失败，按高清兜底：$e');
        }
        m.updatedAt = DateTime.now().millisecondsSinceEpoch;
        await db.updateMemo(m);
      }

      final jsonKey = QiniuClient.memoJsonKey(m);
      final jsonToken = await QiniuClient.fetchToken(jsonKey);
      await QiniuClient.uploadText(await _buildJson(m), jsonKey, jsonToken);

      m.status = 2;
      m.lastError = '';
      m.updatedAt = DateTime.now().millisecondsSinceEpoch;
      await db.updateMemo(m);
      _notifyListeners();

      AppLog.instance.i('备忘上传', '备忘上传完成：id=$memoId，remoteId=${m.remoteId}');
      onDone?.call(m);
    } catch (e) {
      AppLog.instance.e('备忘上传', '备忘上传失败：id=$memoId', e);
      final msg = e.toString().isEmpty ? '上传失败' : e.toString();
      try {
        final latest = await db.getMemo(memoId);
        if (latest != null) {
          latest.status = 3;
          latest.lastError = msg;
          latest.updatedAt = DateTime.now().millisecondsSinceEpoch;
          await db.updateMemo(latest);
          _notifyListeners();
        }
      } catch (_) {}
      onError?.call(msg);
    } finally {
      _active.remove(memoId);
    }
  }

  /// 上传七牛的备忘 JSON（对齐安卓 MemoCloud.buildJson）。
  static Future<String> _buildJson(Memo m) async {
    final blocks = <Map<String, dynamic>>[];
    for (final b in m.blocks) {
      final o = <String, dynamic>{
        'type': b.type,
        'text': b.text,
      };
      if (b.isImage) {
        final url = b.key.isEmpty ? '' : await QiniuClient.publicUrl(b.key);
        o['key'] = b.key;
        o['url'] = url;
        o['thumbKey'] = b.thumbKey;
        final thumbUrl =
            b.thumbKey.isEmpty ? '' : await QiniuClient.publicUrl(b.thumbKey);
        o['thumbUrl'] = thumbUrl;
      }
      blocks.add(o);
    }

    final root = <String, dynamic>{
      'id': m.remoteId,
      'title': m.title,
      'body': m.body,
      'content': m.content,
      'done': m.done,
      'createdAt': m.createdAt,
      'updatedAt': m.updatedAt,
      'blocks': blocks,
    };
    return const JsonEncoder.withIndent('  ').convert(root);
  }
}
