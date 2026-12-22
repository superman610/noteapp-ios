import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// 加密与编码工具：七牛签名（HMAC-SHA1）、密码哈希（SHA-256 加盐）、Base64URL。
/// 对齐安卓端 QiniuClient 里的签名和 Prefs 里的密码哈希。
class CryptoUtil {
  CryptoUtil._();

  /// Base64URL 编码（七牛签名串用）。
  static String base64Url(List<int> data) => base64UrlEncode(data);

  /// HMAC-SHA1，返回原始字节。
  static Uint8List hmacSha1(String secret, List<int> data) {
    final hmac = Hmac(sha1, utf8.encode(secret));
    return Uint8List.fromList(hmac.convert(data).bytes);
  }

  /// SHA-256 加盐，输出十六进制小写。对齐安卓 hashPassword。
  static String sha256HexWithSalt(String password, Uint8List salt) {
    final digest = sha256.convert([...salt, ...utf8.encode(password)]);
    return digest.toString();
  }

  /// 生成 16 字节随机盐，返回 Base64 文本。
  static String randomSaltBase64() {
    final bytes = List<int>.generate(16, (_) => Random.secure().nextInt(256));
    return base64Encode(bytes);
  }

  /// 生成 8 位数字恢复码。
  static String generateRecoveryCode() {
    final r = Random.secure();
    return List.generate(8, (_) => r.nextInt(10)).join();
  }
}
