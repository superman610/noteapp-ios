import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:noteapp/core/image_util.dart';

void main() {
  test('makeThumb 把长边压到 960 并输出 JPEG 字节', () {
    final src = img.Image(width: 2000, height: 1200);
    img.fill(src, color: img.ColorRgb8(200, 120, 60));
    final bytes = img.encodeJpg(src, quality: 85);

    final thumb = ImageUtil.makeThumb(bytes, 960, 70);

    expect(thumb, isNotNull);
    expect(thumb!.isNotEmpty, isTrue);
    final decoded = img.decodeImage(thumb);
    expect(decoded, isNotNull);
    final longer = decoded!.width > decoded.height ? decoded.width : decoded.height;
    expect(longer, lessThanOrEqualTo(960));
  });

  test('解码失败返回 null，不抛错', () {
    expect(ImageUtil.makeThumb(Uint8List.fromList([1, 2, 3, 4]), 960, 70), isNull);
  });
}
