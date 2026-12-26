import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'crypto_util.dart';

/// 设置项本地存储。对齐安卓端 Prefs.java，键名和默认值保持一致。
/// 安卓用 SharedPreferences 同步读写，这边封装成异步，调用处 await。
class Prefs {
  Prefs._();
  static SharedPreferences? _sp;

  static Future<SharedPreferences> _spRef() async =>
      _sp ??= await SharedPreferences.getInstance();

  // ===== 七牛 =====
  static Future<String> domain() async =>
      (await _spRef()).getString('domain') ?? 'https://www.cckdn.cn/qn';

  static Future<String> bucket() async =>
      (await _spRef()).getString('bucket') ?? 'ymcool';

  static Future<String> uploadHost() async =>
      (await _spRef()).getString('upload_host') ?? 'https://up-z1.qiniup.com';

  static Future<String> ak() async =>
      (await _spRef()).getString('qiniu_ak') ?? '';

  static Future<String> sk() async =>
      (await _spRef()).getString('qiniu_sk') ?? '';

  static Future<bool> directMode() async {
    final a = await ak();
    final s = await sk();
    return a.trim().isNotEmpty && s.trim().isNotEmpty;
  }

  static Future<void> save(String domain, String bucket, String uploadHost) async {
    final sp = await _spRef();
    await sp.remove('token_url');
    await sp.setString('domain', domain.trim());
    await sp.setString('bucket', bucket.trim());
    await sp.setString('upload_host', uploadHost.trim());
  }

  static Future<void> saveKeys(String ak, String sk) async {
    final sp = await _spRef();
    await sp.setString('qiniu_ak', ak.trim());
    await sp.setString('qiniu_sk', sk.trim());
  }

  // ===== 微信 =====
  static Future<String> wechatAppId() async =>
      ((await _spRef()).getString('wechat_app_id') ?? '').trim();

  static Future<void> saveWechatAppId(String appId) async =>
      (await _spRef()).setString('wechat_app_id', appId.trim());

  // ===== 密码锁 =====
  static const _kPwdSalt = 'security_password_salt';
  static const _kPwdHash = 'security_password_hash';
  static const _kRecSalt = 'security_recovery_salt';
  static const _kRecHash = 'security_recovery_hash';
  static const _kLockOnLaunch = 'security_lock_on_launch';
  static const _kProtectEdit = 'security_protect_edit';

  static Future<bool> hasPassword() async =>
      (await _spRef()).getString(_kPwdHash)?.isNotEmpty ?? false;

  // 进应用时解锁。老用户没存过时：已有密码默认开，没密码默认关。
  static Future<bool> isLockOnLaunch() async {
    final sp = await _spRef();
    if (!sp.containsKey(_kLockOnLaunch)) return hasPassword();
    return sp.getBool(_kLockOnLaunch) ?? false;
  }

  // 删除/修改前校验。老用户没存过时：已有密码默认开，没密码默认关。
  static Future<bool> isProtectEdit() async {
    final sp = await _spRef();
    if (!sp.containsKey(_kProtectEdit)) return hasPassword();
    return sp.getBool(_kProtectEdit) ?? false;
  }

  static Future<void> setLockOnLaunch(bool v) async =>
      (await _spRef()).setBool(_kLockOnLaunch, v);

  static Future<void> setProtectEdit(bool v) async =>
      (await _spRef()).setBool(_kProtectEdit, v);

  static Future<void> setPassword(String password) async {
    final sp = await _spRef();
    final saltText = CryptoUtil.randomSaltBase64();
    final salt = base64Decode(saltText);
    final hash = CryptoUtil.sha256HexWithSalt(password, salt);
    await sp.setString(_kPwdSalt, saltText);
    await sp.setString(_kPwdHash, hash);
  }

  static Future<bool> verifyPassword(String password) async =>
      _verify(_kPwdHash, _kPwdSalt, password);

  static Future<bool> hasRecoveryCode() async =>
      (await _spRef()).getString(_kRecHash)?.isNotEmpty ?? false;

  static Future<String> generateRecoveryCode() async {
    final sp = await _spRef();
    final code = CryptoUtil.generateRecoveryCode();
    final saltText = CryptoUtil.randomSaltBase64();
    final hash =
        CryptoUtil.sha256HexWithSalt(code, base64Decode(saltText));
    await sp.setString(_kRecSalt, saltText);
    await sp.setString(_kRecHash, hash);
    return code;
  }

  static Future<bool> verifyRecoveryCode(String code) async {
    final normalized = code.replaceAll(RegExp(r'\D+'), '');
    if (normalized.length != 8) return false;
    return _verify(_kRecHash, _kRecSalt, normalized);
  }

  static Future<void> clearPassword() async {
    final sp = await _spRef();
    for (final k in [_kPwdSalt, _kPwdHash, _kRecSalt, _kRecHash]) {
      await sp.remove(k);
    }
    await sp.setBool(_kLockOnLaunch, false);
    await sp.setBool(_kProtectEdit, false);
  }

  static Future<bool> _verify(
      String hashKey, String saltKey, String secret) async {
    final sp = await _spRef();
    final savedHash = sp.getString(hashKey) ?? '';
    final saltText = sp.getString(saltKey) ?? '';
    if (savedHash.isEmpty || saltText.isEmpty || secret.isEmpty) {
      return false;
    }
    try {
      final salt = base64Decode(saltText);
      final inputHash = CryptoUtil.sha256HexWithSalt(secret, salt);
      return inputHash == savedHash;
    } catch (_) {
      return false;
    }
  }

  static Future<Map<String, String>?> securityBackupJson() async {
    if (!await hasPassword()) return null;
    final sp = await _spRef();
    return {
      'passwordHash': sp.getString(_kPwdHash) ?? '',
      'passwordSalt': sp.getString(_kPwdSalt) ?? '',
      'recoveryHash': sp.getString(_kRecHash) ?? '',
      'recoverySalt': sp.getString(_kRecSalt) ?? '',
      'lockOnLaunch': (await isLockOnLaunch()) ? '1' : '0',
      'protectEdit': (await isProtectEdit()) ? '1' : '0',
    };
  }

  static Future<void> applySecurityBackup(Map<String, dynamic>? o) async {
    if (o == null) {
      await clearPassword();
      return;
    }
    final pwdHash = (o['passwordHash'] as String? ?? '');
    final pwdSalt = (o['passwordSalt'] as String? ?? '');
    if (pwdHash.isEmpty || pwdSalt.isEmpty) {
      await clearPassword();
      return;
    }
    final sp = await _spRef();
    await sp.setString(_kPwdHash, pwdHash);
    await sp.setString(_kPwdSalt, pwdSalt);
    await sp.setString(_kRecHash, o['recoveryHash'] as String? ?? '');
    await sp.setString(_kRecSalt, o['recoverySalt'] as String? ?? '');
    await sp.setBool(_kLockOnLaunch, o['lockOnLaunch'] != '0');
    await sp.setBool(_kProtectEdit, o['protectEdit'] != '0');
  }

  // ===== 标题模型 =====
  static Future<String> llmBase() async =>
      ((await _spRef()).getString('llm_base') ?? '').trim();

  static Future<String> llmModel() async {
    final m = ((await _spRef()).getString('llm_model') ?? '').trim();
    return m.isEmpty ? 'deepseek-chat' : m;
  }

  static Future<String> llmKey() async =>
      ((await _spRef()).getString('llm_key') ?? '').trim();

  static Future<String> llmPrompt() async =>
      (await _spRef()).getString('llm_prompt') ?? '';

  static Future<bool> llmEnabled() async =>
      (await llmBase()).isNotEmpty && (await llmKey()).isNotEmpty;

  static Future<void> saveLlm(
      String base, String model, String key, String prompt) async {
    final sp = await _spRef();
    await sp.setString('llm_base', base.trim());
    await sp.setString('llm_model', model.trim());
    await sp.setString('llm_key', key.trim());
    await sp.setString('llm_prompt', prompt);
  }

  // ===== 自动备份 =====
  static Future<bool> autoBackupEnabled() async =>
      (await _spRef()).getBool('auto_backup_enabled') ?? false;

  static Future<void> setAutoBackupEnabled(bool enabled) async =>
      (await _spRef()).setBool('auto_backup_enabled', enabled);

  static Future<int> lastAutoBackupAt() async =>
      (await _spRef()).getInt('last_auto_backup_at') ?? 0;

  static Future<void> markAutoBackupAt(int time) async =>
      (await _spRef()).setInt('last_auto_backup_at', time);

  // ===== 名单：人员 / 类型 / 位置 =====
  static List<String> _decodeList(String? json) {
    final list = <String>[];
    if (json == null) return list;
    try {
      final arr = jsonDecode(json) as List;
      for (final e in arr) {
        final t = e.toString().trim();
        if (t.isNotEmpty && !list.contains(t)) list.add(t);
      }
    } catch (_) {}
    return list;
  }

  static Future<List<String>> people() async =>
      _decodeList((await _spRef()).getString('people_list'));

  static Future<void> savePeople(List<String> people) async {
    final arr = people.where((e) => e.trim().isNotEmpty).map((e) => e.trim());
    await (await _spRef()).setString('people_list', jsonEncode(arr.toList()));
  }

  static Future<void> addPerson(String name) async {
    final t = name.trim();
    if (t.isEmpty) return;
    final list = await people();
    if (!list.contains(t)) {
      list.add(t);
      await savePeople(list);
    }
  }

  static Future<void> removePerson(String name) async {
    final list = await people();
    list.remove(name);
    await savePeople(list);
  }

  static Future<List<String>> types() async {
    final sp = await _spRef();
    if (!sp.containsKey('types_list')) return ['巡检', '报修'];
    final list = _decodeList(sp.getString('types_list'));
    if (list.isEmpty) return ['巡检', '报修'];
    return list;
  }

  static Future<void> saveTypes(List<String> types) async {
    final arr = types.where((e) => e.trim().isNotEmpty).map((e) => e.trim());
    await (await _spRef()).setString('types_list', jsonEncode(arr.toList()));
  }

  static Future<void> addType(String type) async {
    final t = type.trim();
    if (t.isEmpty) return;
    final list = await types();
    if (!list.contains(t)) {
      list.add(t);
      await saveTypes(list);
    }
  }

  static Future<void> removeType(String type) async {
    final list = await types();
    list.remove(type);
    await saveTypes(list);
  }

  static Future<List<String>> locations() async =>
      _decodeList((await _spRef()).getString('locations_list'));

  static Future<void> saveLocations(List<String> locations) async {
    final arr = locations.where((e) => e.trim().isNotEmpty).map((e) => e.trim());
    await (await _spRef())
        .setString('locations_list', jsonEncode(arr.toList()));
  }

  static Future<void> addLocation(String location) async {
    final t = location.trim();
    if (t.isEmpty) return;
    final list = await locations();
    if (!list.contains(t)) {
      list.add(t);
      await saveLocations(list);
    }
  }

  static Future<void> removeLocation(String location) async {
    final list = await locations();
    list.remove(location);
    await saveLocations(list);
  }

  // ===== 上一轮同步没拉下来的云端编号 =====
  static Future<List<String>> failedKeys() async =>
      _decodeList((await _spRef()).getString('failed_sync_keys'));

  static Future<bool> isFailedKey(String key) async {
    if (key.isEmpty) return false;
    return (await failedKeys()).contains(key);
  }

  static Future<void> markFailedKeys(List<String> keys) async {
    if (keys.isEmpty) return;
    final list = await failedKeys();
    for (final k in keys) {
      if (k.isNotEmpty && !list.contains(k)) list.add(k);
    }
    await (await _spRef()).setString('failed_sync_keys', jsonEncode(list));
  }

  /// 本轮正文已经成功拉下来了，把这条从失败清单里摘掉，下一轮正常归并。
  static Future<void> removeFailedKeys(List<String> keys) async {
    if (keys.isEmpty) return;
    final list = await failedKeys();
    final before = list.length;
    list.removeWhere((k) => keys.contains(k));
    if (list.length == before) return;
    await (await _spRef()).setString('failed_sync_keys', jsonEncode(list));
  }

  static Future<void> clearFailedKeys() async =>
      (await _spRef()).remove('failed_sync_keys');
}
