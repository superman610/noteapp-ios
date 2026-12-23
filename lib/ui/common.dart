import 'package:flutter/material.dart';

import '../models/note.dart';

/// 安卓版配色：主蓝 #1677FF，深蓝 #0958D9，页面背景 #F4F6F8，卡片白。
const Color kPrimaryBlue = Color(0xFF1677FF);
const Color kPrimaryDark = Color(0xFF0958D9);
const Color kPageBackground = Color(0xFFF4F6F8);
const Color kTextMain = Color(0xFF1F2329);
const Color kTextSub = Color(0xFF646A73);

/// 状态角标文案和底色。对齐安卓端 NoteListAdapter。
class StatusBadge {
  static String text(Note n) {
    switch (n.status) {
      case 1:
        return '上传中';
      case 2:
        return '已上传';
      case 3:
        return '上传失败';
      default:
        return '本地';
    }
  }

  static Color color(Note n) {
    switch (n.status) {
      case 2:
        return Colors.green;
      case 1:
        return Colors.orange;
      case 3:
        return Colors.red;
      default:
        return Colors.grey;
    }
  }

  static Widget chip(Note n) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color(n).withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text(n),
        style: TextStyle(fontSize: 11, color: color(n)),
      ),
    );
  }
}

/// 列表第二行：类型 · 日期 · 位置 · 人员 · 照片数。
String metaLine(Note n) {
  final parts = <String>[n.type, n.dateText()];
  if (n.location.trim().isNotEmpty) parts.add(n.location.trim());
  final people = n.peopleText();
  if (people.isNotEmpty) parts.add(people);
  parts.add('${n.countPhotos()} 张照片');
  return parts.join(' · ');
}

/// 正文摘要：优先图文块里的文字，去掉图片占位。
String bodyPreview(Note n) {
  final texts = <String>[];
  for (final b in n.blocks) {
    if (b.type == 'text' && b.text.trim().isNotEmpty) {
      texts.add(b.text.trim());
    }
  }
  if (texts.isEmpty && n.body.trim().isNotEmpty) return n.body.trim();
  return texts.join('\n');
}

/// 空列表提示。
class EmptyHint extends StatelessWidget {
  final String text;
  const EmptyHint({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          text,
          style: TextStyle(color: Colors.grey[600], fontSize: 15),
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}
