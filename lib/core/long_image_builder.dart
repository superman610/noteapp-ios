import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/block.dart';

/// 一块内容：要么一段文字，要么一张照片（可带图注）。
class _Item {
  TextPainter? text;
  ui.Image? image;
  double imgW = 0;
  double imgH = 0;
  TextPainter? caption;
  double height = 0;
}

/// 长图逐块拼接：对齐安卓 ShareUtil.makeLongImage 的做法——先把文字和照片
/// 逐块量好高度，建一张纯白底大图，用 Canvas 一块一块画上去。不再走
/// RepaintBoundary 整页离屏截图（真机上离屏透明背景存 JPEG 会填成黑底）。
class LongImageBuilder {
  LongImageBuilder._();

  static const Color _kTitle = Color(0xFF1F2329);
  static const Color _kMeta = Color(0xFF646A73);
  static const Color _kBody = Color(0xFF1F2329);

  // 画布尺寸与边距，和安卓一致：宽 1080，左右上下留白 48。
  static const double _canvasW = 1080.0;
  static const double _pad = 48.0;
  static const double _contentW = _canvasW - _pad * 2;
  static const double _maxImgH = 1400.0;

  static TextPainter _makeText(String text, TextStyle style) {
    return TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.left,
    )..layout(maxWidth: _contentW);
  }

  static Future<ui.Image> _decode(File f) async {
    final bytes = await f.readAsBytes();
    final completer = Completer<ui.Image>();
    ui.decodeImageFromList(bytes, (result) {
      completer.complete(result);
    });
    return completer.future;
  }

  /// 组装一条笔记/备忘的长图。[blocks] 图文块，[fallbackBody] 没有图文块文字时兜底正文。
  static Future<File> build({
    required String title,
    required String meta,
    required List<Block> blocks,
    required String fallbackBody,
    required Map<Block, File> imgs,
    required Map<Block, Size> sizes,
    required String name,
  }) async {
    final items = <_Item>[];
    var hasBlockText = false;

    for (final b in blocks) {
      if (b.isImage) {
        final f = imgs[b];
        final size = sizes[b];
        if (f == null || size == null) continue;
        final item = _Item();
        final decoded = await _decode(f);
        item.image = decoded;
        final ratio = size.height / (size.width == 0 ? 1 : size.width);
        var imgH = _contentW * ratio;
        if (imgH > _maxImgH) {
          imgH = _maxImgH;
        }
        item.imgH = imgH;
        item.imgW = imgH / ratio;
        var h = imgH;
        final caption = b.text.trim();
        if (caption.isNotEmpty) {
          item.caption = _makeText(
            caption,
            const TextStyle(fontSize: 22, color: _kMeta, height: 1.45),
          );
          h += 8 + item.caption!.height;
        }
        h += 24;
        item.height = h;
        items.add(item);
      } else {
        final t = b.text.trim();
        if (t.isEmpty) continue;
        hasBlockText = true;
        final item = _Item();
        item.text = _makeText(
          t,
          const TextStyle(fontSize: 26, color: _kBody, height: 1.55),
        );
        item.height = item.text!.height + 18;
        items.add(item);
      }
    }

    if (!hasBlockText && fallbackBody.trim().isNotEmpty) {
      final item = _Item();
      item.text = _makeText(
        fallbackBody.trim(),
        const TextStyle(fontSize: 26, color: _kBody, height: 1.55),
      );
      item.height = item.text!.height + 18;
      items.add(item);
    }

    // 标题、信息行。
    final titleTp = _makeText(
      title.trim().isEmpty ? '（无标题）' : title.trim(),
      const TextStyle(
          fontSize: 34,
          fontWeight: FontWeight.w700,
          color: _kTitle,
          height: 1.25),
    );
    final metaTp = meta.trim().isEmpty
        ? null
        : _makeText(meta.trim(),
            const TextStyle(fontSize: 22, color: _kMeta, height: 1.3));

    var contentH = 0.0;
    for (final it in items) {
      contentH += it.height;
    }
    final totalH = _pad +
        titleTp.height +
        20 +
        (metaTp?.height ?? 0) +
        (metaTp != null ? 28 : 0) +
        contentH +
        _pad;

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    // 直接铺不透明白底，避免透明区域存 JPEG 被填成黑。
    canvas.drawColor(Colors.white, BlendMode.srcOver);

    var y = _pad;
    titleTp.paint(canvas, const Offset(_pad, _pad));
    y += titleTp.height + 20;
    if (metaTp != null) {
      metaTp.paint(canvas, Offset(_pad, y));
      y += metaTp.height + 28;
    }

    for (final it in items) {
      if (it.text != null) {
        it.text!.paint(canvas, Offset(_pad, y));
        y += it.height;
      } else if (it.image != null) {
        final src = Rect.fromLTWH(0, 0, it.image!.width.toDouble(),
            it.image!.height.toDouble());
        final dst = Rect.fromLTWH(_pad, y, it.imgW, it.imgH);
        canvas.drawImageRect(it.image!, src, dst, Paint());
        y += it.imgH;
        if (it.caption != null) {
          y += 8;
          it.caption!.paint(canvas, Offset(_pad, y));
          y += it.caption!.height;
        }
        y += 24;
      }
    }

    final picture = recorder.endRecording();
    final image = await picture.toImage(_canvasW.toInt(), totalH.ceil());
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw Exception('长图生成失败');

    final decoded = img.decodeImage(data.buffer.asUint8List());
    if (decoded == null) throw Exception('长图解码失败');
    final bytes = img.encodeJpg(decoded, quality: 92);

    final tmp = await getTemporaryDirectory();
    final file = File(p.join(tmp.path, '$name.jpg'));
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }
}
