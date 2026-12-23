import 'dart:io';

import 'package:flutter/material.dart';

import '../cloud/qiniu_client.dart';
import '../models/block.dart';

/// 全屏大图查看器：左右滑动切换、双指缩放、底部缩略图条。对齐安卓 ImageViewerDialog。
class ImageViewerPage extends StatefulWidget {
  final List<Block> blocks;
  final int startIndex;

  const ImageViewerPage({
    super.key,
    required this.blocks,
    required this.startIndex,
  });

  @override
  State<ImageViewerPage> createState() => _ImageViewerPageState();
}

class _ImageViewerPageState extends State<ImageViewerPage> {
  late final PageController _controller;
  late int _index;
  late List<Block> _images;

  @override
  void initState() {
    super.initState();
    _images = widget.blocks.where((b) => b.isImage).toList();
    _index = widget.startIndex.clamp(0, _images.isEmpty ? 0 : _images.length - 1);
    _controller = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _jumpTo(int i) {
    if (i < 0 || i >= _images.length) return;
    _controller.animateToPage(i, duration: const Duration(milliseconds: 220), curve: Curves.easeInOut);
  }

  @override
  Widget build(BuildContext context) {
    if (_images.isEmpty) {
      return Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.black, iconTheme: const IconThemeData(color: Colors.white)),
        body: const Center(child: Text('没有可查看的照片', style: TextStyle(color: Colors.white70))),
      );
    }
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        iconTheme: const IconThemeData(color: Colors.white),
        title: Text(_images.length > 1 ? '图片预览 ${_index + 1}/${_images.length}' : '图片预览'),
      ),
      body: Column(
        children: [
          Expanded(
            child: PageView.builder(
              controller: _controller,
              itemCount: _images.length,
              onPageChanged: (i) => setState(() => _index = i),
              itemBuilder: (_, i) => _buildMainImage(_images[i]),
            ),
          ),
          if (_images.length > 1) _buildThumbStrip(),
        ],
      ),
    );
  }

  Widget _buildMainImage(Block b) {
    final hasFile = b.localPath.isNotEmpty && File(b.localPath).existsSync();
    ImageProvider? provider;
    if (hasFile) {
      provider = FileImage(File(b.localPath));
    }
    return InteractiveViewer(
      minScale: 1.0,
      maxScale: 4.0,
      child: Center(
        child: provider != null
            ? Image(image: provider, fit: BoxFit.contain)
            : b.key.isNotEmpty
                ? FutureBuilder<String>(
                    future: QiniuClient.publicUrl(b.key),
                    builder: (_, snap) {
                      if (!snap.hasData) {
                        return const Center(child: CircularProgressIndicator(color: Colors.white));
                      }
                      return Image.network(
                        snap.data!,
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => const Text('照片加载失败',
                            style: TextStyle(color: Colors.white70)),
                      );
                    },
                  )
                : const Text('暂无照片', style: TextStyle(color: Colors.white70)),
      ),
    );
  }

  Widget _buildThumbStrip() {
    return Container(
      height: 72,
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      color: Colors.black,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _images.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final b = _images[i];
          final active = i == _index;
          return GestureDetector(
            onTap: () => _jumpTo(i),
            child: Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: active ? Colors.blue : Colors.white24,
                  width: active ? 2 : 1,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(5),
                child: _thumbImage(b),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _thumbImage(Block b) {
    final hasFile = b.localPath.isNotEmpty && File(b.localPath).existsSync();
    if (hasFile) {
      return Image.file(File(b.localPath), width: 52, height: 52, fit: BoxFit.cover);
    }
    if (b.key.isNotEmpty) {
      return FutureBuilder<String>(
        future: QiniuClient.publicUrl(b.key),
        builder: (_, snap) {
          if (!snap.hasData) {
            return Container(color: Colors.grey[800]);
          }
          return Image.network(
            snap.data!,
            width: 52,
            height: 52,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => Container(color: Colors.grey[800]),
          );
        },
      );
    }
    return Container(color: Colors.grey[800]);
  }
}
