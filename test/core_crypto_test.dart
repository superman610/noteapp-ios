import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:noteapp/core/crypto_util.dart';
import 'package:noteapp/cloud/qiniu_client.dart';
import 'package:noteapp/models/memo.dart';
import 'package:noteapp/models/note.dart';

void main() {
  group('密码哈希', () {
    test('同密码同盐得到同一哈希', () {
      final salt = base64Decode(CryptoUtil.randomSaltBase64());
      final h1 = CryptoUtil.sha256HexWithSalt('mima123', salt);
      final h2 = CryptoUtil.sha256HexWithSalt('mima123', salt);
      expect(h1, h2);
      expect(h1.length, 64);
    });

    test('不同盐哈希不同', () {
      final s1 = base64Decode(CryptoUtil.randomSaltBase64());
      final s2 = base64Decode(CryptoUtil.randomSaltBase64());
      final h1 = CryptoUtil.sha256HexWithSalt('mima123', s1);
      final h2 = CryptoUtil.sha256HexWithSalt('mima123', s2);
      expect(h1, isNot(h2));
    });

    test('恢复码是 8 位数字', () {
      final code = CryptoUtil.generateRecoveryCode();
      expect(RegExp(r'^\d{8}$').hasMatch(code), true);
    });
  });

  group('七牛编号规则', () {
    test('笔记编号按日期目录和 remoteId 拼接', () {
      final n = Note()
        ..remoteId = 'abc123'
        ..eventTime = DateTime(2026, 12, 22, 11, 8).millisecondsSinceEpoch;
      expect(QiniuClient.noteKey(n, 'json'),
          'notes/2026/12/22/abc123.json');
      expect(QiniuClient.noteKey(n, 'html'),
          'notes/2026/12/22/abc123.html');
    });

    test('小图编号由高清编号派生', () {
      expect(QiniuClient.thumbKeyFor('notes/x/a.jpg'),
          'notes/x/a_thumb.jpg');
    });

    test('备忘网页编号固定在 memos/html 下', () {
      final m = Memo()..remoteId = 'mem9';
      expect(QiniuClient.memoHtmlKey(m), 'memos/html/mem9.html');
    });
  });
}
