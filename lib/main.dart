import 'package:flutter/material.dart';

import 'core/app_log.dart';

/// 工作笔记 App 入口。
/// 逻辑层（模型、七牛、位置识别、设置、本地库、网页生成）在 lib/core、lib/cloud、lib/db。
/// 界面层在 lib/ui，后续逐步补齐。
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppLog.instance.init();
  runApp(const NoteApp());
}

class NoteApp extends StatelessWidget {
  const NoteApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '工作笔记',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue),
        useMaterial3: true,
      ),
      home: const HomePlaceholder(),
    );
  }
}

/// 临时占位首页：等界面层（列表、编辑、备忘、详情、设置）接进来后替换。
class HomePlaceholder extends StatelessWidget {
  const HomePlaceholder({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('工作笔记')),
      body: const Center(
        child: Text('界面搭建中，逻辑层已就绪'),
      ),
    );
  }
}
