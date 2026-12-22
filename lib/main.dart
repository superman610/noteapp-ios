import 'package:flutter/material.dart';

import 'core/app_log.dart';
import 'ui/home_page.dart';

/// 工作笔记 App 入口。
/// 逻辑层在 lib/core、lib/cloud、lib/db；界面层在 lib/ui。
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
      home: const HomePage(),
    );
  }
}
