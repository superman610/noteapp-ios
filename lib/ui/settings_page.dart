import 'package:flutter/material.dart';

import '../cloud/llm_client.dart';
import '../core/app_log.dart';
import '../core/cleanup.dart';
import '../core/cloud_sync.dart';
import '../core/password_gate.dart';
import '../core/prefs.dart';
import '../core/settings_backup.dart';
import '../core/share_helper.dart';
import 'common.dart';

/// 设置页：左侧菜单切换，右侧分区内容，对齐安卓端 SettingsActivity。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  String _section = 'qiniu';

  final _domain = TextEditingController();
  final _bucket = TextEditingController();
  final _host = TextEditingController();
  final _ak = TextEditingController();
  final _sk = TextEditingController();
  final _llmBase = TextEditingController();
  final _llmModel = TextEditingController();
  final _llmKey = TextEditingController();
  final _llmPrompt = TextEditingController();

  bool _loaded = false;
  bool _hasPassword = false;
  bool _hasRecoveryCode = false;
  bool _lockOnLaunch = false;
  bool _protectEdit = false;

  bool _autoBackupEnabled = false;
  bool _backupBusy = false;
  String _backupMsg = '';

  String _llmStatus = '还没填写模型接口和密钥。';
  bool _llmTesting = false;
  String _logText = '';
  bool _logLoading = false;

  static const _navItems = [
    ('qiniu', '七牛上传'),
    ('backup', '云端备份'),
    ('types', '笔记类型'),
    ('people', '常用人员'),
    ('locations', '位置信息'),
    ('log', '运行日志'),
    ('security', '安全密码'),
    ('llm', '标题模型'),
    ('about', '关于'),
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _domain.text = await Prefs.domain();
    _bucket.text = await Prefs.bucket();
    _host.text = await Prefs.uploadHost();
    _ak.text = await Prefs.ak();
    _sk.text = await Prefs.sk();
    _llmBase.text = await Prefs.llmBase();
    _llmModel.text = await Prefs.llmModel();
    _llmKey.text = await Prefs.llmKey();
    _llmPrompt.text = await Prefs.llmPrompt();
    _hasPassword = await Prefs.hasPassword();
    _hasRecoveryCode = await Prefs.hasRecoveryCode();
    _lockOnLaunch = await Prefs.isLockOnLaunch();
    _protectEdit = await Prefs.isProtectEdit();
    _autoBackupEnabled = await Prefs.autoBackupEnabled();
    if (!mounted) return;
    setState(() => _loaded = true);
    if (_section == 'log') _refreshLog();
  }

  // ===== 七牛 =====

  Future<void> _saveQiniu() async {
    await Prefs.save(_domain.text, _bucket.text, _host.text);
    await Prefs.saveKeys(_ak.text, _sk.text);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('七牛设置已保存')));
    }
  }

  // ===== 云端备份 / 恢复 =====

  Future<void> _toggleAutoBackup(bool v) async {
    await Prefs.setAutoBackupEnabled(v);
    setState(() => _autoBackupEnabled = v);
    if (v) await SettingsBackup.autoBackupIfNeeded();
  }

  Future<void> _backupNow() async {
    setState(() {
      _backupBusy = true;
      _backupMsg = '正在备份…';
    });
    try {
      final msg = await SettingsBackup.backupSettings();
      if (mounted) setState(() => _backupMsg = msg);
    } catch (e) {
      if (mounted) setState(() => _backupMsg = '备份失败：$e');
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  Future<void> _restoreNow() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('从云端恢复'),
        content: const Text('恢复会用云端备份的设置覆盖本机的七牛信息、人员、类型、位置、密码锁和模型配置，换手机时用。确认继续？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('继续')),
        ],
      ),
    );
    if (confirm != true) return;

    setState(() {
      _backupBusy = true;
      _backupMsg = '正在恢复…';
    });
    try {
      final msg = await SettingsBackup.restoreSettings();
      _domain.text = await Prefs.domain();
      _bucket.text = await Prefs.bucket();
      _host.text = await Prefs.uploadHost();
      await CloudSync.sync();
      if (mounted) setState(() => _backupMsg = msg);
    } catch (e) {
      if (mounted) setState(() => _backupMsg = '恢复失败：$e');
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  Future<void> _cleanCache() async {
    setState(() {
      _backupBusy = true;
      _backupMsg = '正在清理缓存…';
    });
    try {
      final n = await Cleanup.cleanOrphanCache();
      if (mounted) {
        setState(() => _backupMsg = n > 0 ? '已清掉 $n 张没被引用的缓存照片' : '没有需要清理的缓存照片');
      }
    } catch (e) {
      if (mounted) setState(() => _backupMsg = '清理失败：$e');
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  // ===== 模型 =====

  Future<void> _saveLlm() async {
    await Prefs.saveLlm(_llmBase.text, _llmModel.text, _llmKey.text, _llmPrompt.text);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('模型设置已保存')));
    }
  }

  Future<void> _testLlm() async {
    setState(() {
      _llmTesting = true;
      _llmStatus = '正在连接…';
    });
    try {
      final reply = await LlmClient.testConnection(_llmBase.text, _llmModel.text, _llmKey.text);
      if (mounted) setState(() => _llmStatus = '连接成功：$reply');
    } catch (e) {
      if (mounted) setState(() => _llmStatus = '连接失败：$e');
    } finally {
      if (mounted) setState(() => _llmTesting = false);
    }
  }

  // ===== 日志 =====

  Future<void> _refreshLog() async {
    setState(() => _logLoading = true);
    final text = await AppLog.instance.readText();
    if (!mounted) return;
    setState(() {
      _logText = text;
      _logLoading = false;
    });
  }

  Future<void> _shareLog() async {
    if (_logText.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('还没有日志可分享')));
      return;
    }
    await ShareHelper.shareText(_logText, subject: '工作笔记运行日志');
  }

  Future<void> _clearLog() async {
    await AppLog.instance.clear();
    await _refreshLog();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('日志已清空')));
    }
  }

  // ===== 安全密码 =====

  Future<bool> _verifyCurrent() async {
    final ctrl = TextEditingController();
    final error = ValueNotifier<String?>(null);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('验证当前密码'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: ctrl,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(hintText: '请输入当前密码'),
            ),
            ValueListenableBuilder<String?>(
              valueListenable: error,
              builder: (_, e, __) => e == null
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(e, style: const TextStyle(color: Colors.red, fontSize: 12)),
                    ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          TextButton(
            onPressed: () async {
              if (await Prefs.verifyPassword(ctrl.text)) {
                Navigator.pop(ctx, true);
              } else {
                error.value = '密码不正确';
                ctrl.clear();
              }
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<String?> _twoPasswordDialog(String title) async {
    final first = TextEditingController();
    final second = TextEditingController();
    final error = ValueNotifier<String?>(null);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: first,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(hintText: '输入密码（至少 4 位）'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: second,
              obscureText: true,
              decoration: const InputDecoration(hintText: '再输入一次'),
            ),
            ValueListenableBuilder<String?>(
              valueListenable: error,
              builder: (_, e, __) => e == null
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(e, style: const TextStyle(color: Colors.red, fontSize: 12)),
                    ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          TextButton(
            onPressed: () {
              final f = first.text;
              if (f.length < 4) {
                error.value = '密码至少要 4 位';
                return;
              }
              if (f.length > 32) {
                error.value = '密码最长 32 位';
                return;
              }
              if (f != second.text) {
                error.value = '两次输入的密码不一致';
                return;
              }
              Navigator.pop(ctx, true);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (ok == true) return first.text;
    return null;
  }

  /// 确保已有密码；没有就走设置流程（同时生成找回码）。成功返回 true。
  Future<bool> _ensurePassword() async {
    if (await Prefs.hasPassword()) return true;
    final pwd = await _twoPasswordDialog('设置操作密码');
    if (pwd == null) return false;
    await Prefs.setPassword(pwd);
    final code = await Prefs.generateRecoveryCode();
    await Prefs.setLockOnLaunch(true);
    await Prefs.setProtectEdit(true);
    if (mounted) await PasswordGate.showRecoveryCodeDialog(context, code);
    if (mounted) setState(() {
      _hasPassword = true;
      _hasRecoveryCode = true;
      _lockOnLaunch = true;
      _protectEdit = true;
    });
    return true;
  }

  Future<void> _onToggleLaunch(bool v) async {
    if (v) {
      if (!await _ensurePassword()) {
        if (mounted) setState(() {});
        return;
      }
      await Prefs.setLockOnLaunch(true);
    } else {
      await Prefs.setLockOnLaunch(false);
    }
    if (mounted) setState(() => _lockOnLaunch = v);
  }

  Future<void> _onToggleEdit(bool v) async {
    if (v) {
      if (!await _ensurePassword()) {
        if (mounted) setState(() {});
        return;
      }
      await Prefs.setProtectEdit(true);
    } else {
      await Prefs.setProtectEdit(false);
    }
    if (mounted) setState(() => _protectEdit = v);
  }

  Future<void> _changePassword() async {
    if (!await _verifyCurrent()) return;
    final pwd = await _twoPasswordDialog('修改操作密码');
    if (pwd == null) return;
    await Prefs.setPassword(pwd);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('密码已修改')));
    }
  }

  Future<void> _clearPassword() async {
    if (!await _verifyCurrent()) return;
    await Prefs.clearPassword();
    if (mounted) setState(() {
      _hasPassword = false;
      _hasRecoveryCode = false;
      _lockOnLaunch = false;
      _protectEdit = false;
    });
  }

  Future<void> _regenRecoveryCode() async {
    if (!await _verifyCurrent()) return;
    final code = await Prefs.generateRecoveryCode();
    if (mounted) await PasswordGate.showRecoveryCodeDialog(context, code);
    if (mounted) setState(() => _hasRecoveryCode = true);
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return Scaffold(
      body: SafeArea(
        top: true,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildNav(),
            Expanded(
              child: Container(
                color: kPageBackground,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(14),
                  child: KeyedSubtree(
                  key: ValueKey(_section),
                  child: _buildSection(),
                ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNav() {
    return Container(
      width: 118,
      color: const Color(0xFFF2F3F5),
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(8, 10, 8, 10),
            child: Text('设置', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: kTextMain)),
          ),
          for (final (id, label) in _navItems) _navButton(id, label),
          const Spacer(),
          const Padding(
            padding: EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Text('工作笔记', style: TextStyle(fontSize: 11, color: kTextSub)),
          ),
        ],
      ),
    );
  }

  Widget _navButton(String id, String label) {
    final active = _section == id;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: active ? Colors.white : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          onTap: () {
            setState(() => _section = id);
            if (id == 'log') _refreshLog();
          },
          child: Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            alignment: Alignment.centerLeft,
            decoration: active
                ? BoxDecoration(borderRadius: BorderRadius.circular(6), border: Border.all(color: kPrimaryBlue, width: 1))
                : null,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14,
                color: active ? kPrimaryBlue : kTextMain,
                fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSection() {
    switch (_section) {
      case 'qiniu':
        return _qiniuSection();
      case 'backup':
        return _backupSection();
      case 'types':
        return _cardSection('笔记类型',
            hint: '这里保存的类型，写笔记时会直接出现在类型选择里。',
            child: const _ListEditor(key: ValueKey('types'), load: Prefs.types, save: Prefs.saveTypes, hint: '输入类型名称，例如：巡检、报修'));
      case 'people':
        return _cardSection('常用人员',
            hint: '这里保存的人，写笔记时可以直接勾选。临时人员可以在笔记编辑页临时添加。',
            child: const _ListEditor(key: ValueKey('people'), load: Prefs.people, save: Prefs.savePeople, hint: '输入人员姓名'));
      case 'locations':
        return _cardSection('位置信息',
            hint: '这里只填关键字和区域名（如百家店、车位、幼儿园、公区），房号车位号不用录。',
            child: const _ListEditor(key: ValueKey('locations'), load: Prefs.locations, save: Prefs.saveLocations, hint: '例如：百家店、车位、幼儿园、公区'));
      case 'log':
        return _logSection();
      case 'security':
        return _securitySection();
      case 'llm':
        return _llmSection();
      case 'about':
        return _aboutSection();
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _cardSection(String title, {String? hint, required Widget child}) {
    return Card(
      elevation: 1,
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
            if (hint != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(hint, style: const TextStyle(fontSize: 12, color: kTextSub)),
              ),
            const SizedBox(height: 10),
            child,
          ],
        ),
      ),
    );
  }

  Widget _qiniuSection() {
    return Card(
      elevation: 1,
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('七牛上传设置', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
            const SizedBox(height: 12),
            _label('访问域名'),
            _field(_domain, '如 https://www.cckdn.cn/qn'),
            const SizedBox(height: 12),
            _label('七牛空间名'),
            _field(_bucket, '存储空间名'),
            const SizedBox(height: 12),
            _label('上传地址'),
            _field(_host, '默认 https://up-z1.qiniup.com，一般不用改'),
            const SizedBox(height: 16),
            _label('七牛 AccessKey / SecretKey（必填）'),
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text('只使用手机直连七牛，AK/SK 只保存在这台手机里，不要把安装包或手机借给别人。',
                  style: TextStyle(fontSize: 12, color: kTextSub)),
            ),
            const SizedBox(height: 8),
            _field(_ak, '七牛 AccessKey'),
            const SizedBox(height: 8),
            _field(_sk, '七牛 SecretKey', obscure: true),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                onPressed: _saveQiniu,
                child: const Text('保存七牛设置', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _backupSection() {
    return Card(
      elevation: 1,
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('云端备份', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('把七牛信息、常用人员、类型、位置、密码锁和模型配置备份到七牛；换手机或重装后，填同一对七牛 AK/SK，再点“从云端恢复”就能拿回来。笔记和备忘正文会在进首页时自动同步。',
                  style: TextStyle(fontSize: 12, color: kTextSub)),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('自动备份设置', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: Text('每 30 分钟把设置静默备份到七牛', style: TextStyle(fontSize: 12, color: kTextSub)),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: _autoBackupEnabled,
                  onChanged: _backupBusy ? null : _toggleAutoBackup,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _backupBusy ? null : _backupNow,
                    child: buttonLabel('立即备份设置'),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: FilledButton(
                    onPressed: _backupBusy ? null : _restoreNow,
                    child: buttonLabel('从云端恢复'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: _backupBusy ? null : _cleanCache,
                child: buttonLabel('清理未引用的缓存照片'),
              ),
            ),
            if (_backupMsg.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(_backupMsg, style: const TextStyle(fontSize: 12, color: kTextMain)),
              ),
          ],
        ),
      ),
    );
  }

  Widget _logSection() {
    return Card(
      elevation: 1,
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('运行日志', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('这里记录上传、云端恢复、分享、保存和报错。日志只保存在这台手机上；出问题时可以点“分享日志”发给维护人员。',
                  style: TextStyle(fontSize: 12, color: kTextSub)),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(onPressed: _refreshLog, child: buttonLabel('刷新')),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: FilledButton(onPressed: _shareLog, child: buttonLabel('分享日志')),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: OutlinedButton(
                    onPressed: _clearLog,
                    child: buttonLabel('清空', color: Colors.red),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              height: 380,
              padding: const EdgeInsets.all(10),
              color: Colors.white,
              decoration: BoxDecoration(border: Border.all(color: const Color(0xFFE5E6EB)), borderRadius: BorderRadius.circular(8)),
              child: _logLoading
                  ? const Center(child: CircularProgressIndicator())
                  : SingleChildScrollView(
                      child: SelectableText(_logText, style: const TextStyle(fontSize: 11, fontFamily: 'monospace', color: kTextMain)),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _switchRow({
    required bool value,
    required String title,
    required String desc,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                const SizedBox(height: 2),
                Text(desc, style: const TextStyle(fontSize: 12, color: kTextSub)),
              ],
            ),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }

  Widget _securitySection() {
    return Card(
      elevation: 1,
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('安全密码', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('两道密码可以分别开关：进应用解锁管的是打开 App 这一步，删改校验管的是删除、修改笔记或备忘这一步。两道共用同一套密码；设置密码时会生成一组 8 位找回码，忘记密码时可以用它重置。',
                  style: TextStyle(fontSize: 12, color: kTextSub)),
            ),
            const SizedBox(height: 12),
            _switchRow(
              value: _lockOnLaunch,
              title: '进应用时解锁',
              desc: '打开工作笔记前需要先输入密码。',
              onChanged: _onToggleLaunch,
            ),
            _switchRow(
              value: _protectEdit,
              title: '删改笔记前校验',
              desc: '删除或修改笔记、备忘前需要先输入密码。',
              onChanged: _onToggleEdit,
            ),
            const SizedBox(height: 10),
            if (_hasPassword) ...[
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  OutlinedButton(onPressed: _changePassword, child: const Text('修改密码')),
                  OutlinedButton(onPressed: _regenRecoveryCode, child: const Text('生成找回码')),
                  OutlinedButton(
                    onPressed: _clearPassword,
                    child: const Text('关闭全部保护', style: TextStyle(color: Colors.red)),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(_hasRecoveryCode ? '找回码已生成，请务必保存。' : '还没有找回码，建议现在生成。',
                  style: const TextStyle(fontSize: 12, color: kTextSub)),
            ] else ...[
              const Text('打开上面任一开关，先设置密码并把找回码保存好。',
                  style: TextStyle(fontSize: 12, color: kTextSub)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _llmSection() {
    return Card(
      elevation: 1,
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('标题提炼模型', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('填写兼容 OpenAI 接口的模型地址、模型名和密钥后，写笔记时会自动把正文提炼成短事项放进标题；接口失败或没填时，自动用本地规则裁剪标题。',
                  style: TextStyle(fontSize: 12, color: kTextSub)),
            ),
            const SizedBox(height: 12),
            _label('接口地址'),
            _field(_llmBase, 'https://api.deepseek.com'),
            const SizedBox(height: 12),
            _label('模型名'),
            _field(_llmModel, 'deepseek-chat'),
            const SizedBox(height: 12),
            _label('密钥'),
            _field(_llmKey, 'sk- 开头的密钥', obscure: true),
            const SizedBox(height: 12),
            _label('提炼提示词（可留空）'),
            _field(_llmPrompt, '留空用内置提示词', maxLines: 4),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(onPressed: _saveLlm, child: const Text('保存模型设置', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold))),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: OutlinedButton(
                onPressed: _llmTesting ? null : _testLlm,
                child: Text(_llmTesting ? '连接中…' : '测试连接'),
              ),
            ),
            const SizedBox(height: 10),
            Text(_llmStatus, style: const TextStyle(fontSize: 12, color: kTextSub)),
            const SizedBox(height: 12),
            const Text('每次提炼只发这一条笔记的正文，不发送其他笔记；接口走网络，没网或接口报错时标题退回本地规则。',
                style: TextStyle(fontSize: 12, color: kTextSub)),
          ],
        ),
      ),
    );
  }

  Widget _aboutSection() {
    return Card(
      elevation: 1,
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(color: kPrimaryBlue, borderRadius: BorderRadius.circular(16)),
              child: const Center(child: Text('笔', style: TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.bold))),
            ),
            const SizedBox(height: 12),
            const Text('工作笔记', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: kTextMain)),
            const SizedBox(height: 6),
            const Text('版本 1.8.76+96', style: TextStyle(fontSize: 13, color: kTextSub)),
            const SizedBox(height: 20),
            const Divider(color: Color(0xFFE5E6EB)),
            const SizedBox(height: 16),
            const Text('用于巡检、报修、现场记录和图文分享的个人工作笔记工具。支持照片混排、七牛云直传、照片分享和运行日志。',
                style: TextStyle(fontSize: 14, color: kTextMain, height: 1.6)),
            const SizedBox(height: 18),
            const Text('云码酷 CCKDN 出品', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: kPrimaryBlue)),
            const SizedBox(height: 6),
            const Text('Copyright © 2026 云码酷 CCKDN. 保留所有权利。', style: TextStyle(fontSize: 12, color: kTextSub)),
          ],
        ),
      ),
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: kTextMain)),
      );

  Widget _field(TextEditingController c, String hint, {bool obscure = false, int maxLines = 1}) {
    return TextField(
      controller: c,
      obscureText: obscure,
      maxLines: obscure ? 1 : maxLines,
      decoration: InputDecoration(
        hintText: hint,
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        contentPadding: const EdgeInsets.all(12),
      ),
    );
  }
}

/// 通用名单增删编辑。
class _ListEditor extends StatefulWidget {
  final Future<List<String>> Function() load;
  final Future<void> Function(List<String>) save;
  final String hint;

  const _ListEditor({super.key, required this.load, required this.save, required this.hint});

  @override
  State<_ListEditor> createState() => _ListEditorState();
}

class _ListEditorState extends State<_ListEditor> {
  List<String> _items = [];
  final _ctrl = TextEditingController();
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _items = await widget.load();
    if (!mounted) return;
    setState(() {
      _loaded = true;
    });
  }

  Future<void> _add() async {
    final t = _ctrl.text.trim();
    if (t.isEmpty) return;
    if (!_items.contains(t)) _items.add(t);
    await widget.save(_items);
    _ctrl.clear();
    setState(() {});
  }

  Future<void> _remove(String item) async {
    _items.remove(item);
    await widget.save(_items);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox(height: 30, child: Center(child: CircularProgressIndicator()));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_items.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Text('暂无内容，可在下方添加。', style: TextStyle(color: kTextSub, fontSize: 13)),
          ),
        ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: _items.length,
          onReorder: (oldIndex, newIndex) {
            setState(() {
              if (newIndex > oldIndex) newIndex--;
              final item = _items.removeAt(oldIndex);
              _items.insert(newIndex, item);
            });
            widget.save(_items);
          },
          itemBuilder: (_, i) {
            final item = _items[i];
            return ListTile(
              key: ValueKey(item),
              dense: true,
              leading: const Icon(Icons.drag_handle, color: Colors.grey),
              title: Text(item),
              trailing: IconButton(
                onPressed: () => _remove(item),
                icon: const Icon(Icons.close, color: Colors.grey),
              ),
            );
          },
        ),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _ctrl,
                decoration: InputDecoration(hintText: widget.hint),
                onSubmitted: (_) => _add(),
              ),
            ),
            IconButton(onPressed: _add, icon: const Icon(Icons.add)),
          ],
        ),
      ],
    );
  }
}
