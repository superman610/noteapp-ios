import 'dart:io';

import 'package:flutter/material.dart';

import '../cloud/qiniu_client.dart';
import '../core/photo_cache.dart';
import '../models/block.dart';
import '../models/note.dart';

/// 安卓版配色：主蓝 #1677FF，深蓝 #0958D9，页面背景 #F4F6F8，卡片白。
const Color kPrimaryBlue = Color(0xFF1677FF);
const Color kPrimaryDark = Color(0xFF0958D9);
const Color kPageBackground = Color(0xFFF4F6F8);
const Color kTextMain = Color(0xFF1F2329);
const Color kTextSub = Color(0xFF646A73);

/// 状态角标文案和底色。对齐安卓端 NoteListAdapter。
class StatusBadge {
  static String text(Note n) {
    switch (n.status) {
      case 1:
        return '上传中';
      case 2:
        return '已上传';
      case 3:
        return '上传失败';
      default:
        return '本地';
    }
  }

  static Color color(Note n) {
    switch (n.status) {
      case 2:
        return Colors.green;
      case 1:
        return Colors.orange;
      case 3:
        return Colors.red;
      default:
        return Colors.grey;
    }
  }

  static Widget chip(Note n) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color(n).withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text(n),
        style: TextStyle(fontSize: 11, color: color(n)),
      ),
    );
  }
}

/// 列表第二行：类型 · 日期 · 位置 · 人员 · 照片数。
String metaLine(Note n) {
  final parts = <String>[n.type, n.dateText()];
  if (n.location.trim().isNotEmpty) parts.add(n.location.trim());
  final people = n.peopleText();
  if (people.isNotEmpty) parts.add(people);
  parts.add('${n.countPhotos()} 张照片');
  return parts.join(' · ');
}

/// 正文摘要：优先图文块里的文字，去掉图片占位。
String bodyPreview(Note n) {
  final texts = <String>[];
  for (final b in n.blocks) {
    if (b.type == 'text' && b.text.trim().isNotEmpty) {
      texts.add(b.text.trim());
    }
  }
  if (texts.isEmpty && n.body.trim().isNotEmpty) return n.body.trim();
  return texts.join('\n');
}

/// 走本地缓存的照片：先看本机有没有文件，没有就从云端下载到缓存目录再读本地。
class CachedImage extends StatefulWidget {
  final Block block;
  final double? height;
  final double? width;
  final BoxFit fit;
  final String emptyHint;

  /// 按宽度完整显示：不固定高度，图片按自身比例铺开不裁切；点开进查看器看原图。
  /// 对齐安卓 FIT_CENTER + WRAP_CONTENT 的做法。
  final bool adaptive;

  /// 强制取高清原图（查看器用），跳过浏览页的小图档。
  final bool forceHd;

  const CachedImage({
    super.key,
    required this.block,
    this.height,
    this.width,
    this.fit = BoxFit.cover,
    this.emptyHint = '暂无照片',
    this.adaptive = false,
    this.forceHd = false,
  });

  @override
  State<CachedImage> createState() => _CachedImageState();
}

class _CachedImageState extends State<CachedImage> {
  late final Future<File?> _future;

  @override
  void initState() {
    super.initState();
    _future = PhotoCache.ensureLocal(widget.block, forceHd: widget.forceHd);
  }

  BoxFit get _fit => widget.adaptive ? BoxFit.fitWidth : widget.fit;

  double? get _height => widget.adaptive ? null : widget.height;

  double? get _width => widget.adaptive ? double.infinity : widget.width;

  Widget _render(File file) => Image.file(file, height: _height, width: _width, fit: _fit);

  @override
  Widget build(BuildContext context) {
    final b = widget.block;
    // 本机文件还在就直接读本地，不等云端编号；刚选的图只有本地路径。
    if (b.localPath.isNotEmpty) {
      final local = File(b.localPath);
      if (local.existsSync()) {
        return _render(local);
      }
    }
    if (b.key.isEmpty) return _empty();
    return FutureBuilder<File?>(
      future: _future,
      builder: (_, snap) {
        final file = snap.data;
        if (file != null && file.existsSync()) {
          return _render(file);
        }
        if (snap.connectionState == ConnectionState.waiting) {
          return _loading();
        }
        return _networkFallback();
      },
    );
  }

  Widget _loading() => Container(
        height: widget.adaptive ? 120 : widget.height,
        width: widget.width,
        color: Colors.grey[200],
        child: const Center(child: CircularProgressIndicator()),
      );

  Widget _empty() => Container(
        height: widget.adaptive ? 120 : widget.height,
        width: widget.width,
        decoration: BoxDecoration(
          color: Colors.grey[200],
          borderRadius: BorderRadius.circular(8),
        ),
        child: Center(
          child: Text(widget.emptyHint,
              style: TextStyle(color: Colors.grey[600], fontSize: 13)),
        ),
      );

  Widget _networkFallback() => FutureBuilder<String>(
        future: QiniuClient.publicUrl(widget.block.key),
        builder: (_, snap) {
          if (!snap.hasData) return _loading();
          return Image.network(
            snap.data!,
            height: _height,
            width: _width,
            fit: _fit,
            errorBuilder: (_, __, ___) => _empty(),
          );
        },
      );
}

/// 图片下方的状态提示文案，对齐安卓详情页：本地在说可放大，只有云端编号说看高清原图。
String imageStatusHint(Block b) {
  final localOk =
      b.localPath.isNotEmpty && File(b.localPath).existsSync();
  if (localOk) return '点击图片可放大查看';
  if (b.key.isNotEmpty) return '点击查看高清原图';
  return '图片暂未上传到云端';
}

/// 按钮上的文字：单行显示，挤不下时省略，不折成两行。
Text buttonLabel(String text,
        {Color? color, double fontSize = 14, FontWeight? fontWeight}) =>
    Text(text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: color, fontSize: fontSize, fontWeight: fontWeight));

/// 空列表提示。
class EmptyHint extends StatelessWidget {
  final String text;
  const EmptyHint({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          text,
          style: TextStyle(color: Colors.grey[600], fontSize: 15),
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}
