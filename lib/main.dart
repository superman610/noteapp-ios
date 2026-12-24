import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/app_log.dart';
import 'core/password_gate.dart';
import 'core/prefs.dart';
import 'ui/common.dart';
import 'ui/home_page.dart';
import 'ui/splash_page.dart';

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
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: ButtonStyle(
            padding: MaterialStateProperty.all(
                const EdgeInsets.symmetric(horizontal: 10, vertical: 8)),
            minimumSize: MaterialStateProperty.all(const Size(0, 42)),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            alignment: Alignment.center,
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: ButtonStyle(
            padding: MaterialStateProperty.all(
                const EdgeInsets.symmetric(horizontal: 12, vertical: 8)),
            minimumSize: MaterialStateProperty.all(const Size(0, 44)),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            alignment: Alignment.center,
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: ButtonStyle(
            padding: MaterialStateProperty.all(
                const EdgeInsets.symmetric(horizontal: 10, vertical: 6)),
            minimumSize: MaterialStateProperty.all(const Size(0, 36)),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
        textTheme: const TextTheme(
          bodyLarge: TextStyle(color: kTextMain),
          bodyMedium: TextStyle(color: kTextMain),
        ),
      ),
      home: const SplashGate(),
    );
  }
}

/// 开屏先展示 logo 页约 1.2 秒，再进密码锁/首页。
class SplashGate extends StatefulWidget {
  const SplashGate({super.key});

  @override
  State<SplashGate> createState() => _SplashGateState();
}

class _SplashGateState extends State<SplashGate> {
  bool _showSplash = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future.delayed(const Duration(milliseconds: 1200));
      if (!mounted) return;
      setState(() => _showSplash = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_showSplash) return const SplashPage();
    return const HomeGate();
  }
}

/// 开屏解锁：设了操作密码就先过门禁，通过后进首页；取消则留在锁屏页可重试。
class HomeGate extends StatefulWidget {
  const HomeGate({super.key});

  @override
  State<HomeGate> createState() => _HomeGateState();
}

class _HomeGateState extends State<HomeGate> {
  bool _unlocked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  Future<void> _check() async {
    final hasPwd = await Prefs.hasPassword();
    final need = hasPwd && await Prefs.isLockOnLaunch();
    if (!mounted) return;
    if (!need) {
      setState(() => _unlocked = true);
      return;
    }
    final ok = await PasswordGate.require(
      context,
      message: '进入应用前，请先输入密码。',
      checkEditProtect: false,
    );
    if (!mounted) return;
    setState(() => _unlocked = ok);
  }

  @override
  Widget build(BuildContext context) {
    if (_unlocked) return const HomePage();
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.lock_outline, size: 56, color: kPrimaryBlue),
            const SizedBox(height: 16),
            const Text('工作笔记',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text('已开启密码保护，请先解锁',
                style: TextStyle(fontSize: 13, color: Colors.grey[600])),
            const SizedBox(height: 20),
            FilledButton(onPressed: _check, child: const Text('重新解锁')),
          ],
        ),
      ),
    );
  }
}
