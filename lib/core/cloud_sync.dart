import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../cloud/qiniu_client.dart';
import '../core/app_log.dart';
import '../core/prefs.dart';
import '../db/note_database.dart';
import '../models/block.dart';
import '../models/memo.dart';
import '../models/note.dart';

/// 静默从云端拉取最新笔记和备忘，归并到本机：
/// 本机已有就按修改时间比对，云端更新才覆盖；本机没有就新增。
/// 对齐安卓端 CloudRestore.syncNotesAsync。照片不在这里批量下载，进详情页时再按需走缓存。
class CloudSync {
  CloudSync._();

  static bool _running = false;

  static Future<Map<String, int>> sync({bool manual = false}) async {
    if (_running) return {'added': 0, 'updated': 0};
    _running = true;
    final result = {'added': 0, 'updated': 0};
    try {
      if (!await Prefs.directMode()) {
        AppLog.instance.i('云端同步', '还没填七牛 AccessKey 和 SecretKey，跳过同步');
        return result;
      }
      // 手动下拉刷新：清空上一轮失败清单，全部重试一遍；自动模式先跳过失败条目。
      if (manual) await Prefs.clearFailedKeys();
      await _syncNotes(result, manual);
      await _syncMemos(result, manual);
      AppLog.instance.i('云端同步',
          '同步完成：新增 ${result['added']} 条，更新 ${result['updated']} 条');
    } catch (e) {
      AppLog.instance.e('云端同步', '同步失败', e);
    } finally {
      _running = false;
    }
    return result;
  }

  // ===== 笔记 =====

  static Future<void> _syncNotes(Map<String, int> result, bool manual) async {
    final list = await QiniuClient.listCloudNotes();
    final notes = (list['notes'] as List? ?? []);
    if (notes.isEmpty) return;

    // 同一编号可能留两份残留，按上传时间取最新那份。
    final byRid = <String, Map<String, dynamic>>{};
    for (final item in notes) {
      final it = Map<String, dynamic>.from(item as Map);
      final key = it['key'] as String? ?? '';
      final rid = _ridFromKey(key);
      if (rid.isEmpty) continue;
      final pt = (it['putTime'] as num? ?? 0).toInt();
      final old = byRid[rid];
      if (old == null || pt >= (old['putTime'] as num? ?? 0).toInt()) {
        byRid[rid] = it;
      }
    }

    final db = NoteDatabase.instance;

    // 本机已有笔记按编号建索引，用来挑着下载正文。
    final localByRid = <String, Note>{};
    for (final n in await db.all()) {
      if (n.remoteId.trim().isNotEmpty) localByRid[n.remoteId.trim()] = n;
    }

    // 只挑要下载正文的：本机没有，或本机记的云端上传时间跟云端不一致。
    final targets = <Map<String, dynamic>>[];
    var skippedSame = 0;
    byRid.forEach((rid, entry) {
      final pt = (entry['putTime'] as num? ?? 0).toInt();
      final local = localByRid[rid];
      if (local != null && local.cloudPutTime != 0 && local.cloudPutTime == pt) {
        skippedSame++;
        return;
      }
      targets.add({'rid': rid, 'entry': entry, 'putTime': pt});
    });
    AppLog.instance.i('云端同步', '清单 ${byRid.length} 条，跳过已一致 $skippedSame 条，待下载正文 ${targets.length} 条');

    // 正文先并行下载，缩短等一批记录的时间；归并写库仍一条条来，避免互相覆盖。
    final fetched = await Future.wait(targets.map((t) async {
      final entry = t['entry'] as Map<String, dynamic>;
      final url = entry['url'] as String? ?? '';
      final cloudKey = entry['key'] as String? ?? '';
      if (url.isEmpty) return null;
      try {
        final body = await _httpGetRetry(url);
        final json = jsonDecode(body) as Map<String, dynamic>;
        return (cloudKey, json, t['putTime'] as int);
      } catch (e) {
        AppLog.instance.w('云端同步', '这条笔记没拉下来，先跳过：$cloudKey，原因：$e');
        if (cloudKey.isNotEmpty) await Prefs.markFailedKeys([cloudKey]);
        return null;
      }
    }));

    // 对齐安卓：把这批笔记里出现过的类型、人员回填进本地名单，
    // 老备份缺人员名单时也能从笔记内容补回来。
    final mergedTypes = <String>{};
    final mergedPeople = <String>{};

    for (final f in fetched) {
      if (f == null) continue;
      final cloudKey = f.$1;
      final json = f.$2;
      final pt = f.$3;
      try {
        final rid = _ridFromKey(cloudKey);
        final existing = await db.findByRemoteId(rid);
        final remote = _noteFromJson(json, fallbackRid: rid);
        if (remote.remoteId.isEmpty) continue;
        remote.cloudPutTime = pt;

        // 自动模式：上一轮没拉下来的，本轮先跳过，避免每轮干等超时。
        // 能走到这里说明正文已经拉下来了，旧失败键清掉，正常往下归并。
        if (!manual && existing != null && await Prefs.isFailedKey(cloudKey)) {
          AppLog.instance.i('云端同步', '上一轮失败，本轮已拉下来，清除失败标记：${remote.title}');
          await Prefs.removeFailedKeys([cloudKey]);
        }

        if (remote.type.trim().isNotEmpty) mergedTypes.add(remote.type.trim());
        for (final p in remote.people) {
          final t = p.trim();
          if (t.isNotEmpty) mergedPeople.add(t);
        }

        if (existing != null) {
          if (!_shouldOverwrite(existing.updatedAt, remote.updatedAt)) {
            AppLog.instance.i('云端同步', '本机版本更新或云端为旧版，保留不覆盖：${remote.title}（本地 ${existing.updatedAt}，云端 ${remote.updatedAt}）');
            // 正文保留本机不动，但把云端上传时间记上，下一轮直接跳过，不再重复下载正文。
            existing.cloudPutTime = pt;
            await db.update(existing);
            continue;
          }
          // 云端旧版没带重点标记时，沿用本机重点。
          if (!json.containsKey('starred')) remote.starred = existing.starred;
          _keepLocalPhotoPaths(existing, remote);
          remote.id = existing.id;
          await db.update(remote);
          AppLog.instance.i('云端同步', '已用云端更新本机：${remote.title}');
          result['updated'] = (result['updated'] ?? 0) + 1;
        } else {
          await db.insert(remote);
          AppLog.instance.i('云端同步', '从云端新增本机：${remote.title}');
          result['added'] = (result['added'] ?? 0) + 1;
        }
      } catch (e) {
        AppLog.instance.w('云端同步', '归并笔记失败：$e');
      }
    }

    await _mergeList(Prefs.types, Prefs.saveTypes, mergedTypes);
    await _mergeList(Prefs.people, Prefs.savePeople, mergedPeople);

    // 另一台设备删掉的笔记，云端清单里已经没有了；本机已上传的残留记录跟着清掉。
    final purged = await _pruneMissingNotes(byRid.keys.toSet());
    if (purged > 0) result['purged'] = (result['purged'] ?? 0) + purged;
  }

  // ===== 备忘 =====

  static Future<void> _syncMemos(Map<String, int> result, bool manual) async {
    final items = await QiniuClient.listCloudKeys('memos/', r'^memos/[^/]+\.json$');
    if (items.isEmpty) return;

    final byRid = <String, Map<String, dynamic>>{};
    for (final item in items) {
      final it = Map<String, dynamic>.from(item as Map);
      final key = it['key'] as String? ?? '';
      final rid = _ridFromMemoKey(key);
      if (rid.isEmpty) continue;
      byRid[rid] = it;
    }

    final db = NoteDatabase.instance;
    // 正文先并行下载，归并写库仍一条条来。
    final fetched = await Future.wait(byRid.values.map((entry) async {
      final url = entry['url'] as String? ?? '';
      final cloudKey = entry['key'] as String? ?? '';
      if (url.isEmpty) return null;
      try {
        final body = await _httpGetRetry(url);
        final json = jsonDecode(body) as Map<String, dynamic>;
        return (cloudKey, json);
      } catch (e) {
        AppLog.instance.w('云端同步', '这条备忘没拉下来，先跳过：$cloudKey，原因：$e');
        if (cloudKey.isNotEmpty) await Prefs.markFailedKeys([cloudKey]);
        return null;
      }
    }));

    for (final f in fetched) {
      if (f == null) continue;
      final cloudKey = f.$1;
      final json = f.$2;
      try {
        final rid = _ridFromMemoKey(cloudKey);
        final existing = await db.memoByRemoteId(rid);
        if (!manual && existing != null && await Prefs.isFailedKey(cloudKey)) {
          // 能走到这里正文已经拉下来了，清掉旧失败标记，继续正常归并。
          await Prefs.removeFailedKeys([cloudKey]);
        }
        final remote = _memoFromJson(json, fallbackRid: rid);
        if (remote.remoteId.isEmpty) continue;

        if (existing != null) {
          if (!_shouldOverwrite(existing.updatedAt, remote.updatedAt)) {
            AppLog.instance.i('云端同步', '备忘本机版本更新或云端为旧版，保留不覆盖：${remote.title}');
            continue;
          }
          _keepLocalMemoPhotoPaths(existing, remote);
          remote.id = existing.id;
          await db.updateMemo(remote);
          result['updated'] = (result['updated'] ?? 0) + 1;
        } else {
          await db.insertMemo(remote);
          result['added'] = (result['added'] ?? 0) + 1;
        }
      } catch (e) {
        AppLog.instance.w('云端同步', '归并备忘失败：$e');
      }
    }

    // 云端已删除的备忘，本机残留记录跟着清掉。
    final purgedMemos = await _pruneMissingMemos(byRid.keys.toSet());
    if (purgedMemos > 0) {
      result['purgedMemos'] = (result['purgedMemos'] ?? 0) + purgedMemos;
    }
  }

  // ===== 本地残留清理 =====

  /// 云端清单里已经没有的已上传笔记，删掉本机残留；草稿、待上传、上传失败的不动。
  /// 刚上传/刚更新过的记录留 10 分钟宽限：云端清单可能还没列到刚传的文件，
  /// 也可能这轮清单是上传前拍的旧快照，避免把本地记录误删、下一轮又重新拉回来。
  static Future<int> _pruneMissingNotes(Set<String> cloudRids) async {
    final db = NoteDatabase.instance;
    var purged = 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    const graceMs = 10 * 60 * 1000;
    for (final n in await db.all()) {
      if (n.status != 2) continue;
      if (now - n.updatedAt < graceMs) continue;
      final rid = n.remoteId.trim();
      if (rid.isEmpty || cloudRids.contains(rid)) continue;
      await db.delete(n.id);
      AppLog.instance.i('云端同步', '云端已删除，本地一并清理笔记：${n.title}');
      purged++;
    }
    return purged;
  }

  /// 云端已删除的备忘，本机残留记录跟着清掉。
  static Future<int> _pruneMissingMemos(Set<String> cloudRids) async {
    final db = NoteDatabase.instance;
    var purged = 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    const graceMs = 10 * 60 * 1000;
    for (final m in await db.allMemos()) {
      if (m.status != 2) continue;
      if (now - m.updatedAt < graceMs) continue;
      final rid = m.remoteId.trim();
      if (rid.isEmpty || cloudRids.contains(rid)) continue;
      await db.deleteMemo(m.id);
      AppLog.instance.i('云端同步', '云端已删除，本地一并清理备忘：${m.title}');
      purged++;
    }
    return purged;
  }

  // ===== 归并规则 =====

  /// 云端这份没有修改时间，或本机更新，就保留本机不覆盖。
  static bool _shouldOverwrite(int localUpdatedAt, int cloudUpdatedAt) {
    if (cloudUpdatedAt <= 0) return false;
    if (localUpdatedAt > 0 && localUpdatedAt > cloudUpdatedAt) return false;
    return true;
  }

  /// 把一批新出现的条目合并进本地名单，已有不重复加；没有新条目就不动。
  static Future<void> _mergeList(
    Future<List<String>> Function() load,
    Future<void> Function(List<String>) save,
    Set<String> incoming,
  ) async {
    if (incoming.isEmpty) return;
    final current = await load();
    final merged = List<String>.from(current);
    for (final v in incoming) {
      final t = v.trim();
      if (t.isNotEmpty && !merged.contains(t)) merged.add(t);
    }
    await save(merged);
  }

  static void _keepLocalPhotoPaths(Note old, Note fresh) {
    for (final fb in fresh.blocks) {
      if (!fb.isImage || fb.key.isEmpty) continue;
      if (fb.localPath.isNotEmpty && FileExists(fb.localPath)) continue;
      for (final ob in old.blocks) {
        if (!ob.isImage) continue;
        if (fb.key == ob.key && ob.localPath.isNotEmpty && FileExists(ob.localPath)) {
          fb.localPath = ob.localPath;
          break;
        }
      }
    }
    fresh.syncPhotoLists();
  }

  static void _keepLocalMemoPhotoPaths(Memo old, Memo fresh) {
    for (final fb in fresh.blocks) {
      if (!fb.isImage || fb.key.isEmpty) continue;
      if (fb.localPath.isNotEmpty && FileExists(fb.localPath)) continue;
      for (final ob in old.blocks) {
        if (!ob.isImage) continue;
        if (fb.key == ob.key && ob.localPath.isNotEmpty && FileExists(ob.localPath)) {
          fb.localPath = ob.localPath;
          break;
        }
      }
    }
  }

  // ===== 解析 =====

  static Note _noteFromJson(Map<String, dynamic> o, {String fallbackRid = ''}) {
    final n = Note();
    n.remoteId = (o['id'] as String? ?? '').trim();
    if (n.remoteId.isEmpty) n.remoteId = fallbackRid;
    n.title = (o['title'] as String? ?? '');
    n.location = (o['location'] as String? ?? '');
    n.type = (o['type'] as String? ?? '巡检');
    n.eventTime = (o['eventTime'] as num? ?? 0).toInt();
    n.body = (o['body'] as String? ?? '');
    n.updatedAt = (o['updatedAt'] as num? ?? 0).toInt();
    n.createdAt = (o['createdAt'] as num? ?? n.eventTime).toInt();
    n.starred = (o['starred'] as num? ?? 0).toInt();
    n.status = 2;
    n.lastError = '';

    final people = (o['people'] as List? ?? []);
    n.people = people.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList();

    final blocks = (o['blocks'] as List? ?? []);
    for (final b in blocks) {
      final bj = Map<String, dynamic>.from(b as Map);
      final type = bj['type'] as String? ?? 'text';
      final block = Block(
        type: type,
        text: bj['text'] as String? ?? '',
        key: bj['key'] as String? ?? '',
        thumbKey: bj['thumbKey'] as String? ?? '',
      );
      n.blocks.add(block);
    }
    if (n.blocks.isEmpty && n.body.trim().isNotEmpty) {
      n.blocks.add(Block(type: 'text', text: n.body));
    }
    n.syncPhotoLists();
    return n;
  }

  static Memo _memoFromJson(Map<String, dynamic> o, {String fallbackRid = ''}) {
    final m = Memo();
    m.remoteId = (o['id'] as String? ?? '').trim();
    if (m.remoteId.isEmpty) m.remoteId = fallbackRid;
    m.title = (o['title'] as String? ?? '');
    m.body = (o['body'] as String? ?? '');
    m.content = (o['content'] as String? ?? '');
    m.done = (o['done'] as num? ?? 0).toInt();
    m.createdAt = (o['createdAt'] as num? ?? 0).toInt();
    m.updatedAt = (o['updatedAt'] as num? ?? 0).toInt();
    m.status = 2;
    m.lastError = '';
    final blocks = (o['blocks'] as List? ?? []);
    for (final b in blocks) {
      final bj = Map<String, dynamic>.from(b as Map);
      final type = bj['type'] as String? ?? 'text';
      m.blocks.add(Block(
        type: type,
        text: bj['text'] as String? ?? '',
        key: bj['key'] as String? ?? '',
        thumbKey: bj['thumbKey'] as String? ?? '',
      ));
    }
    if (m.blocks.isEmpty && m.body.trim().isNotEmpty) {
      m.blocks.add(Block(type: 'text', text: m.body));
    }
    return m;
  }

  // ===== 工具 =====

  static String _ridFromKey(String key) {
    if (key.isEmpty) return '';
    final name = key.substring(key.lastIndexOf('/') + 1);
    return name.endsWith('.json') ? name.substring(0, name.length - 5) : name;
  }

  static String _ridFromMemoKey(String key) {
    // memos/<rid>.json
    if (key.isEmpty) return '';
    final name = key.substring(key.lastIndexOf('/') + 1);
    return name.endsWith('.json') ? name.substring(0, name.length - 5) : name;
  }

  static Future<String> _httpGetRetry(String url) async {
    Object? last;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final resp = await http
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 15));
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

  // 方便单测判断文件是否存在，避免在工具类里直接漏导入 dart:io。
  static bool FileExists(String path) =>
      path.isNotEmpty && File(path).existsSync();
}
