import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../cloud/qiniu_client.dart';
import '../core/photo_cache.dart';
import '../models/block.dart';
import '../models/memo.dart';
import '../models/note.dart';
import '../ui/common.dart';
import '../ui/export_render_page.dart';

/// 导出长图 / PDF：把笔记或备忘整段内容先在隔离图层里排好，整页截成一张图，
/// 文字由 Flutter 引擎用系统字体渲染，不另外嵌字体；图片取高清本地文件。
class ExportHelper {
  ExportHelper._();

  static const Color _kTitle = Color(0xFF1F2329);
  static const Color _kMeta = Color(0xFF646A73);
  static const Color _kBody = Color(0xFF1F2329);

  /// 导出前核对一遍云端这份记录：本地若是只剩照片的残缺壳，就用云端最新的
  /// 标题、正文、人员补全，避免导出的长图/PDF 里只剩照片。拉不到就照旧用本地记录。
  static Future<Note> resolveWithCloud(Note n) async {
    if (n.remoteId.trim().isEmpty) return n;
    final raw = await QiniuClient.fetchNoteJson(n);
    if (raw == null) return n;
    Note remote;
    try {
      remote = Note.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return n;
    }
    final remoteHasText = remote.title.trim().isNotEmpty ||
        remote.blocks.any((b) => !b.isImage && b.text.trim().isNotEmpty) ||
        remote.body.trim().isNotEmpty;
    if (!remoteHasText) return n;

    // 图片本地路径留在本机，按云端编号保留，别把手机上的原图路径清掉。
    final localPathByKey = <String, String>{};
    for (final b in n.blocks) {
      if (b.key.isNotEmpty) localPathByKey[b.key] = b.localPath;
    }
    for (final rb in remote.blocks) {
      if (rb.isImage && localPathByKey.containsKey(rb.key)) {
        rb.localPath = localPathByKey[rb.key]!;
      }
    }
    remote.id = n.id;
    remote.status = n.status;
    return remote;
  }

  /// 把图文块里还在的图片都取到本地，记下原始宽高，供离屏排版定尺寸。
  static Future<Map<Block, File>> _prepareImages(List<Block> blocks) async {
    final out = <Block, File>{};
    for (final b in blocks) {
      if (!b.isImage) continue;
      final f = await PhotoCache.ensureLocal(b, forceHd: true);
      if (f == null) continue;
      out[b] = f;
    }
    return out;
  }

  static Future<Map<Block, Size>> _imageSizes(Map<Block, File> imgs) async {
    final out = <Block, Size>{};
    for (final entry in imgs.entries) {
      out[entry.key] = await _imageSize(entry.value);
    }
    return out;
  }

  static String _fmtTime(int ms) {
    if (ms <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}.${two(d.month)}.${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
  }

  static Future<Size> _imageSize(File f) async {
    final bytes = await f.readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final im = frame.image;
    return Size(im.width.toDouble(), im.height.toDouble());
  }

  static Widget _imageBlock(Block b, File f, Size size, double contentWidth) {
    final ratio = size.height / (size.width == 0 ? 1 : size.width);
    var h = contentWidth * ratio;
    // 单张图太高就压到一屏内，对齐安卓 1400 的上限。
    const maxH = 1400 / 3;
    if (h > maxH) h = maxH;
    final caption = b.text.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.file(f,
              width: contentWidth, height: h, fit: BoxFit.fitWidth),
        ),
        if (caption.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(caption,
                style: const TextStyle(fontSize: 12, color: _kMeta, height: 1.4)),
          ),
        const SizedBox(height: 16),
      ],
    );
  }

  static Widget _noteBody(Note n, Map<Block, File> imgs,
      Map<Block, Size> sizes, double contentWidth) {
    final children = <Widget>[
      Text(
        n.title.trim().isEmpty ? '（无标题）' : n.title,
        style: const TextStyle(
            fontSize: 20, fontWeight: FontWeight.w700, color: _kTitle, height: 1.3),
      ),
      const SizedBox(height: 10),
      Text(metaLine(n),
          style: const TextStyle(fontSize: 13, color: _kMeta, height: 1.4)),
      const SizedBox(height: 18),
    ];

    var hasText = false;
    for (final b in n.blocks) {
      if (b.isImage) {
        final f = imgs[b];
        final size = sizes[b];
        if (f == null || size == null) continue;
        children.add(_imageBlock(b, f, size, contentWidth));
      } else {
        final t = b.text.trim();
        if (t.isEmpty) continue;
        hasText = true;
        children.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(t,
              style: const TextStyle(fontSize: 15, color: _kBody, height: 1.55)),
        ));
      }
    }
    if (!hasText && n.body.trim().isNotEmpty) {
      children.add(Text(n.body.trim(),
          style: const TextStyle(fontSize: 15, color: _kBody, height: 1.55)));
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
    );
  }

  static Widget _memoBody(Memo m, Map<Block, File> imgs,
      Map<Block, Size> sizes, double contentWidth) {
    final children = <Widget>[];
    final title = m.title.trim();
    if (title.isNotEmpty) {
      children.add(Text(title,
          style: const TextStyle(
              fontSize: 20, fontWeight: FontWeight.w700, color: _kTitle, height: 1.3)));
      children.add(const SizedBox(height: 10));
      final meta = _fmtTime(m.createdAt);
      if (meta.isNotEmpty) {
        children.add(Text(meta,
            style: const TextStyle(fontSize: 13, color: _kMeta, height: 1.4)));
        children.add(const SizedBox(height: 16));
      }
    }

    for (final b in m.blocks) {
      if (b.isImage) {
        final f = imgs[b];
        final size = sizes[b];
        if (f == null || size == null) continue;
        children.add(_imageBlock(b, f, size, contentWidth));
      } else {
        final t = b.text.trim();
        if (t.isEmpty) continue;
        children.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(t,
              style: const TextStyle(fontSize: 15, color: _kBody, height: 1.55)),
        ));
      }
    }
    if (m.blocks.isEmpty && m.body.trim().isNotEmpty) {
      children.add(Text(m.body.trim(),
          style: const TextStyle(fontSize: 15, color: _kBody, height: 1.55)));
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
    );
  }

  static Future<Uint8List?> _renderPng(
      BuildContext context, Widget Function(double) builder) {
    final width = MediaQuery.sizeOf(context).width - 32;
    return Navigator.of(context).push<Uint8List>(MaterialPageRoute(
      builder: (_) => ExportRenderPage(builder: (_) => builder(width)),
    ));
  }

  static Future<File> _saveJpeg(Uint8List png, String name) async {
    final decoded = img.decodeImage(png);
    if (decoded == null) throw Exception('图片解码失败');
    final bytes = img.encodeJpg(decoded, quality: 92);
    final tmp = await getTemporaryDirectory();
    final file = File(p.join(tmp.path, '$name.jpg'));
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  /// 导出一条笔记的长图 JPEG。
  static Future<File> exportNoteLongImage(BuildContext context, Note n) async {
    n = await resolveWithCloud(n);
    final imgs = await _prepareImages(n.blocks);
    final sizes = await _imageSizes(imgs);
    final png = await _renderPng(context, (w) => _noteBody(n, imgs, sizes, w));
    if (png == null) throw Exception('生成长图失败');
    return _saveJpeg(png, 'note_${n.remoteId.isEmpty ? n.id : n.remoteId}');
  }

  /// 导出一条备忘的长图 JPEG。
  static Future<File> exportMemoLongImage(BuildContext context, Memo m) async {
    final imgs = await _prepareImages(m.blocks);
    final sizes = await _imageSizes(imgs);
    final png = await _renderPng(context, (w) => _memoBody(m, imgs, sizes, w));
    if (png == null) throw Exception('生成长图失败');
    return _saveJpeg(png, 'memo_${m.remoteId.isEmpty ? m.id : m.remoteId}');
  }

  /// 把整张大图按 A4 纵向切成若干页，每页一张图放进 PDF；PDF 里全是图片，
  /// 不另嵌中文字体，避免中文乱码。
  static Future<File> _savePdf(Uint8List png, String name) async {
    final src = img.decodeImage(png);
    if (src == null) throw Exception('图片解码失败');
    final doc = pw.Document();
    const fmt = PdfPageFormat.a4;
    const margin = 36.0;
    final availW = fmt.width - margin * 2;
    final availH = fmt.height - margin * 2;
    final scale = availW / src.width;
    final scaledH = src.height * scale;
    // 页数必须向上取整：截断少分页时，单片缩后超高，PDF 页会把上下两端裁掉，
    // 顶部标题、信息行和正文就只剩中间照片。
    final pageCount = (scaledH / availH).ceil().clamp(1, 100);
    final srcPageH = src.height / pageCount;

    for (var i = 0; i < pageCount; i++) {
      final y0 = (i * srcPageH).round();
      final h = (i == pageCount - 1) ? src.height - y0 : srcPageH.round();
      final piece = img.copyCrop(src, x: 0, y: y0, width: src.width, height: h);
      final pieceBytes = img.encodeJpg(piece, quality: 90);
      doc.addPage(
        pw.Page(
          pageFormat: fmt,
          margin: const pw.EdgeInsets.all(margin),
          build: (ctx) => pw.Center(
            child: pw.Image(
              pw.MemoryImage(pieceBytes),
              width: availW,
              fit: pw.BoxFit.fitWidth,
            ),
          ),
        ),
      );
    }
    final bytes = await doc.save();
    final tmp = await getTemporaryDirectory();
    final file = File(p.join(tmp.path, '$name.pdf'));
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  /// 导出一条笔记的 PDF。
  static Future<File> exportNotePdf(BuildContext context, Note n) async {
    n = await resolveWithCloud(n);
    final imgs = await _prepareImages(n.blocks);
    final sizes = await _imageSizes(imgs);
    final png = await _renderPng(context, (w) => _noteBody(n, imgs, sizes, w));
    if (png == null) throw Exception('生成 PDF 失败');
    return _savePdf(png, 'note_${n.remoteId.isEmpty ? n.id : n.remoteId}');
  }

  /// 导出一条备忘的 PDF。
  static Future<File> exportMemoPdf(BuildContext context, Memo m) async {
    final imgs = await _prepareImages(m.blocks);
    final sizes = await _imageSizes(imgs);
    final png = await _renderPng(context, (w) => _memoBody(m, imgs, sizes, w));
    if (png == null) throw Exception('生成 PDF 失败');
    return _savePdf(png, 'memo_${m.remoteId.isEmpty ? m.id : m.remoteId}');
  }
}
