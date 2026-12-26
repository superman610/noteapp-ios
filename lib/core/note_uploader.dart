import 'dart:convert';
import 'dart:io';

import '../cloud/html_builder.dart';
import '../cloud/qiniu_client.dart';
import '../core/app_log.dart';
import '../core/image_util.dart';
import '../db/note_database.dart';
import '../models/note.dart';

/// 笔记上传编排。对齐安卓端 NoteUploader.java：
/// 先传照片，再传文字 JSON 和网页，最后回写本地状态；失败记状态 3 和错误原因。
class NoteUploader {
  NoteUploader._();

  static final Set<int> _active = {};
  static final List<void Function()> _listeners = [];

  static bool isUploading(int noteId) => _active.contains(noteId);

  /// 上传状态（开始/完成/失败）落库后，监听的页面顺手重读列表。
  static void addListener(void Function() listener) => _listeners.add(listener);
  static void removeListener(void Function() listener) => _listeners.remove(listener);
  static void _notifyListeners() {
    for (final l in List.of(_listeners)) {
      l();
    }
  }

  /// 进入 App 后自动补传还没传上去、失败或卡在“上传中”的笔记。
  static Future<void> retryPending() async {
    final all = await NoteDatabase.instance.all();
    for (final n in all) {
      if (n.status == 0 || n.status == 1 || n.status == 3) {
        upload(n.id, oldDayPath: n.oldDayPath);
      }
    }
  }

  static Future<void> upload(int noteId,
      {String oldDayPath = '',
      void Function(String message)? onProgress,
      void Function(Note note)? onDone,
      void Function(String message)? onError}) async {
    if (!_active.add(noteId)) {
      AppLog.instance.w('上传', '笔记 $noteId 已在上传中，忽略重复触发');
      onError?.call('这条笔记已经在上传中');
      return;
    }

    final db = NoteDatabase.instance;
    try {
      var n = await db.get(noteId);
      if (n == null) {
        AppLog.instance.e('上传', '上传失败：本地笔记不存在，id=$noteId');
        onError?.call('笔记不存在');
        return;
      }
      n.oldDayPath = oldDayPath;
      AppLog.instance.i('上传', '开始上传笔记：id=$noteId，标题=${n.title}');

      n.status = 1;
      n.updatedAt = DateTime.now().millisecondsSinceEpoch;
      await db.update(n);
      _notifyListeners();
      onProgress?.call('正在上传照片…');

      // 照片上传：本地文件存在的才传，编号回填到图文块。
      for (final b in n.blocks) {
        if (!b.isImage) continue;
        if (b.key.isNotEmpty) continue;
        final file = File(b.localPath);
        if (!file.existsSync()) {
          AppLog.instance.w('上传', '这张照片本地文件不存在，先跳过：${b.localPath}');
          continue;
        }
        final hdKey = QiniuClient.newPhotoKey(n);
        final bytes = await file.readAsBytes();
        final hdToken = await QiniuClient.fetchToken(hdKey);
        await QiniuClient.uploadBytes(bytes, hdKey, hdToken);
        b.key = hdKey;
        // 从高清压一份小图传上去，浏览页先看小图；小图失败不阻断高清。
        try {
          final thumb = ImageUtil.makeThumb(bytes, 960, 70);
          if (thumb != null) {
            final thumbKey = QiniuClient.thumbKeyFor(hdKey);
            final thumbToken = await QiniuClient.fetchToken(thumbKey);
            await QiniuClient.uploadBytes(thumb, thumbKey, thumbToken);
            b.thumbKey = thumbKey;
          }
        } catch (e) {
          AppLog.instance.w('上传', '小图压缩上传失败，按高清兜底：$e');
        }
      }

      n.syncPhotoLists();

      onProgress?.call('正在上传笔记文字…');
      final jsonKey = QiniuClient.noteKey(n, 'json');
      final jsonToken = await QiniuClient.fetchToken(jsonKey);
      await QiniuClient.uploadText(await _buildJson(n), jsonKey, jsonToken);

      final htmlKey = QiniuClient.noteKey(n, 'html');
      final htmlToken = await QiniuClient.fetchToken(htmlKey);
      await QiniuClient.uploadText(await HtmlBuilder.build(n), htmlKey, htmlToken);

      n.status = 2;
      n.lastError = '';
      n.updatedAt = DateTime.now().millisecondsSinceEpoch;
      await db.update(n);
      _notifyListeners();

      // 改了日期后，删掉旧日期目录里残留的 json、网页和照片。
      if (n.oldDayPath.isNotEmpty && n.oldDayPath != n.dayPath()) {
        for (final suffix in ['json', 'html']) {
          final oldKey = 'notes/${n.oldDayPath}/${n.remoteId}.$suffix';
          try {
            await QiniuClient.deleteObject(oldKey);
          } catch (e) {
            AppLog.instance.w('上传', '删除旧目录残留失败：$oldKey，原因：$e');
          }
        }
        for (final b in n.blocks) {
          if (!b.isImage) continue;
          for (final oldPhoto in [b.key, b.thumbKey]) {
            if (oldPhoto.isEmpty) continue;
            if (oldPhoto.contains('/${n.oldDayPath}/')) {
              try {
                await QiniuClient.deleteObject(oldPhoto);
              } catch (_) {}
            }
          }
        }
      }

      AppLog.instance.i('上传', '笔记上传完成：id=$noteId，remoteId=${n.remoteId}');
      onDone?.call(n);
    } catch (e) {
      AppLog.instance.e('上传', '笔记上传失败：id=$noteId', e);
      final msg = e.toString().isEmpty ? '上传失败' : e.toString();
      try {
        final latest = await db.get(noteId);
        if (latest != null) {
          latest.status = 3;
          latest.lastError = msg;
          latest.updatedAt = DateTime.now().millisecondsSinceEpoch;
          await db.update(latest);
          _notifyListeners();
        }
      } catch (_) {}
      onError?.call(msg);
    } finally {
      _active.remove(noteId);
    }
  }

  /// 上传七牛的笔记 JSON（对齐安卓 buildJson）。
  static Future<String> _buildJson(Note n) async {
    final blocks = <Map<String, dynamic>>[];
    final photos = <String>[];
    for (final b in n.blocks) {
      final o = <String, dynamic>{
        'type': b.type,
        'text': b.text,
      };
      if (b.isImage) {
        final hdUrl = b.key.isEmpty ? '' : await QiniuClient.publicUrl(b.key);
        o['key'] = b.key;
        o['url'] = hdUrl;
        o['thumbKey'] = b.thumbKey;
        final thumbUrl =
            b.thumbKey.isEmpty ? '' : await QiniuClient.publicUrl(b.thumbKey);
        o['thumbUrl'] = thumbUrl;
        if (hdUrl.isNotEmpty) photos.add(hdUrl);
      }
      blocks.add(o);
    }

    final root = <String, dynamic>{
      'id': n.remoteId,
      'title': n.title,
      'location': n.location,
      'type': n.type,
      'eventTime': n.eventTime,
      'dateText': n.dateText(),
      'body': n.body,
      'starred': n.starred,
      'createdAt': n.createdAt,
      'updatedAt': n.updatedAt,
      'people': n.people,
      'blocks': blocks,
      'photos': photos,
      'htmlUrl': await QiniuClient.versionedUrl(n, QiniuClient.noteKey(n, 'html')),
      'jsonUrl': await QiniuClient.versionedUrl(n, QiniuClient.noteKey(n, 'json')),
    };
    return const JsonEncoder.withIndent('  ').convert(root);
  }
}
