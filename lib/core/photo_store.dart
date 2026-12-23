import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

/// 选来的照片先落到应用永久目录，避免选图工具给的临时路径被系统清理后照片丢失。
/// 和云端下载缓存用的是同一个 photos 文件夹。
class PhotoStore {
  PhotoStore._();

  static Directory? _dir;

  static Future<Directory> _photoDir() async {
    if (_dir != null) return _dir!;
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'photos'));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    _dir = dir;
    return dir;
  }

  /// 把选来的临时图片复制到永久目录，返回永久路径；复制失败时退回原来的临时路径。
  static Future<String> persistPicked(XFile picked) async {
    try {
      final dir = await _photoDir();
      final dot = picked.name.lastIndexOf('.');
      final ext = dot >= 0 ? picked.name.substring(dot) : '.jpg';
      final name = 'photo_${const Uuid().v4()}$ext';
      final out = File(p.join(dir.path, name));
      await out.writeAsBytes(await picked.readAsBytes(), flush: true);
      return out.path;
    } catch (_) {
      return picked.path;
    }
  }
}
