import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../cloud/qiniu_client.dart';
import '../core/app_log.dart';
import '../core/photo_cache.dart';
import '../models/block.dart';
import '../models/memo.dart';
import '../models/note.dart';
import '../ui/common.dart';
import '../ui/export_render_page.dart';

/// 一张照片在整张大图里的纵向区间（截图像素坐标），用于分段时避开照片。
class ImageSpan {
  final double top;
  final double bottom;
  const ImageSpan(this.top, this.bottom);
}

/// 导出 PDF 用的一个独立内容块。
/// 文字块离屏截成位图（绕开中文字体）；图片块直接用高清原图，整块摆放、整块翻页。
class PdfBlock {
  final bool isImage;

  /// 文字块：离屏截好的位图字节，以及位图真实高宽比（高/宽）。
  Uint8List? png;
  double logicalH;
  double? aspect;

  /// 图片块：高清原图文件、原图尺寸。
  final File? file;
  final Size? srcSize;

  /// 图片下方图注的位图、高宽比（可空）。
  Uint8List? captionPng;
  double captionLogicalH;
  double? captionAspect;

  /// 离屏里对应文字部件的定位键，截图后回填位图。
  final GlobalKey? key;
  final GlobalKey? captionKey;

  PdfBlock.text(this.key, {this.logicalH = 0, this.aspect})
      : isImage = false,
        file = null,
        srcSize = null,
        captionPng = null,
        captionLogicalH = 0,
        captionAspect = null,
        captionKey = null;

  PdfBlock.image(this.file, this.srcSize, this.captionKey,
      {this.captionLogicalH = 0, this.captionAspect})
      : isImage = true,
        png = null,
        logicalH = 0,
        aspect = null,
        captionPng = null,
        key = null;
}

/// 一块在 PDF 里的实际摆放结果。
class Placed {
  final PdfBlock block;
  final double height; // 整块高度（含图注、间距），pt
  final double? imgH; // 图片实际显示高度（可能被压到剩余空间），pt
  final double? imgW; // 图片实际显示宽度，和高度等比，pt

  Placed(this.block, this.height, this.imgH, this.imgW);
}


/// 导出长图 / PDF：把笔记或备忘整段内容先在隔离图层里排好，整页截成一张图，
/// 文字由 Flutter 引擎用系统字体渲染，不另外嵌字体；图片取高清本地文件。
class ExportHelper {
  ExportHelper._();

  static const Color _kTitle = Color(0xFF1F2329);
  static const Color _kMeta = Color(0xFF646A73);
  static const Color _kBody = Color(0xFF1F2329);

  /// 按一页能放下的原图高度，把整张大图纵向分段；分界点尽量落在照片之间的
  /// 空白处，不把单张照片横着切开。返回各页终点 y（不含起点 0，含整图高度）。
  static List<double> computeBreaks(
      double srcH, double pageH, List<ImageSpan> images) {
    final breaks = <double>[];
    var y = 0.0;
    var guard = 0;
    while (y < srcH - 0.5 && guard++ < 500) {
      var end = (y + pageH).clamp(0.0, srcH).toDouble();
      if (end >= srcH - 0.5) {
        breaks.add(srcH);
        break;
      }
      ImageSpan? hit;
      for (final s in images) {
        if (s.top < end && end < s.bottom) {
          hit = s;
          break;
        }
      }
      if (hit != null) {
        // 本页到这张图上边，内容够半页就把图整体留到下一页；不够半页就把图整体放进本页。
        if (hit.top - y >= pageH * 0.5) {
          end = hit.top;
        } else {
          end = hit.bottom;
        }
        // 图比一页还高、挪不动时，回退理想高度，避免卡住不分页。
        if (end <= y + 1) end = (y + pageH).clamp(0.0, srcH).toDouble();
        // 兜底：单段不超过一页，免得缩进 PDF 页后上下被挤裁。
        if (end - y > pageH) end = (y + pageH).clamp(0.0, srcH).toDouble();
      }
      breaks.add(end);
      y = end;
    }
    return breaks;
  }

  /// 读取每个照片块在整张大图里的上下位置，换算成截图像素坐标。
  static List<ImageSpan> measureSpans(RenderRepaintBoundary boundary,
      List<GlobalKey> keys, double pixelRatio) {
    final out = <ImageSpan>[];
    final origin = boundary.localToGlobal(Offset.zero);
    for (final k in keys) {
      final ro = k.currentContext?.findRenderObject();
      if (ro is! RenderBox) continue;
      final o = ro.localToGlobal(Offset.zero) - origin;
      out.add(ImageSpan(o.dy * pixelRatio, (o.dy + ro.size.height) * pixelRatio));
    }
    out.sort((a, b) => a.top.compareTo(b.top));
    return out;
  }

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
  /// 高清取不到时回退小图档，别因为一张高清没下成就把这张图整个丢掉。
  static Future<Map<Block, File>> _prepareImages(List<Block> blocks) async {
    final out = <Block, File>{};
    var seq = 0;
    for (final b in blocks) {
      if (!b.isImage) continue;
      final idx = seq++;
      var f = await PhotoCache.ensureLocal(b, forceHd: true);
      var source = 'hd';
      if (f == null) {
        f = await PhotoCache.ensureLocal(b, forceHd: false);
        source = 'thumb';
      }
      final tail = b.key.length > 8 ? b.key.substring(b.key.length - 8) : b.key;
      if (f == null) {
        AppLog.instance.w('导出诊断', '图#$idx 高清和小图都没取到，跳过；key尾=$tail local=${b.localPath}');
        continue;
      }
      final len = await f.length();
      AppLog.instance.i('导出诊断', '图#$idx 取到 $source ${len}B；key尾=$tail');
      out[b] = f;
    }
    AppLog.instance.i('导出诊断', '图片准备完成：可取 ${out.length}/$seq');
    return out;
  }

  static Future<Map<Block, Size>> _imageSizes(Map<Block, File> imgs) async {
    final out = <Block, Size>{};
    for (final entry in imgs.entries) {
      try {
        final s = await _imageSize(entry.value);
        out[entry.key] = s;
        AppLog.instance.i('导出诊断', '尺寸 w=${s.width} h=${s.height}');
      } catch (e) {
        AppLog.instance.e('导出诊断', '读尺寸失败，这张会被跳过', e);
      }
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

  /// PDF 文字/图注截图层：强制占满整列宽度，避免短文本的截图层跟着文字变窄，
  /// 回到 PDF 后被横向拉到整宽导致字变大、拉宽发虚。
  static Widget _pdfTextBoundary(
      GlobalKey? key, String text, double w, TextStyle style) {
    return RepaintBoundary(
      key: key,
      // 文字框单独截成位图，自己铺白底，否则透明背景存成黑底。
      child: Container(
        color: Colors.white,
        width: w,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(text, style: style),
        ),
      ),
    );
  }

  static Widget _imageBlock(Block b, File f, Size size, double contentWidth,
      GlobalKey key) {
    final ratio = size.height / (size.width == 0 ? 1 : size.width);
    var h = contentWidth * ratio;
    // 单张图太高就压到一屏内，对齐安卓 1400 的上限。
    const maxH = 1400 / 3;
    if (h > maxH) h = maxH;
    final caption = b.text.trim();
    return Container(
      key: key,
      child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.file(f,
              width: contentWidth, height: h, fit: BoxFit.fitWidth),
        ),
        if (caption.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8 / 3),
            child: Text(caption,
                style: const TextStyle(
                    fontSize: 22 / 3, color: _kMeta, height: 1.45)),
          ),
        const SizedBox(height: 24 / 3),
      ],
      ),
    );
  }

  static Widget _noteBody(Note n, Map<Block, File> imgs,
      Map<Block, Size> sizes, double contentWidth, List<GlobalKey> imageKeys) {
    final children = <Widget>[
      Text(
        n.title.trim().isEmpty ? '（无标题）' : n.title,
        style: const TextStyle(
            fontSize: 34 / 3, fontWeight: FontWeight.w700, color: _kTitle, height: 1.25),
      ),
      const SizedBox(height: 20 / 3),
      Text(metaLine(n),
          style: const TextStyle(fontSize: 22 / 3, color: _kMeta, height: 1.3)),
      const SizedBox(height: 28 / 3),
    ];

    var hasText = false;
    for (final b in n.blocks) {
      if (b.isImage) {
        final f = imgs[b];
        final size = sizes[b];
        if (f == null || size == null) continue;
        final key = GlobalKey();
        imageKeys.add(key);
        children.add(_imageBlock(b, f, size, contentWidth, key));
      } else {
        final t = b.text.trim();
        if (t.isEmpty) continue;
        hasText = true;
        children.add(Text(t,
            style: const TextStyle(fontSize: 26 / 3, color: _kBody, height: 1.55)));
        children.add(const SizedBox(height: 18 / 3));
      }
    }
    if (!hasText && n.body.trim().isNotEmpty) {
      children.add(Text(n.body.trim(),
          style: const TextStyle(fontSize: 26 / 3, color: _kBody, height: 1.55)));
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
    );
  }

  // ===== PDF 流式排版专用：块构造与离屏部件 =====

  static List<PdfBlock> _notePdfBlocks(Note n, Map<Block, File> imgs,
      Map<Block, Size> sizes) {
    final blocks = <PdfBlock>[];
    blocks.add(PdfBlock.text(GlobalKey())); // 标题
    blocks.add(PdfBlock.text(GlobalKey())); // 信息行

    var hasText = false;
    var imgNo = 0;
    for (final b in n.blocks) {
      if (b.isImage) {
        final f = imgs[b];
        final size = sizes[b];
        if (f == null || size == null) {
          final tail = b.key.length > 8 ? b.key.substring(b.key.length - 8) : b.key;
          final keyTails = imgs.keys
              .map((x) => x.key.length > 8 ? x.key.substring(x.key.length - 8) : x.key)
              .join(',');
          AppLog.instance.w('导出诊断', '排版跳过图#$imgNo；${f == null ? "无文件" : "有文件"}/${size == null ? "无尺寸" : "有尺寸"}；本块key尾=$tail；imgs里=$keyTails');
          continue;
        }
        final capKey = b.text.trim().isEmpty ? null : GlobalKey();
        blocks.add(PdfBlock.image(f, size, capKey));
        imgNo++;
      } else {
        final t = b.text.trim();
        if (t.isEmpty) continue;
        hasText = true;
        blocks.add(PdfBlock.text(GlobalKey()));
      }
    }
    if (!hasText && n.body.trim().isNotEmpty) {
      blocks.add(PdfBlock.text(GlobalKey()));
    }
    return blocks;
  }

  static Widget _notePdfWidget(Note n, Map<Block, File> imgs,
      Map<Block, Size> sizes, List<PdfBlock> blocks, double w) {
    // 离屏宽是手机屏宽，PDF 可用宽固定；按比例把安卓字号换算到离屏，截位图拉回 PDF 后正好是安卓字号。
    final scale = w / _pdfAvailW;
    final children = <Widget>[
      _pdfTextBoundary(
        blocks[0].key,
        n.title.trim().isEmpty ? '（无标题）' : n.title,
        w,
        TextStyle(
            fontSize: 18 * scale,
            fontWeight: FontWeight.w700,
            color: _kTitle,
            height: 1.15),
      ),
      SizedBox(height: 10 * scale),
      _pdfTextBoundary(
        blocks[1].key,
        metaLine(n),
        w,
        TextStyle(fontSize: 10 * scale, color: _kMeta, height: 1.2),
      ),
      SizedBox(height: 10 * scale),
    ];

    var hasText = false;
    var bi = 2;
    for (final b in n.blocks) {
      if (b.isImage) {
        final f = imgs[b];
        final size = sizes[b];
        if (f == null || size == null) continue;
        final blk = blocks[bi++];
        final ratio = size.height / (size.width == 0 ? 1 : size.width);
        var h = w * ratio;
        const maxH = 1400 / 3;
        if (h > maxH) h = maxH;
        final col = <Widget>[
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.file(f, width: w, height: h, fit: BoxFit.fitWidth),
          ),
        ];
        if (blk.captionKey != null) {
          col.add(Padding(
            padding: EdgeInsets.only(top: 8 * scale),
            child: _pdfTextBoundary(
              blk.captionKey,
              b.text.trim(),
              w,
              TextStyle(
                  fontSize: 10 * scale, color: _kMeta, height: 1.3),
            ),
          ));
        }
        col.add(SizedBox(height: 14 * scale));
        children.add(Column(
            crossAxisAlignment: CrossAxisAlignment.start, children: col));
      } else {
        final t = b.text.trim();
        if (t.isEmpty) continue;
        hasText = true;
        final blk = blocks[bi++];
        children.add(_pdfTextBoundary(
          blk.key,
          t,
          w,
          TextStyle(fontSize: 12 * scale, color: _kBody, height: 1.45),
        ));
      }
    }
    if (!hasText && n.body.trim().isNotEmpty) {
      final blk = blocks[bi++];
      children.add(_pdfTextBoundary(
        blk.key,
        n.body.trim(),
        w,
        TextStyle(fontSize: 12 * scale, color: _kBody, height: 1.45),
      ));
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
    );
  }

  static List<PdfBlock> _memoPdfBlocks(Memo m, Map<Block, File> imgs,
      Map<Block, Size> sizes) {
    final blocks = <PdfBlock>[];
    final title = m.title.trim();
    if (title.isNotEmpty) {
      blocks.add(PdfBlock.text(GlobalKey()));
      final meta = _fmtTime(m.createdAt);
      if (meta.isNotEmpty) blocks.add(PdfBlock.text(GlobalKey()));
    }
    for (final b in m.blocks) {
      if (b.isImage) {
        final f = imgs[b];
        final size = sizes[b];
        if (f == null || size == null) {
          final tail = b.key.length > 8 ? b.key.substring(b.key.length - 8) : b.key;
          AppLog.instance.w('导出诊断', '备忘排版跳过图；${f == null ? "无文件" : "有文件"}/${size == null ? "无尺寸" : "有尺寸"}；key尾=$tail');
          continue;
        }
        final capKey = b.text.trim().isEmpty ? null : GlobalKey();
        blocks.add(PdfBlock.image(f, size, capKey));
      } else {
        final t = b.text.trim();
        if (t.isEmpty) continue;
        blocks.add(PdfBlock.text(GlobalKey()));
      }
    }
    if (m.blocks.isEmpty && m.body.trim().isNotEmpty) {
      blocks.add(PdfBlock.text(GlobalKey()));
    }
    return blocks;
  }

  static Widget _memoPdfWidget(Memo m, Map<Block, File> imgs,
      Map<Block, Size> sizes, List<PdfBlock> blocks, double w) {
    final scale = w / _pdfAvailW;
    final children = <Widget>[];
    var bi = 0;
    final title = m.title.trim();
    if (title.isNotEmpty) {
      children.add(_pdfTextBoundary(
        blocks[bi++].key,
        title,
        w,
        TextStyle(
            fontSize: 18 * scale,
            fontWeight: FontWeight.w700,
            color: _kTitle,
            height: 1.15),
      ));
      children.add(SizedBox(height: 10 * scale));
      final meta = _fmtTime(m.createdAt);
      if (meta.isNotEmpty) {
        children.add(_pdfTextBoundary(
          blocks[bi++].key,
          meta,
          w,
          TextStyle(fontSize: 10 * scale, color: _kMeta, height: 1.2),
        ));
        children.add(SizedBox(height: 10 * scale));
      }
    }
    for (final b in m.blocks) {
      if (b.isImage) {
        final f = imgs[b];
        final size = sizes[b];
        if (f == null || size == null) continue;
        final blk = blocks[bi++];
        final ratio = size.height / (size.width == 0 ? 1 : size.width);
        var h = w * ratio;
        const maxH = 1400 / 3;
        if (h > maxH) h = maxH;
        final col = <Widget>[
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.file(f, width: w, height: h, fit: BoxFit.fitWidth),
          ),
        ];
        if (blk.captionKey != null) {
          col.add(Padding(
            padding: EdgeInsets.only(top: 8 * scale),
            child: _pdfTextBoundary(
              blk.captionKey,
              b.text.trim(),
              w,
              TextStyle(
                  fontSize: 10 * scale, color: _kMeta, height: 1.3),
            ),
          ));
        }
        col.add(SizedBox(height: 14 * scale));
        children.add(Column(
            crossAxisAlignment: CrossAxisAlignment.start, children: col));
      } else {
        final t = b.text.trim();
        if (t.isEmpty) continue;
        final blk = blocks[bi++];
        children.add(_pdfTextBoundary(
          blk.key,
          t,
          w,
          TextStyle(fontSize: 12 * scale, color: _kBody, height: 1.45),
        ));
      }
    }
    if (m.blocks.isEmpty && m.body.trim().isNotEmpty) {
      final blk = blocks[bi++];
      children.add(_pdfTextBoundary(
        blk.key,
        m.body.trim(),
        w,
        TextStyle(fontSize: 12 * scale, color: _kBody, height: 1.45),
      ));
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
    );
  }

  static Widget _memoBody(Memo m, Map<Block, File> imgs,
      Map<Block, Size> sizes, double contentWidth, List<GlobalKey> imageKeys) {
    final children = <Widget>[];
    final title = m.title.trim();
    if (title.isNotEmpty) {
      children.add(Text(title,
          style: const TextStyle(
              fontSize: 34 / 3, fontWeight: FontWeight.w700, color: _kTitle, height: 1.25)));
      children.add(const SizedBox(height: 20 / 3));
      final meta = _fmtTime(m.createdAt);
      if (meta.isNotEmpty) {
        children.add(Text(meta,
            style: const TextStyle(fontSize: 22 / 3, color: _kMeta, height: 1.3)));
        children.add(const SizedBox(height: 28 / 3));
      }
    }

    for (final b in m.blocks) {
      if (b.isImage) {
        final f = imgs[b];
        final size = sizes[b];
        if (f == null || size == null) continue;
        final key = GlobalKey();
        imageKeys.add(key);
        children.add(_imageBlock(b, f, size, contentWidth, key));
      } else {
        final t = b.text.trim();
        if (t.isEmpty) continue;
        children.add(Text(t,
            style: const TextStyle(fontSize: 26 / 3, color: _kBody, height: 1.55)));
        children.add(const SizedBox(height: 18 / 3));
      }
    }
    if (m.blocks.isEmpty && m.body.trim().isNotEmpty) {
      children.add(Text(m.body.trim(),
          style: const TextStyle(fontSize: 26 / 3, color: _kBody, height: 1.55)));
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
    );
  }

  /// 离屏截图的清晰度倍率，和导出渲染页保持一致；测量照片位置时按它换算像素。
  static const double _pixelRatio = 3.0;

  /// PDF 页面可用宽度（A4 宽 595.28pt，边距 36），用于把安卓字号换算到离屏宽度。
  static const double _pdfAvailW = 595.28 - 36.0 * 2;

  static Future<Uint8List?> _renderPng(
      BuildContext context, Widget Function(double) builder,
      {Future<void> Function(RenderRepaintBoundary boundary)? onBoundary}) {
    final width = MediaQuery.sizeOf(context).width - 32;
    return Navigator.of(context).push<Uint8List>(MaterialPageRoute(
      builder: (_) => ExportRenderPage(
          builder: (_) => builder(width), onBoundary: onBoundary),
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
    final png = await _renderPng(
        context, (w) => _noteBody(n, imgs, sizes, w, const []));
    if (png == null) throw Exception('生成长图失败');
    return _saveJpeg(png, 'note_${n.remoteId.isEmpty ? n.id : n.remoteId}');
  }

  /// 导出一条备忘的长图 JPEG。
  static Future<File> exportMemoLongImage(BuildContext context, Memo m) async {
    final imgs = await _prepareImages(m.blocks);
    final sizes = await _imageSizes(imgs);
    final png = await _renderPng(
        context, (w) => _memoBody(m, imgs, sizes, w, const []));
    if (png == null) throw Exception('生成长图失败');
    return _saveJpeg(png, 'memo_${m.remoteId.isEmpty ? m.id : m.remoteId}');
  }

  /// 文字块高度：优先按位图真实高宽比，算不出再退回逻辑高度换算。
  static double _textHeight(PdfBlock b, double availW, double offW) {
    if (b.aspect != null) return availW * b.aspect!;
    if (b.logicalH <= 0) return 0;
    return availW * b.logicalH / offW;
  }

  /// 图注高度：优先按图注位图真实高宽比。
  static double _captionHeight(PdfBlock b, double availW, double offW) {
    if (b.captionAspect != null) return availW * b.captionAspect!;
    if (b.captionLogicalH <= 0) return 0;
    return availW * b.captionLogicalH / offW;
  }

  /// 图片自然高度（按原图宽高比，上限整页可用高度）。
  static double _naturalImgHeight(
      PdfBlock b, double availW, double availH) {
    final ratio = (b.srcSize == null || b.srcSize!.width == 0)
        ? 1.0
        : b.srcSize!.height / b.srcSize!.width;
    var h = availW * ratio;
    final maxImgH = availH - 30;
    if (h > maxImgH) h = maxImgH;
    return h;
  }

  /// 按页可用高度逐块分页，逻辑对齐安卓 PdfWriter。
  /// 文字整块进页；图片当前页剩余空间 ≥150pt 就等比缩到剩余高度和文字同页，
  /// 不足 150pt 才整块翻到下一页。图片不会被跨页切开。
  static List<List<Placed>> paginateBlocks(
      List<PdfBlock> blocks, double availW, double availH, double offW) {
    const textGap = 10.0; // 安卓文字块后 +10
    const imgGap = 14.0; // 安卓图片块后 +14
    const captionGap = 8.0; // 安卓图注前 +8
    const minSamePage = 150.0; // 安卓：剩余 ≥150pt 就缩图同页
    final maxImgH = availH - 30;

    final pages = <List<Placed>>[];
    var cur = <Placed>[];
    var used = 0.0;

    for (final b in blocks) {
      if (!b.isImage) {
        final h = _textHeight(b, availW, offW);
        if (h <= 0) continue;
        if (used + h > availH && cur.isNotEmpty) {
          pages.add(cur);
          cur = <Placed>[];
          used = 0;
        }
        cur.add(Placed(b, h, null, null));
        used += h + textGap;
        continue;
      }

      final ratio = (b.srcSize == null || b.srcSize!.width == 0)
          ? 1.0
          : b.srcSize!.height / b.srcSize!.width;
      final naturalH = _naturalImgHeight(b, availW, availH);
      final capH = _captionHeight(b, availW, offW);
      final avail = availH - used;
      var imgH = naturalH;

      if (naturalH + capH > avail) {
        if (cur.isNotEmpty && avail >= minSamePage) {
          // 剩余还有 150pt 以上：图等比缩到剩余高度，和文字留在同一页。
          imgH = (avail - capH - captionGap).clamp(0.0, maxImgH);
        } else {
          // 剩余不足 150pt：整张图翻到下一页。
          pages.add(cur);
          cur = <Placed>[];
          used = 0;
          imgH = naturalH;
        }
      }

      // 宽度按原图真实宽高比等比，图不变形、不铺满留白。
      final imgW = imgH > 0 ? imgH / ratio : 0.0;
      final total = imgH + capH + (capH > 0 ? captionGap : 0);
      cur.add(Placed(b, total, imgH, imgW));
      used += total + imgGap;
    }
    if (cur.isNotEmpty) pages.add(cur);
    return pages;
  }

  /// 流式摆放生成 PDF：逐块排版，图片整块翻页，不再把整页长截图下刀切片。
  static Future<File> _savePdfBlocks(
      List<PdfBlock> blocks, String name, double offW) async {
    final doc = pw.Document();
    const fmt = PdfPageFormat.a4;
    const margin = 36.0;
    final availW = fmt.width - margin * 2;
    final availH = fmt.height - margin * 2;

    final pages = paginateBlocks(blocks, availW, availH, offW);

    var writeImg = 0;
    for (final plist in pages) {
      final children = <pw.Widget>[];
      for (final placed in plist) {
        final b = placed.block;
        if (b.isImage) {
          final bytes = await b.file!.readAsBytes();
          final imgH = placed.imgH!;
          final imgW = placed.imgW!;
          AppLog.instance.i('导出诊断', '写入图#$writeImg 宽=$imgW 高=$imgH 字节=${bytes.length}');
          writeImg++;
          final col = <pw.Widget>[
            pw.Image(pw.MemoryImage(bytes),
                width: imgW, height: imgH, fit: pw.BoxFit.fill),
          ];
          if (b.captionPng != null && b.captionLogicalH > 0) {
            final capH = _captionHeight(b, availW, offW);
            col.add(pw.SizedBox(height: 8));
            col.add(pw.Image(pw.MemoryImage(b.captionPng!),
                width: availW, height: capH, fit: pw.BoxFit.fitWidth));
          }
          children.add(pw.Container(
              margin: const pw.EdgeInsets.only(bottom: 14),
              child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: col)));
        } else if (b.png != null && b.logicalH > 0) {
          final h = _textHeight(b, availW, offW);
          children.add(pw.Container(
              margin: const pw.EdgeInsets.only(bottom: 10),
              child: pw.Image(pw.MemoryImage(b.png!),
                  width: availW, height: h, fit: pw.BoxFit.fitWidth)));
        }
      }
      doc.addPage(pw.Page(
        pageFormat: fmt,
        margin: const pw.EdgeInsets.all(margin),
        build: (ctx) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: children),
      ));
    }
    AppLog.instance.i('导出诊断', 'PDF 写入图片合计 $writeImg 张');

    final bytes = await doc.save();
    final tmp = await getTemporaryDirectory();
    final file = File(p.join(tmp.path, '$name.pdf'));
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  /// 离屏遍历各文字/图注部件，截成位图并回填块，记下离屏列宽下的逻辑高度。
  static Future<void> _capturePdfBlocks(
      List<PdfBlock> blocks, double pixelRatio) async {
    for (final blk in blocks) {
      if (blk.isImage) {
        if (blk.captionKey != null) {
          final ro = blk.captionKey?.currentContext?.findRenderObject();
          if (ro is RenderRepaintBoundary) {
            final img = await ro.toImage(pixelRatio: pixelRatio);
            final data = await img.toByteData(format: ui.ImageByteFormat.png);
            blk.captionPng = data?.buffer.asUint8List();
            blk.captionLogicalH = img.height / pixelRatio;
            blk.captionAspect = img.width == 0 ? null : img.height / img.width;
          }
        }
      } else {
        final ro = blk.key?.currentContext?.findRenderObject();
        if (ro is RenderRepaintBoundary) {
          final img = await ro.toImage(pixelRatio: pixelRatio);
          final data = await img.toByteData(format: ui.ImageByteFormat.png);
          blk.png = data?.buffer.asUint8List();
          blk.logicalH = img.height / pixelRatio;
          blk.aspect = img.width == 0 ? null : img.height / img.width;
        }
      }
    }
  }

  /// 导出一条笔记的 PDF（流式排版，图片整块翻页）。
  static Future<File> exportNotePdf(BuildContext context, Note n) async {
    n = await resolveWithCloud(n);
    final imgs = await _prepareImages(n.blocks);
    final sizes = await _imageSizes(imgs);
    final blocks = _notePdfBlocks(n, imgs, sizes);
    double offW = 0;
    final png = await _renderPng(
      context,
      (w) {
        offW = w;
        return _notePdfWidget(n, imgs, sizes, blocks, w);
      },
      onBoundary: (_) => _capturePdfBlocks(blocks, _pixelRatio),
    );
    if (png == null) throw Exception('生成 PDF 失败');
    return _savePdfBlocks(blocks, 'note_${n.remoteId.isEmpty ? n.id : n.remoteId}', offW);
  }

  /// 导出一条备忘的 PDF（流式排版，图片整块翻页）。
  static Future<File> exportMemoPdf(BuildContext context, Memo m) async {
    final imgs = await _prepareImages(m.blocks);
    final sizes = await _imageSizes(imgs);
    final blocks = _memoPdfBlocks(m, imgs, sizes);
    double offW = 0;
    final png = await _renderPng(
      context,
      (w) {
        offW = w;
        return _memoPdfWidget(m, imgs, sizes, blocks, w);
      },
      onBoundary: (_) => _capturePdfBlocks(blocks, _pixelRatio),
    );
    if (png == null) throw Exception('生成 PDF 失败');
    return _savePdfBlocks(blocks, 'memo_${m.remoteId.isEmpty ? m.id : m.remoteId}', offW);
  }
}
