import 'package:flutter/material.dart';
import 'package:saver_gallery/saver_gallery.dart';

import '../core/photo_cache.dart';
import '../models/block.dart';
import 'common.dart';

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
  bool _saving = false;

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

  Future<void> _saveCurrent() async {
    if (_saving || _images.isEmpty) return;
    final b = _images[_index];
    setState(() => _saving = true);
    try {
      final file = await PhotoCache.ensureLocal(b, forceHd: true);
      if (file == null || !file.existsSync()) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('图片还没加载好，稍等再保存')));
        }
        return;
      }
      final bytes = await file.readAsBytes();
      final name = 'note_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final res = await SaverGallery.saveImage(
        bytes,
        fileName: name,
        albumPath: '工作笔记',
        skipIfExists: false,
      );
      if (!mounted) return;
      if (res.isSuccess) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已保存到相册')));
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('保存失败：${res.errorMessage ?? '未知错误'}')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('保存失败：$e')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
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
        actions: [
          IconButton(
            tooltip: '保存到相册',
            onPressed: _saving ? null : _saveCurrent,
            icon: _saving
                ? const SizedBox(
                    width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.save_alt_outlined),
          ),
        ],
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
    return InteractiveViewer(
      minScale: 1.0,
      maxScale: 4.0,
      child: Center(
        child: CachedImage(block: b, fit: BoxFit.contain, emptyHint: '暂无照片', forceHd: true),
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
    return CachedImage(
      block: b,
      width: 52,
      height: 52,
      fit: BoxFit.cover,
    );
  }
}
