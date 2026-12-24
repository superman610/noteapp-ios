import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/prefs.dart';

/// 操作前的密码验证门禁。对齐安卓端 PasswordGate.java：
/// 没设密码直接放行；设了密码先弹密码框，可走“忘记密码 → 找回码 → 重置新密码”。
class PasswordGate {
  PasswordGate._();

  /// 需要密码时弹出验证框；通过返回 true，取消或失败返回 false。
  static Future<bool> require(
    BuildContext context, {
    String message = '删除或修改笔记前，请先输入密码。',
    bool showForgot = true,
    bool checkEditProtect = true,
  }) async {
    if (!await Prefs.hasPassword()) return true;
    if (checkEditProtect && !await Prefs.isProtectEdit()) return true;
    if (!context.mounted) return false;
    return _passwordDialog(context, message, showForgot);
  }

  static Future<bool> _passwordDialog(
      BuildContext context, String message, bool showForgot) async {
    final ctrl = TextEditingController();
    final error = ValueNotifier<String?>(null);
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('密码验证'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(message, style: TextStyle(color: Colors.grey[700], fontSize: 13)),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(hintText: '请输入密码'),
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
          if (showForgot)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'forgot'),
              child: const Text('忘记密码'),
            ),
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

    if (result == 'forgot') {
      if (!context.mounted) return false;
      return _recoveryDialog(context);
    }
    return result == true;
  }

  static Future<bool> _recoveryDialog(BuildContext context) async {
    final ctrl = TextEditingController();
    final error = ValueNotifier<String?>(null);
    final hasCode = await Prefs.hasRecoveryCode();
    if (!hasCode) {
      if (!context.mounted) return false;
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('还没有找回码'),
          content: const Text('这台手机还没有生成找回码。请先到“设置 → 安全密码”里生成找回码；如果现在连密码也不记得，只能清除应用数据后重新设置。'),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('知道了'))],
        ),
      );
      return false;
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('用找回码重置'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('输入设置密码时保存的 8 位找回码。', style: TextStyle(fontSize: 13)),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              keyboardType: TextInputType.number,
              autofocus: true,
              decoration: const InputDecoration(hintText: '输入 8 位找回码'),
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
              if (await Prefs.verifyRecoveryCode(ctrl.text)) {
                Navigator.pop(ctx, true);
              } else {
                error.value = '找回码不正确';
                ctrl.clear();
              }
            },
            child: const Text('下一步'),
          ),
        ],
      ),
    );

    if (ok != true || !context.mounted) return false;
    return _resetPasswordDialog(context);
  }

  static Future<bool> _resetPasswordDialog(BuildContext context) async {
    final first = TextEditingController();
    final second = TextEditingController();
    final error = ValueNotifier<String?>(null);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重置密码'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('找回码验证通过，请设置新的操作密码。', style: TextStyle(fontSize: 13)),
            const SizedBox(height: 12),
            TextField(
              controller: first,
              obscureText: true,
              decoration: const InputDecoration(hintText: '输入新密码（至少 4 位）'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: second,
              obscureText: true,
              decoration: const InputDecoration(hintText: '再输入一次新密码'),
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
            child: const Text('重置并继续'),
          ),
        ],
      ),
    );

    if (ok != true) return false;
    await Prefs.setPassword(first.text);
    return true;
  }

  /// 生成找回码后弹一次显示（格式化 4 位 + 4 位），可复制。
  static Future<void> showRecoveryCodeDialog(
      BuildContext context, String code) async {
    if (code.length != 8) return;
    final formatted = '${code.substring(0, 4)} ${code.substring(4)}';
    if (!context.mounted) return;
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('找回码只显示一次'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('请把下面这组 8 位找回码抄下来或截图保存：', style: TextStyle(fontSize: 13)),
            const SizedBox(height: 12),
            Text(formatted,
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: 2)),
            const SizedBox(height: 10),
            const Text('忘记密码时，用它可以重置密码。', style: TextStyle(fontSize: 12, color: Colors.grey)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: formatted));
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('找回码已复制')));
            },
            child: const Text('复制找回码'),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('我已保存')),
        ],
      ),
    );
  }
}
