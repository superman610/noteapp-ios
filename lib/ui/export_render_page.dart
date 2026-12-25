import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

/// 离屏渲染一页内容：把要导出的整段界面放进隔离图层，等图片解码完后整页截成一张图。
/// 截图结果以 PNG 字节通过页面返回值带回；截不到就返回 null。
class ExportRenderPage extends StatefulWidget {
  /// 要截进图里的内容。
  final Widget Function(BuildContext) builder;

  /// 截图前把离屏图层交回，供外部测量各内容块位置；可异步返回，页面会等它完成。
  final Future<void> Function(RenderRepaintBoundary boundary)? onBoundary;

  const ExportRenderPage({super.key, required this.builder, this.onBoundary});

  @override
  State<ExportRenderPage> createState() => _ExportRenderPageState();
}

class _ExportRenderPageState extends State<ExportRenderPage> {
  final _key = GlobalKey();
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    SchedulerBinding.instance.addPostFrameCallback((_) => _capture());
  }

  /// 收集离屏里所有图片，等它们解码完成；已经在缓存里的会立即回调。
  /// 最多等 3 秒，超时就先截，避免一直卡住。
  Future<bool> _waitForImages() async {
    final completer = Completer<bool>();
    var pending = 0;
    void onDone() {
      if (pending <= 0) return;
      pending--;
      if (pending == 0) completer.complete(true);
    }

    _key.currentContext?.visitChildElements((el) {
      final w = el.widget;
      if (w is Image) {
        pending++;
        final stream = w.image.resolve(const ImageConfiguration());
        stream.addListener(ImageStreamListener(
          (_, __) => onDone(),
          onError: (_, __) => onDone(),
        ));
      }
    });

    if (pending == 0) return true;
    return completer.future
        .timeout(const Duration(seconds: 3), onTimeout: () => true);
  }

  Future<void> _capture() async {
    // 等图片解码完成，最后留一帧把图画上，避免截到空图或灰块。
    await _waitForImages();
    await Future.delayed(const Duration(milliseconds: 100));
    if (!mounted || _finished) return;
    final ro = _key.currentContext?.findRenderObject();
    if (ro is! RenderRepaintBoundary) {
      _finished = true;
      if (mounted) Navigator.of(context).pop();
      return;
    }
    await widget.onBoundary?.call(ro);
    final img = await ro.toImage(pixelRatio: 3.0);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    _finished = true;
    if (!mounted) return;
    Navigator.of(context).pop(data?.buffer.asUint8List());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: Stack(
        children: [
          SingleChildScrollView(
            child: RepaintBoundary(
              key: _key,
              // 截图层先铺一层白底，否则离屏透明背景截出来会被填成黑底。
              child: Container(
                color: Colors.white,
                child: Builder(builder: widget.builder),
              ),
            ),
          ),
          Positioned(
            bottom: MediaQuery.of(context).padding.bottom + 16,
            left: 16,
            right: 16,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                decoration: BoxDecoration(
                  color: Colors.black87,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Text(
                  '正在生成，稍候…',
                  style: TextStyle(color: Colors.white, fontSize: 14),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
