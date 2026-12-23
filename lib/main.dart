import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/app_log.dart';
import 'ui/common.dart';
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
      locale: const Locale('zh', 'CN'),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: kPrimaryBlue,
          primary: kPrimaryBlue,
          surface: Colors.white,
        ),
        scaffoldBackgroundColor: kPageBackground,
        appBarTheme: const AppBarTheme(
          backgroundColor: kPrimaryBlue,
          foregroundColor: Colors.white,
          elevation: 1,
          centerTitle: false,
        ),
        cardTheme: const CardThemeData(color: Colors.white, elevation: 1),
        textTheme: const TextTheme(
          bodyLarge: TextStyle(color: kTextMain),
          bodyMedium: TextStyle(color: kTextMain),
        ),
      ),
      home: const HomePage(),
    );
  }
}
