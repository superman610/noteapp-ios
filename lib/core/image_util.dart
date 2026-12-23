import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// 图片压缩工具：上传时从高清图压一份小图档，浏览页先加载省流量。
/// 对齐安卓 ImageUtil：小图长边 960、画质 70；这里纯 Dart 解码缩放。
class ImageUtil {
  ImageUtil._();

  /// 把原图压成长边 [maxEdge]、画质 [quality] 的 JPEG。
  /// 原图比目标还小时不放大；解码失败返回 null，调用方按高清兜底。
  static Uint8List? makeThumb(Uint8List data, int maxEdge, int quality) {
    final decoded = img.decodeImage(data);
    if (decoded == null) return null;
    final longer = decoded.width > decoded.height ? decoded.width : decoded.height;
    img.Image target = decoded;
    if (longer > maxEdge) {
      final scale = maxEdge / longer;
      final w = (decoded.width * scale).round();
      target = img.copyResize(decoded, width: w, interpolation: img.Interpolation.linear);
    }
    return img.encodeJpg(target, quality: quality);
  }
}
