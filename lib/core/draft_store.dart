import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/block.dart';

/// 一条本地草稿。对齐安卓端 DraftStore.Draft。
class Draft {
  String draftId = '';
  String title = '';
  String location = '';
  String type = '巡检';
  int eventTime = DateTime.now().millisecondsSinceEpoch;
  List<String> people = [];
  List<Block> blocks = [];
  int savedAt = DateTime.now().millisecondsSinceEpoch;
}

/// 草稿箱：草稿以 json 文件存在应用文档目录的 drafts 子目录。
/// 只在新建笔记时存草稿；编辑已有笔记不进草稿箱。
class DraftStore {
  DraftStore._();

  static Future<Directory> _dir() async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'drafts'));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  static Future<List<Draft>> list() async {
    final dir = await _dir();
    final drafts = <Draft>[];
    if (!dir.existsSync()) return drafts;
    for (final f in dir.listSync()) {
      if (f is! File || !f.path.endsWith('.json')) continue;
      final d = await _readFile(f);
      if (d != null) drafts.add(d);
    }
    drafts.sort((a, b) => b.savedAt.compareTo(a.savedAt));
    return drafts;
  }

  static Future<Draft?> load(String draftId) async {
    if (draftId.trim().isEmpty) return null;
    final dir = await _dir();
    final file = File(p.join(dir.path, _safeName(draftId)));
    if (!file.existsSync()) return null;
    return _readFile(file);
  }

  static Future<String> save(Draft draft) async {
    if (draft.draftId.trim().isEmpty) {
      draft.draftId = 'draft_${DateTime.now().millisecondsSinceEpoch}';
    }
    draft.savedAt = DateTime.now().millisecondsSinceEpoch;

    final json = jsonEncode({
      'draftId': draft.draftId,
      'title': draft.title,
      'location': draft.location,
      'type': draft.type,
      'eventTime': draft.eventTime,
      'savedAt': draft.savedAt,
      'people': draft.people,
      'blocks': draft.blocks.map((b) => b.toJson()).toList(),
    });

    final dir = await _dir();
    final file = File(p.join(dir.path, _safeName(draft.draftId)));
    await file.writeAsString(json, flush: true);
    return draft.draftId;
  }

  static Future<void> delete(String draftId) async {
    if (draftId.trim().isEmpty) return;
    final dir = await _dir();
    final file = File(p.join(dir.path, _safeName(draftId)));
    if (file.existsSync()) await file.delete();
  }

  static bool hasContent(Draft draft) {
    for (final b in draft.blocks) {
      if (b.type == 'image' && b.localPath.isNotEmpty) return true;
      if (b.type == 'text' && b.text.trim().isNotEmpty) return true;
    }
    return false;
  }

  static Future<Draft?> _readFile(File file) async {
    try {
      final o = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final d = Draft();
      d.draftId = (o['draftId'] as String? ?? '').trim();
      if (d.draftId.isEmpty) {
        d.draftId = file.uri.pathSegments.last.replaceAll('.json', '');
      }
      d.title = (o['title'] as String? ?? '');
      d.location = (o['location'] as String? ?? '');
      d.type = (o['type'] as String? ?? '巡检');
      d.eventTime = (o['eventTime'] as num? ?? d.eventTime).toInt();
      d.savedAt = (o['savedAt'] as num? ?? d.savedAt).toInt();
      d.people = ((o['people'] as List?) ?? [])
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
      d.blocks = ((o['blocks'] as List?) ?? [])
          .map((e) => Block.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      return d;
    } catch (_) {
      return null;
    }
  }

  static String _safeName(String id) =>
      '${id.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '_')}.json';
}
