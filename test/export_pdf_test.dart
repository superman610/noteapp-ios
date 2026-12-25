import 'package:flutter_test/flutter_test.dart';
import 'package:noteapp/core/export_helper.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'dart:io';
import 'dart:ui' show Size;

void main() {
  test('分段点避开照片：不把单张照片切开', () {
    const srcH = 1600.0;
    const pageH = 770.0;
    const images = [ImageSpan(400, 900), ImageSpan(1100, 1400)];

    final breaks = ExportHelper.computeBreaks(srcH, pageH, images);

    // 每个分界都不能落在照片的开区间里（贴上边或下边不算切进）。
    for (final b in breaks) {
      for (final s in images) {
        expect(s.top < b && b < s.bottom, isFalse,
            reason: '分界 $b 落在照片 ${s.top}-${s.bottom} 内');
      }
    }
    // 末段必须收在整图底部。
    expect(breaks.last, srcH);
    // 每段高度不超过一页。
    var prev = 0.0;
    for (final b in breaks) {
      expect(b - prev, lessThanOrEqualTo(pageH + 0.5));
      prev = b;
    }
  });

  test('没有照片时按一页高度等分分段', () {
    const srcH = 1600.0;
    const pageH = 770.0;
    final breaks = ExportHelper.computeBreaks(srcH, pageH, const []);
    expect(breaks.last, srcH);
    var prev = 0.0;
    for (final b in breaks) {
      expect(b - prev, lessThanOrEqualTo(pageH + 0.5));
      prev = b;
    }
  });

  test('超高内容页数要向上取整，不能截断少分页', () {
    const fmt = PdfPageFormat.a4;
    const margin = 36.0;
    final availW = fmt.width - margin * 2;
    final availH = fmt.height - margin * 2;

    // 贴近真机：整列宽 393、高 1066（标题+信息行+两张图）。
    const srcW = 393.0;
    const srcH = 1066.0;
    final scale = availW / srcW;
    final scaledH = srcH * scale;
    final ratio = scaledH / availH;

    // 现状用 toInt 截断：1.84 算成 1 页，单片缩后超高被上下裁掉。
    final floorPages = ratio.clamp(1, 100).toInt();
    // 应向上取整：拆成 2 页，每页放得下。
    final ceilPages = ratio.ceil().clamp(1, 100);

    expect(floorPages, 1);
    expect(ceilPages, 2);

    final pieceH = srcH / ceilPages;
    final pieceScaledH = pieceH * scale;
    expect(pieceScaledH, lessThanOrEqualTo(availH));
  });

  test('长图按 A4 切段后能生成多页 PDF 字节', () async {
    final src = img.Image(width: 200, height: 1600);
    img.fill(src, color: img.ColorRgb8(30, 120, 200));

    const fmt = PdfPageFormat.a4;
    const margin = 36.0;
    final availW = fmt.width - margin * 2;
    final availH = fmt.height - margin * 2;
    final scale = availW / src.width;
    final scaledH = src.height * scale;
    final pageCount = (scaledH / availH).clamp(1, 100).toInt();
    expect(pageCount, greaterThan(1));

    final doc = pw.Document();
    final srcPageH = src.height / pageCount;
    for (var i = 0; i < pageCount; i++) {
      final y0 = (i * srcPageH).round();
      final h = i == pageCount - 1 ? src.height - y0 : srcPageH.round();
      final piece = img.copyCrop(src, x: 0, y: y0, width: src.width, height: h);
      final bytes = img.encodeJpg(piece, quality: 90);
      doc.addPage(
        pw.Page(
          pageFormat: fmt,
          margin: const pw.EdgeInsets.all(margin),
          build: (ctx) => pw.Center(
            child: pw.Image(
              pw.MemoryImage(bytes),
              width: availW,
              fit: pw.BoxFit.fitWidth,
            ),
          ),
        ),
      );
    }

    final out = await doc.save();
    expect(out.isNotEmpty, isTrue);
  });

  test('流式分页：图片整块进页，放不下的文字翻到下一页，不切开图', () {
    final tmp = File('${Directory.systemTemp.path}/pdf_block.jpg')
      ..writeAsBytesSync([1, 2, 3]);
    const availW = 523.0;
    const availH = 770.0;
    const offW = 361.0;

    // 1080x1440 的图，PDF 里约 697 高，占掉第一页大半。
    final imgBlock = PdfBlock.image(tmp, const Size(1080, 1440), null);
    // 一段文字，离屏高 200，PDF 里约 290 高，第一页剩余放不下。
    final textBlock = PdfBlock.text(null);
    textBlock.logicalH = 200;

    final pages = ExportHelper.paginateBlocks(
        [imgBlock, textBlock], availW, availH, offW);

    expect(pages.length, 2);
    // 第一页只有这张图，图没有被拆到两页。
    expect(pages[0].length, 1);
    expect(pages[0].first.block.isImage, isTrue);
    // 文字整块在第二页。
    expect(pages[1].length, 1);
    expect(pages[1].first.block.isImage, isFalse);
  });

  test('流式分页：超高图片压到一页高度内，仍然整块放一页', () {
    final tmp = File('${Directory.systemTemp.path}/pdf_tall.jpg')
      ..writeAsBytesSync([1, 2, 3]);
    const availW = 523.0;
    const availH = 770.0;
    const offW = 361.0;

    // 1080x3000 超高图，未压约 1453 高，压到整页上限 750。
    final tall = PdfBlock.image(tmp, const Size(1080, 3000), null);
    final pages = ExportHelper.paginateBlocks([tall], availW, availH, offW);

    expect(pages.length, 1);
    expect(pages[0].first.block.isImage, isTrue);
    expect(pages[0].first.imgH, lessThanOrEqualTo(availH - 30));
    // 宽高按原图真实比例等比，超高图被限高后横向不拉宽变形。
    final placed = pages[0].first;
    final pH = placed.imgH!;
    expect(placed.imgW, closeTo(pH * 1080 / 3000, 1));
    expect(placed.imgW, lessThan(availW));
  });

  test('流式分页：文字占少半页时，图缩到剩余空间和文字同页', () {
    final tmp = File('${Directory.systemTemp.path}/pdf_share.jpg')
      ..writeAsBytesSync([1, 2, 3]);
    const availW = 523.0;
    const availH = 770.0;
    const offW = 361.0;

    // 短文字，PDF 里约 116 高，剩余还有大半页。
    final textBlock = PdfBlock.text(null);
    textBlock.logicalH = 80;
    // 1080x1440 的图自然高约 697，比剩余空间大，缩到剩余高度同页。
    final imgBlock = PdfBlock.image(tmp, const Size(1080, 1440), null);

    final pages = ExportHelper.paginateBlocks(
        [textBlock, imgBlock], availW, availH, offW);

    expect(pages.length, 1);
    expect(pages[0].length, 2);
    final placedImg = pages[0].last;
    expect(placedImg.block.isImage, isTrue);
    expect(placedImg.imgH, lessThan(697));
    // 高度被压缩时，宽度也按比例一起缩，不会铺满整宽留白。
    expect(placedImg.imgW, lessThan(availW));
  });

  test('流式分页：剩余不足 150pt 时，图整块翻到下一页', () {
    final tmp = File('${Directory.systemTemp.path}/pdf_flip.jpg')
      ..writeAsBytesSync([1, 2, 3]);
    const availW = 523.0;
    const availH = 770.0;
    const offW = 361.0;

    // 长文字，PDF 里约 638 高，剩余不到 150pt，图翻到下一页。
    final textBlock = PdfBlock.text(null);
    textBlock.logicalH = 440;
    final imgBlock = PdfBlock.image(tmp, const Size(1080, 1440), null);

    final pages = ExportHelper.paginateBlocks(
        [textBlock, imgBlock], availW, availH, offW);

    expect(pages.length, 2);
    expect(pages[0].first.block.isImage, isFalse);
    expect(pages[1].first.block.isImage, isTrue);
  });
}
