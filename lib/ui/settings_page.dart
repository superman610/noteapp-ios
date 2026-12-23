import 'package:flutter/material.dart';

import '../core/password_gate.dart';
import '../core/prefs.dart';

/// 设置页：七牛凭证、名单管理、模型配置、备份开关。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _domain = TextEditingController();
  final _bucket = TextEditingController();
  final _host = TextEditingController();
  final _ak = TextEditingController();
  final _sk = TextEditingController();
  final _llmBase = TextEditingController();
  final _llmModel = TextEditingController();
  final _llmKey = TextEditingController();
  final _llmPrompt = TextEditingController();
  bool _autoBackup = false;
  bool _loaded = false;
  bool _hasPassword = false;
  bool _hasRecoveryCode = false;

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
    _autoBackup = await Prefs.autoBackupEnabled();
    _hasPassword = await Prefs.hasPassword();
    _hasRecoveryCode = await Prefs.hasRecoveryCode();
    if (!mounted) return;
    setState(() => _loaded = true);
  }

  Future<void> _saveQiniu() async {
    await Prefs.save(_domain.text, _bucket.text, _host.text);
    await Prefs.saveKeys(_ak.text, _sk.text);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('七牛设置已保存')));
    }
  }

  Future<void> _saveLlm() async {
    await Prefs.saveLlm(_llmBase.text, _llmModel.text, _llmKey.text, _llmPrompt.text);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('模型设置已保存')));
    }
  }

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

  Future<void> _setupPassword() async {
    final pwd = await _twoPasswordDialog('设置操作密码');
    if (pwd == null) return;
    await Prefs.setPassword(pwd);
    final code = await Prefs.generateRecoveryCode();
    if (mounted) await PasswordGate.showRecoveryCodeDialog(context, code);
    if (mounted) setState(() {
      _hasPassword = true;
      _hasRecoveryCode = true;
    });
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
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 60),
              children: [
                _section('七牛上传', [
                  _field(_domain, '域名'),
                  _field(_bucket, '存储空间名'),
                  _field(_host, '上传地址'),
                  _field(_ak, 'AccessKey'),
                  _field(_sk, 'SecretKey'),
                  Align(
                    alignment: Alignment.centerRight,
                    child: OutlinedButton(onPressed: _saveQiniu, child: const Text('保存七牛')),
                  ),
                ]),
                _section('标题模型', [
                  _field(_llmBase, '接口地址'),
                  _field(_llmModel, '模型名'),
                  _field(_llmKey, '接口密钥'),
                  _field(_llmPrompt, '提示词（可留空）', maxLines: 3),
                  Align(
                    alignment: Alignment.centerRight,
                    child: OutlinedButton(onPressed: _saveLlm, child: const Text('保存模型')),
                  ),
                ]),
                _section('人员名单', [
                  _ListEditor(load: Prefs.people, save: Prefs.savePeople, hint: '加人员'),
                ]),
                _section('类型名单', [
                  _ListEditor(load: Prefs.types, save: Prefs.saveTypes, hint: '加类型'),
                ]),
                _section('位置名单', [
                  _ListEditor(load: Prefs.locations, save: Prefs.saveLocations, hint: '加位置关键词'),
                ]),
                _section('安全密码', [
                  ListTile(
                    title: const Text('操作密码'),
                    subtitle: Text(_hasPassword ? '已开启' : '未开启：删除、修改笔记前不需要密码'),
                  ),
                  if (_hasPassword) ...[
                    ListTile(
                      title: const Text('找回码'),
                      subtitle: Text(_hasRecoveryCode ? '已生成，请务必保存' : '未生成'),
                    ),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        OutlinedButton(onPressed: _changePassword, child: const Text('修改密码')),
                        OutlinedButton(onPressed: _regenRecoveryCode, child: const Text('重新生成找回码')),
                        OutlinedButton(onPressed: _clearPassword, child: const Text('清除密码')),
                      ],
                    ),
                  ] else
                    Align(
                      alignment: Alignment.centerRight,
                      child: OutlinedButton(onPressed: _setupPassword, child: const Text('设置密码')),
                    ),
                ]),
                _section('其他', [
                  SwitchListTile(
                    title: const Text('自动备份到云端'),
                    subtitle: const Text('保存后后台上传（同步流程待接入）'),
                    value: _autoBackup,
                    onChanged: (v) async {
                      await Prefs.setAutoBackupEnabled(v);
                      setState(() => _autoBackup = v);
                    },
                  ),
                ]),
              ],
            ),
    );
  }

  Widget _section(String title, List<Widget> children) {
    return Card(
      elevation: 1,
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            const SizedBox(height: 10),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _field(TextEditingController c, String label, {int maxLines = 1}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: c,
        maxLines: maxLines,
        decoration: InputDecoration(labelText: label),
      ),
    );
  }
}

/// 通用名单增删编辑。
class _ListEditor extends StatefulWidget {
  final Future<List<String>> Function() load;
  final Future<void> Function(List<String>) save;
  final String hint;

  const _ListEditor({required this.load, required this.save, required this.hint});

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
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _items
              .map((item) => Chip(
                    label: Text(item),
                    onDeleted: () => _remove(item),
                  ))
              .toList(),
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
