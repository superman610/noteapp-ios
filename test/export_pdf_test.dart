import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

void main() {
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
}
