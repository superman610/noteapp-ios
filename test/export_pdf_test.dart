import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

void main() {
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
