import 'package:flutter/material.dart';

import 'common.dart';

/// 开屏页：白底居中放 CCKDN 横版 logo，下面是应用名和出品方，对齐安卓开屏界面。
class SplashPage extends StatelessWidget {
  const SplashPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Image.asset(
              'assets/cckdn_logo.png',
              width: 180,
              fit: BoxFit.fitWidth,
            ),
            const SizedBox(height: 24),
            const Text(
              '工作笔记',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: kTextMain),
            ),
            const SizedBox(height: 8),
            Text(
              '云码酷 CCKDN',
              style: TextStyle(fontSize: 13, color: Colors.grey[600]),
            ),
          ],
        ),
      ),
    );
  }
}
