import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../cloud/qiniu_client.dart';
import '../core/app_log.dart';
import '../models/block.dart';

/// 云端照片本地缓存：云端照片先下载到本机文档目录的 photos 文件夹，
/// 再读本地文件显示，避免每次直连公开网址；和安卓端 ensurePhotoLocal 对齐。
/// 浏览页先取小图档，点开查看器时再补高清。
class PhotoCache {
  PhotoCache._();

  static Directory? _dir;

  static Future<Directory> _photoDir() async {
    if (_dir != null) return _dir!;
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'photos'));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    _dir = dir;
    return dir;
  }

  static String _safeName(String key) =>
      key.replaceAll('/', '_').replaceAll(':', '_').replaceAll('?', '_');

  /// 本地已有文件直接用；没有就按云端编号下载到缓存目录，回填到块的本地路径。
  /// [forceHd] 为 true 时跳过小图档，直接下高清（查看器看原图用）。
  static Future<File?> ensureLocal(Block b, {bool forceHd = false}) async {
    if (b.localPath.isNotEmpty) {
      final f = File(b.localPath);
      if (f.existsSync()) return f;
    }
    if (!forceHd && b.thumbKey.isNotEmpty) {
      final thumb = await _ensureThumb(b);
      if (thumb != null) return thumb;
    }
    return _ensureHd(b);
  }

  /// 下载小图档到缓存，回填小图本地路径。
  static Future<File?> _ensureThumb(Block b) async {
    if (b.thumbLocal.isNotEmpty) {
      final f = File(b.thumbLocal);
      if (f.existsSync()) return f;
    }
    if (b.thumbKey.isEmpty) return null;
    try {
      final dir = await _photoDir();
      final out = File(p.join(dir.path, 'thumb_${_safeName(b.thumbKey)}.jpg'));
      if (out.existsSync()) {
        b.thumbLocal = out.path;
        return out;
      }
      final url = await QiniuClient.publicUrl(b.thumbKey);
      final resp = await http.get(Uri.parse(url));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        AppLog.instance.w('照片缓存', '小图下载失败 HTTP ${resp.statusCode}：$b.thumbKey');
        return null;
      }
      await out.writeAsBytes(resp.bodyBytes, flush: true);
      b.thumbLocal = out.path;
      return out;
    } catch (e) {
      AppLog.instance.w('照片缓存', '小图下载出错：$b.thumbKey，原因：$e');
      return null;
    }
  }

  /// 下载高清到缓存，回填高清本地路径。
  static Future<File?> _ensureHd(Block b) async {
    if (b.key.isEmpty) return null;
    try {
      final dir = await _photoDir();
      final out = File(p.join(dir.path, '${_safeName(b.key)}.jpg'));
      if (out.existsSync()) {
        b.localPath = out.path;
        return out;
      }
      final url = await QiniuClient.publicUrl(b.key);
      final resp = await http.get(Uri.parse(url));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        AppLog.instance.w('照片缓存', '下载照片失败 HTTP ${resp.statusCode}：$b.key');
        return null;
      }
      await out.writeAsBytes(resp.bodyBytes, flush: true);
      b.localPath = out.path;
      return out;
    } catch (e) {
      AppLog.instance.w('照片缓存', '照片下载出错：$b.key，原因：$e');
      return null;
    }
  }

  /// 只返回缓存里已有的本地文件，不触发下载。
  static Future<File?> existingLocal(Block b) async {
    if (b.localPath.isNotEmpty) {
      final f = File(b.localPath);
      if (f.existsSync()) return f;
    }
    if (b.thumbLocal.isNotEmpty) {
      final f = File(b.thumbLocal);
      if (f.existsSync()) return f;
    }
    if (b.key.isEmpty) return null;
    final dir = await _photoDir();
    final out = File(p.join(dir.path, '${_safeName(b.key)}.jpg'));
    if (out.existsSync()) {
      b.localPath = out.path;
      return out;
    }
    return null;
  }
}
