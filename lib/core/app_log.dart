import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// 运行日志：内存留最近 500 条，同时写到本地文件，文件超 1MB 滚动。
/// 对齐安卓端 AppLog.java。日志失败不能影响笔记主流程。
class AppLog {
  AppLog._();
  static final AppLog instance = AppLog._();

  static const int _maxMemoryLines = 500;
  static const int _maxFileBytes = 1024 * 1024;

  final List<String> _memory = [];
  File? _logFile;

  Future<void> init() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final logDir = Directory('${dir.path}/logs');
      if (!await logDir.exists()) await logDir.create(recursive: true);
      _logFile = File('${logDir.path}/app-log.txt');
      if (!await _logFile!.exists()) await _logFile!.create();
    } catch (_) {
      // 初始化失败就只记内存。
    }
  }

  void i(String tag, String message) => _write('I', tag, message, null);
  void w(String tag, String message) => _write('W', tag, message, null);
  void e(String tag, String message, [Object? error]) =>
      _write('E', tag, message, error);

  void _write(String level, String tag, String message, Object? error) {
    final safe = _redact(message);
    final now = DateTime.now();
    final line =
        '${_ts(now)} [$level] [$tag] $safe${error == null ? '' : '\n$error'}';

    _memory.add(line);
    while (_memory.length > _maxMemoryLines) {
      _memory.removeAt(0);
    }

    final f = _logFile;
    if (f == null) return;
    try {
      _rotateIfNeeded(f);
      f.openWrite(mode: FileMode.append)
        ..write(line)
        ..write('\n')
        ..flush();
    } catch (_) {}
  }

  Future<String> readText() async {
    final f = _logFile;
    if (f == null || !await f.exists()) return '还没有日志。';
    try {
      // 按字节读，宽松解码：混进坏字节时替换成占位符，不让整段日志读不出来。
      final bytes = await f.readAsBytes();
      var text = utf8.decode(bytes, allowMalformed: true);
      const maxRead = 200000;
      if (text.length > maxRead) {
        text = '……前面的日志太长，只显示最后一部分……\n' +
            text.substring(text.length - maxRead);
      }
      return text;
    } catch (e) {
      return '读取日志失败：$e';
    }
  }

  Future<void> clear() async {
    _memory.clear();
    final f = _logFile;
    if (f != null) {
      if (await f.exists()) await f.delete();
      try {
        await f.create();
      } catch (_) {}
    }
    i('日志', '日志已清空');
  }

  void _rotateIfNeeded(File f) {
    try {
      if (!f.existsSync() || f.lengthSync() < _maxFileBytes) return;
      final old = File('${f.parent.path}/app-log-old.txt');
      if (old.existsSync()) old.deleteSync();
      f.renameSync(old.path);
      f.createSync();
    } catch (_) {}
  }

  static String _ts(DateTime d) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)} '
        '${two(d.hour)}:${two(d.minute)}:${two(d.second)}.${two(d.millisecond)}';
  }

  // 脱敏：把 sk、token、secret、authorization 授权串里的具体值打码。
  String _redact(String text) {
    if (text.isEmpty) return '';
    final value = r'[^\s，。]+';
    final pattern =
        '(secret[_-]?key|\\bsk|token|authorization)\\s*[=:]\\s*$value';
    return text.replaceAll(RegExp(pattern, caseSensitive: false), '***');
  }
}
