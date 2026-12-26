import 'package:flutter/material.dart';

import 'dart:async';

import '../core/cleanup.dart';
import '../core/cloud_sync.dart';
import '../core/cloud_delete.dart';
import '../core/note_uploader.dart';
import '../core/password_gate.dart';
import '../core/settings_backup.dart';
import '../core/share_helper.dart';
import '../db/note_database.dart';
import '../models/note.dart';
import 'common.dart';
import 'detail_note_page.dart';
import 'draft_page.dart';
import 'edit_note_page.dart';
import 'memo_pages.dart';
import 'search_page.dart';
import 'settings_page.dart';
import 'star_page.dart';

/// 首页：笔记列表 + 底部三键（重点 / 新建 / 备忘）。
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<Note> _notes = [];
  bool _multi = false;
  final Set<int> _selected = {};
  bool _loading = true;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    NoteUploader.addListener(_onUploadChanged);
    _load();
    // 前台停在首页时，每隔 20 秒静默看一眼云端；同步内部有防重入，清单没变就不下载正文。
    _pollTimer = Timer.periodic(const Duration(seconds: 20), (_) => _syncInBackground());
  }

  @override
  void dispose() {
    NoteUploader.removeListener(_onUploadChanged);
    _pollTimer?.cancel();
    super.dispose();
  }

  /// 笔记上传一开始/传完/失败时，顺手重读本地列表，让角标跟着变。
  void _onUploadChanged() {
    if (mounted) _reloadLocal();
  }

  Future<void> _load() async {
    Cleanup.pruneOrphanBlocks();
    final notes = await NoteDatabase.instance.all();
    if (!mounted) return;
    setState(() {
      _notes = notes;
      _loading = false;
    });
    NoteUploader.retryPending();
    _syncInBackground();
  }

  Future<void> _syncInBackground() async {
    await SettingsBackup.autoBackupIfNeeded();
    final r = await CloudSync.sync();
    if (!mounted) return;
    final changed = (r['added'] ?? 0) + (r['updated'] ?? 0) + (r['purged'] ?? 0);
    if (changed > 0) {
      await _reloadLocal();
    }
  }

  /// 只读本地库刷新界面，不再触发云端同步；子页面返回后用它把别处改动收回来。
  Future<void> _reloadLocal() async {
    final notes = await NoteDatabase.instance.all();
    if (!mounted) return;
    setState(() => _notes = notes);
  }

  Future<void> _openSettings() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SettingsPage()),
    );
    _reloadLocal();
  }

  Future<void> _openDrafts() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const DraftPage()),
    );
    _reloadLocal();
  }

  Future<void> _openStar() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const StarPage()),
    );
    _reloadLocal();
  }

  Future<void> _openMemo() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const MemoListPage()),
    );
    _reloadLocal();
  }

  Future<void> _refreshAll() async {
    NoteUploader.retryPending();
    await CloudSync.sync(manual: true);
    final notes = await NoteDatabase.instance.all();
    if (!mounted) return;
    setState(() => _notes = notes);
  }

  void _enterMulti() {
    setState(() {
      _multi = true;
      _selected.clear();
    });
  }

  void _exitMulti() {
    setState(() {
      _multi = false;
      _selected.clear();
    });
  }

  void _toggle(int id) {
    setState(() {
      if (_selected.contains(id)) {
        _selected.remove(id);
      } else {
        _selected.add(id);
      }
    });
  }

  void _selectAll() {
    setState(() {
      if (_selected.length == _notes.length) {
        _selected.clear();
      } else {
        _selected
          ..clear()
          ..addAll(_notes.map((n) => n.id));
      }
    });
  }

  List<Note> get _selectedNotes =>
      _notes.where((n) => _selected.contains(n.id)).toList();

  Future<void> _openEdit([Note? note]) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => EditNotePage(note: note)),
    );
    _load();
  }

  Future<void> _openDetail(Note n) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => DetailNotePage(noteId: n.id)),
    );
    _load();
  }

  Future<void> _confirmDeleteSelected() async {
    final notes = _selectedNotes;
    if (notes.isEmpty) return;
    final passed = await PasswordGate.require(
      context,
      message: '删除笔记前，请先输入密码。',
    );
    if (!passed) return;

    final hasCloud = notes.any((n) => n.status == 2);
    String? scope = 'local';
    if (hasCloud) {
      scope = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('删除选中的 ${notes.length} 条笔记？'),
          content: const Text('可以只删手机本地记录，也可以把七牛上的文字、网页和照片一起删掉。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, 'local'), child: const Text('只删本地')),
            TextButton(onPressed: () => Navigator.pop(ctx, 'cloud'), child: const Text('连同云端一起删')),
            TextButton(onPressed: () => Navigator.pop(ctx, null), child: const Text('取消')),
          ],
        ),
      );
    } else {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('删除选中的 ${notes.length} 条笔记？'),
          content: const Text('这些还没上传云端，删掉后只在手机本地清除。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('删除')),
          ],
        ),
      );
      if (ok != true) return;
    }
    if (scope == null) return;

    for (final n in notes) {
      if (scope == 'cloud') {
        try {
          await CloudDelete.deleteNote(n);
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('云端删除部分失败：$e')));
          }
        }
      }
      await NoteDatabase.instance.delete(n.id);
    }
    _exitMulti();
    _load();
  }

  Future<void> _reuploadSelected() async {
    final notes = _selectedNotes;
    if (notes.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('重新上传 ${notes.length} 条笔记？'),
        content: const Text('用新模板把选中笔记的文字和网页重新传到云端，覆盖旧链接；已经在云端的照片不会重传。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('重新上传')),
        ],
      ),
    );
    if (ok != true) return;

    var done = 0;
    var fail = 0;
    for (final n in notes) {
      await NoteUploader.upload(n.id,
          onDone: (_) => done++, onError: (_) => fail++);
    }
    _exitMulti();
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('重传完成：成功 $done 条${fail > 0 ? '，失败 $fail 条（可看运行日志）' : ''}')),
      );
    }
  }

  Future<void> _shareSelected() async {
    final notes = _selectedNotes;
    if (notes.isEmpty) return;
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.text_snippet_outlined),
              title: const Text('分享文字'),
              onTap: () => Navigator.pop(ctx, 'text'),
            ),
            ListTile(
              leading: const Icon(Icons.link),
              title: const Text('合并成网页链接'),
              onTap: () => Navigator.pop(ctx, 'html'),
            ),
            ListTile(
              leading: const Icon(Icons.image_outlined),
              title: const Text('打包分享照片'),
              onTap: () => Navigator.pop(ctx, 'photos'),
            ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;

    if (action == 'text') {
      await ShareHelper.shareText(ShareHelper.composeText(notes), subject: '工作笔记');
    } else if (action == 'html') {
      try {
        final url = await ShareHelper.uploadMergeHtml(notes);
        if (mounted) await ShareHelper.shareText('工作笔记汇总（${notes.length} 条）\n$url', subject: '工作笔记汇总');
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('生成网页失败：$e')));
      }
    } else if (action == 'photos') {
      try {
        await ShareHelper.shareLocalPhotos(notes);
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _multi ? _multiAppBar() : _normalAppBar(),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _refreshAll,
              child: _notes.isEmpty
                  ? ListView(children: const [EmptyHint(text: '还没有笔记，点下面中间的加号新建一条')])
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 90),
                      itemCount: _notes.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (_, i) => _buildCard(_notes[i]),
                    ),
            ),
      bottomNavigationBar: _buildBottomBar(),
    );
  }

  AppBar _normalAppBar() {
    return AppBar(
      title: const Text('工作笔记'),
      actions: [
        IconButton(
          tooltip: '刷新',
          onPressed: _load,
          icon: const Icon(Icons.refresh),
        ),
        IconButton(
          tooltip: '搜索',
          onPressed: () async {
            await Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SearchPage()),
            );
            _reloadLocal();
          },
          icon: const Icon(Icons.search),
        ),
        IconButton(
          tooltip: '菜单',
          onPressed: _showMenu,
          icon: const Icon(Icons.menu),
        ),
      ],
    );
  }

  AppBar _multiAppBar() {
    return AppBar(
      leading: IconButton(onPressed: _exitMulti, icon: const Icon(Icons.close)),
      title: Text('已选 ${_selected.length}'),
      actions: [
        IconButton(tooltip: '全选', onPressed: _selectAll, icon: const Icon(Icons.done_all)),
      ],
    );
  }

  void _showMenu() {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.settings),
              title: const Text('设置'),
              onTap: () {
                Navigator.pop(ctx);
                _openSettings();
              },
            ),
            ListTile(
              leading: const Icon(Icons.drafts),
              title: const Text('草稿箱'),
              onTap: () {
                Navigator.pop(ctx);
                _openDrafts();
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCard(Note n) {
    final checked = _selected.contains(n.id);
    return Card(
      elevation: 1,
      child: InkWell(
        onTap: _multi ? () => _toggle(n.id) : () => _openDetail(n),
        onLongPress: _enterMulti,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              if (_multi)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Icon(
                    checked ? Icons.check_circle : Icons.circle_outlined,
                    color: checked ? Colors.green : Colors.grey,
                  ),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            n.title.trim().isEmpty ? '（无标题）' : n.title,
                            style: const TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w600),
                          ),
                        ),
                        if (n.starred == 1)
                          const Icon(Icons.star, color: Colors.amber, size: 18),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(metaLine(n),
                        style: TextStyle(fontSize: 12, color: Colors.grey[700])),
                    const SizedBox(height: 4),
                    Text(
                      bodyPreview(n),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: Colors.grey[800]),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              StatusBadge.chip(n),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomBar() {
    if (_multi) {
      return SafeArea(
        top: false,
        child: Container(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            border: Border(top: BorderSide(color: Colors.grey[300]!)),
          ),
          child: SizedBox(
            height: 60,
            child: Row(
              children: [
                Expanded(
                  child: TextButton.icon(
                    onPressed: _selected.isEmpty ? null : _shareSelected,
                    icon: const Icon(Icons.share_outlined, color: kPrimaryBlue),
                    label: buttonLabel('分享', color: kPrimaryBlue),
                  ),
                ),
                Expanded(
                  child: TextButton.icon(
                    onPressed: _selected.isEmpty ? null : _reuploadSelected,
                    icon: const Icon(Icons.cloud_upload_outlined, color: Colors.orange),
                    label: buttonLabel('重传', color: Colors.orange),
                  ),
                ),
                Expanded(
                  child: TextButton.icon(
                    onPressed: _selected.isEmpty ? null : _confirmDeleteSelected,
                    icon: const Icon(Icons.delete_outline, color: Colors.red),
                    label: buttonLabel('删除', color: Colors.red),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(top: BorderSide(color: Colors.grey[300]!)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _bottomItem(
                icon: Icons.star_border,
                label: '重点标记',
                onTap: _openStar,
              ),
              FloatingActionButton(
                onPressed: () => _openEdit(),
                child: const Icon(Icons.add),
              ),
              _bottomItem(
                icon: Icons.description_outlined,
                label: '备忘录',
                onTap: _openMemo,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bottomItem({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 22, color: kPrimaryBlue),
          Text(label, style: const TextStyle(fontSize: 12, color: kPrimaryBlue)),
        ],
      ),
    );
  }
}
