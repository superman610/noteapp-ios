import 'dart:convert';

import 'package:http/http.dart' as http;

import '../cloud/qiniu_client.dart';
import 'app_log.dart';
import 'prefs.dart';

/// 设置（七牛信息、人员、类型、位置、密码锁、模型配置）备份到七牛，
/// 以及换手机后从七牛把这些设置恢复回来。对齐安卓端 CloudRestore 的设置备份/恢复部分。
/// 笔记和备忘正文本身的拉取归并由 CloudSync 负责，这里只管设置项。
class SettingsBackup {
  SettingsBackup._();

  static const String settingsKey = 'notes/_backup/settings.json';
  static const int _autoBackupInterval = 30 * 60 * 1000;

  // ===== 打包 / 还原 =====

  static Future<Map<String, dynamic>> buildSettingsJson() async {
    final security = await Prefs.securityBackupJson();
    return {
      'version': 3,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
      'domain': await Prefs.domain(),
      'bucket': await Prefs.bucket(),
      'uploadHost': await _sanitizeUploadHost(await Prefs.uploadHost()),
      'wechatAppId': await Prefs.wechatAppId(),
      'types': await Prefs.types(),
      'people': await Prefs.people(),
      'locations': await Prefs.locations(),
      'security': security,
      'llm': {
        'base': await Prefs.llmBase(),
        'model': await Prefs.llmModel(),
        'key': await Prefs.llmKey(),
        'prompt': await Prefs.llmPrompt(),
      },
    };
  }

  static Future<void> applySettings(Map<String, dynamic> s) async {
    final fallbackDomain = await Prefs.domain();
    var domain = (s['domain'] as String? ?? fallbackDomain).trim();
    if (domain.isEmpty) domain = fallbackDomain;
    final bucket = (s['bucket'] as String? ?? await Prefs.bucket()).trim();
    final uploadHost =
        await _sanitizeUploadHost((s['uploadHost'] as String? ?? '').trim());

    await Prefs.save(domain, bucket, uploadHost);

    final wechatAppId = (s['wechatAppId'] as String? ?? '').trim();
    if (wechatAppId.isNotEmpty) await Prefs.saveWechatAppId(wechatAppId);

    final types = _stringList(s['types']);
    if (types.isNotEmpty) await Prefs.saveTypes(types);

    final people = _stringList(s['people']);
    if (people.isNotEmpty) await Prefs.savePeople(people);

    final locations = _stringList(s['locations']);
    if (locations.isNotEmpty) await Prefs.saveLocations(locations);

    if (s.containsKey('security')) {
      final sec = s['security'];
      await Prefs.applySecurityBackup(sec is Map<String, dynamic> ? sec : null);
    }

    final llm = s['llm'];
    if (llm is Map<String, dynamic>) {
      await Prefs.saveLlm(
        (llm['base'] as String? ?? '').trim(),
        (llm['model'] as String? ?? '').trim(),
        (llm['key'] as String? ?? '').trim(),
        (llm['prompt'] as String? ?? ''),
      );
    }
  }

  // ===== 备份 =====

  /// 手动备份设置。返回给界面展示的结果消息。
  static Future<String> backupSettings() async {
    if (!await Prefs.directMode()) {
      throw Exception('先填写并保存七牛 AccessKey 和 SecretKey');
    }
    AppLog.instance.i('云端备份', '开始备份设置到七牛');
    final settings = await buildSettingsJson();
    final token = await QiniuClient.fetchToken(settingsKey);
    await QiniuClient.uploadText(jsonEncode(settings), settingsKey, token);
    await Prefs.markAutoBackupAt(DateTime.now().millisecondsSinceEpoch);
    AppLog.instance.i('云端备份', '设置备份成功');
    return '设置已备份到云端。换手机后填同一对七牛 AK/SK，再点“从云端恢复”。';
  }

  /// 自动备份：开关打开、已填密钥、距上次备份超过 30 分钟才静默跑一次。
  static Future<void> autoBackupIfNeeded() async {
    if (!await Prefs.autoBackupEnabled()) return;
    if (!await Prefs.directMode()) return;
    final last = await Prefs.lastAutoBackupAt();
    final now = DateTime.now().millisecondsSinceEpoch;
    if (last > 0 && now - last < _autoBackupInterval) return;
    try {
      AppLog.instance.i('自动备份', '开始自动备份设置到七牛');
      final settings = await buildSettingsJson();
      final token = await QiniuClient.fetchToken(settingsKey);
      await QiniuClient.uploadText(jsonEncode(settings), settingsKey, token);
      await Prefs.markAutoBackupAt(now);
      AppLog.instance.i('自动备份', '设置自动备份成功');
    } catch (e) {
      AppLog.instance.e('自动备份', '设置自动备份失败', e);
    }
  }

  // ===== 恢复 =====

  /// 从云端把设置拉回来。只还原设置项，笔记备忘正文交给 CloudSync 同步。
  static Future<String> restoreSettings() async {
    if (!await Prefs.directMode()) {
      throw Exception('先填写并保存七牛 AccessKey 和 SecretKey');
    }
    final list = await QiniuClient.listCloudNotes();
    final settings = list['settings'];
    if (settings is Map<String, dynamic>) {
      final url = (settings['url'] as String? ?? '').trim();
      if (url.isNotEmpty) {
        final body = await _httpGet(url);
        final json = jsonDecode(body) as Map<String, dynamic>;
        await applySettings(json);
        return '设置已从云端恢复。接下来会自动把云端的笔记和备忘同步到本机。';
      }
    }
    return '云端没有找到设置备份，已保留本机现有设置。';
  }

  // ===== 工具 =====

  static List<String> _stringList(dynamic raw) {
    final list = <String>[];
    if (raw is List) {
      for (final e in raw) {
        final t = e.toString().trim();
        if (t.isNotEmpty && !list.contains(t)) list.add(t);
      }
    }
    return list;
  }

  static Future<String> _sanitizeUploadHost(String host) async {
    final h = host.trim();
    if (h.isEmpty || h.contains('.php')) return 'https://up-z1.qiniup.com';
    return h;
  }

  static Future<String> _httpGet(String url) async {
    Object? last;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final resp = await http.get(Uri.parse(url));
        if (resp.statusCode < 200 || resp.statusCode >= 300) {
          throw Exception('网络请求失败 ${resp.statusCode}');
        }
        return resp.body;
      } catch (e) {
        last = e;
        if (attempt == 0) await Future.delayed(const Duration(milliseconds: 600));
      }
    }
    throw last ?? Exception('网络请求失败');
  }
}
