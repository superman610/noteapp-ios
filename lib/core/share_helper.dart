import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../cloud/html_builder.dart';
import '../cloud/qiniu_client.dart';
import '../models/memo.dart';
import '../models/note.dart';

/// 系统分享：纯文字、合并网页链接、本地照片。
class ShareHelper {
  ShareHelper._();

  /// 跑一段耗时任务期间，弹一个带转圈和"取消"的遮罩提示。
  /// 完成返回结果；用户点取消或按返回键时返回 null，后台任务跑完直接丢弃、不再分享。
  static Future<T?> withLoading<T>(
      BuildContext context, String text, Future<T> Function() action) async {
    BuildContext? dialogCtx;
    final cancel = Completer<void>();
    bool cancelled = false;

    void closeDialog() {
      if (dialogCtx != null && Navigator.of(dialogCtx!).canPop()) {
        Navigator.of(dialogCtx!).pop();
      }
    }

    void onCancel() {
      if (cancelled) return;
      cancelled = true;
      closeDialog();
      if (!cancel.isCompleted) cancel.complete();
    }

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black54,
      builder: (ctx) {
        dialogCtx = ctx;
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, result) {
            if (!didPop) onCancel();
          },
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 22),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                  Text(text, style: const TextStyle(fontSize: 15)),
                  const SizedBox(height: 12),
                  TextButton(onPressed: onCancel, child: const Text('取消')),
                ],
              ),
            ),
          ),
        );
      },
    );

    // 后台任务的错误先接住记下来，取消后不会冒出未捕获的崩溃。
    Object? taskError;
    final task = action().then<Object?>((v) => v, onError: (e) {
      taskError = e;
      return null;
    });
    final done = await Future.any([task, cancel.future]);
    if (cancelled) return null;
    closeDialog();
    if (taskError != null) throw taskError!;
    return done as T;
  }

  static Future<void> shareText(String text, {String? subject}) async {
    await Share.share(text, subject: subject);
  }

  /// 分享单个导出的文件（长图 JPEG、PDF 等）。
  static Future<void> shareFile(File file, {String? subject}) async {
    await Share.shareXFiles([XFile(file.path)], subject: subject);
  }

  /// 多条笔记拼成纯文字分享。
  static String composeText(List<Note> notes) {
    final sb = StringBuffer();
    for (var i = 0; i < notes.length; i++) {
      final n = notes[i];
      if (sb.length > 0) sb.write('\n\n');
      sb.write('【${i + 1}】${n.title}');
      final meta = n.type;
      sb.write('\n$meta · ${n.dateText()}');
      if (n.location.trim().isNotEmpty) sb.write(' · ${n.location.trim()}');
      final people = n.peopleText();
      if (people.isNotEmpty) sb.write(' · 人员：$people');
      for (final b in n.blocks) {
        if (b.isImage) continue;
        final t = b.text.trim();
        if (t.isNotEmpty) sb.write('\n$t');
      }
      if (n.blocks.every((b) => b.isImage) && n.body.trim().isNotEmpty) {
        sb.write('\n${n.body.trim()}');
      }
    }
    return sb.toString();
  }

  /// 多条合并成一个网页上传七牛，返回可分享的网页链接。
  static Future<String> uploadMergeHtml(List<Note> notes) async {
    if (notes.isEmpty) throw Exception('没有可分享的笔记');
    final html = await HtmlBuilder.buildMerge(notes);
    final key = QiniuClient.mergeKey();
    final token = await QiniuClient.fetchToken(key);
    await QiniuClient.uploadText(html, key, token);
    return QiniuClient.publicUrl(key);
  }

  /// 收集本地还在的照片文件，交给系统分享。
  static Future<int> shareLocalPhotos(List<Note> notes) async {
    final files = <XFile>[];
    final seen = <String>{};
    for (final n in notes) {
      for (final b in n.blocks) {
        if (!b.isImage) continue;
        final path = b.localPath;
        if (path.isEmpty || seen.contains(path)) continue;
        final file = File(path);
        if (!file.existsSync()) continue;
        seen.add(path);
        files.add(XFile(path));
      }
    }
    if (files.isEmpty) throw Exception('没有可分享的本地照片');
    await Share.shareXFiles(files, subject: '工作笔记照片');
    return files.length;
  }

  /// 一条备忘的纯文字内容。
  static String composeMemoText(Memo m) {
    final sb = StringBuffer();
    if (m.title.trim().isNotEmpty) sb.write(m.title.trim());
    for (final b in m.blocks) {
      if (b.isImage) continue;
      final t = b.text.trim();
      if (t.isEmpty) continue;
      if (sb.length > 0) sb.write('\n');
      sb.write(t);
    }
    if (sb.isEmpty) sb.write(m.body.trim().isEmpty ? m.content.trim() : m.body.trim());
    return sb.toString();
  }

  /// 一条备忘生成网页上传七牛，返回可分享的网页链接。
  static Future<String> uploadMemoHtml(Memo m) async {
    final html = await HtmlBuilder.buildMemo(m);
    final key = QiniuClient.memoHtmlKey(m);
    final token = await QiniuClient.fetchToken(key);
    await QiniuClient.uploadText(html, key, token);
    return QiniuClient.publicUrl(key);
  }

  /// 收集一条备忘本地还在的照片，交给系统分享。
  static Future<int> shareMemoPhotos(Memo m) async {
    final files = <XFile>[];
    for (final b in m.blocks) {
      if (!b.isImage) continue;
      final path = b.localPath;
      if (path.isEmpty) continue;
      final file = File(path);
      if (!file.existsSync()) continue;
      files.add(XFile(path));
    }
    if (files.isEmpty) throw Exception('没有可分享的本地照片');
    await Share.shareXFiles(files, subject: '备忘照片');
    return files.length;
  }
}
