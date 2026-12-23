import 'dart:io';

import 'package:share_plus/share_plus.dart';

import '../cloud/html_builder.dart';
import '../cloud/qiniu_client.dart';
import '../models/note.dart';

/// 系统分享：纯文字、合并网页链接、本地照片。
class ShareHelper {
  ShareHelper._();

  static Future<void> shareText(String text, {String? subject}) async {
    await Share.share(text, subject: subject);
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
}
