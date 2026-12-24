import 'package:flutter/material.dart';

import '../core/cloud_delete.dart';
import '../core/cloud_sync.dart';
import '../core/password_gate.dart';
import '../core/share_helper.dart';
import '../db/note_database.dart';
import '../models/note.dart';
import 'common.dart';
import 'detail_note_page.dart';

/// 重点标记列表。
class StarPage extends StatefulWidget {
  const StarPage({super.key});

  @override
  State<StarPage> createState() => _StarPageState();
}

class _StarPageState extends State<StarPage> {
  List<Note> _notes = [];
  bool _loading = true;

  bool _multi = false;
  final Set<int> _selected = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await CloudSync.sync();
    if (!mounted) return;
    final all = await NoteDatabase.instance.all();
    if (!mounted) return;
    setState(() {
      _notes = all.where((n) => n.starred == 1).toList();
      _loading = false;
    });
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
        _selected..clear()..addAll(_notes.map((n) => n.id));
      }
    });
  }

  List<Note> get _selectedNotes =>
      _notes.where((n) => _selected.contains(n.id)).toList();

  Future<void> _openDetail(Note n) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => DetailNotePage(noteId: n.id)),
    );
    _load();
  }

  Future<void> _unstar(Note n) async {
    n.starred = 0;
    await NoteDatabase.instance.update(n);
    _load();
  }

  Future<void> _confirmDeleteSelected() async {
    final notes = _selectedNotes;
    if (notes.isEmpty) return;
    final passed = await PasswordGate.require(context, message: '删除笔记前，请先输入密码。');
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
              onRefresh: _load,
              child: _notes.isEmpty
                  ? const EmptyHint(text: '还没有重点标记的笔记\n在笔记详情页点 ★ 标记重点')
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 20),
                      itemCount: _notes.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (_, i) => _buildCard(_notes[i]),
                    ),
            ),
      bottomNavigationBar: _multi ? _multiBar() : null,
    );
  }

  AppBar _normalAppBar() {
    return AppBar(
      title: const Text('重点标记'),
      actions: [
        IconButton(tooltip: '刷新', onPressed: _load, icon: const Icon(Icons.refresh)),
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

  Widget _buildCard(Note n) {
    final checked = _selected.contains(n.id);
    return Card(
      elevation: 1,
      child: InkWell(
        onTap: _multi ? () => _toggle(n.id) : () => _openDetail(n),
        onLongPress: () {
          if (!_multi) _enterMulti();
          _toggle(n.id);
        },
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
              const Icon(Icons.star, color: Colors.amber, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      n.title.trim().isEmpty ? '（无标题）' : n.title,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    Text(metaLine(n), style: TextStyle(fontSize: 12, color: Colors.grey[700])),
                  ],
                ),
              ),
              if (!_multi)
                IconButton(
                  icon: const Icon(Icons.star_border),
                  tooltip: '取消重点',
                  onPressed: () => _unstar(n),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _multiBar() {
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
                  label: const Text('分享', style: TextStyle(color: kPrimaryBlue)),
                ),
              ),
              Expanded(
                child: TextButton.icon(
                  onPressed: _selected.isEmpty ? null : _confirmDeleteSelected,
                  icon: const Icon(Icons.delete_outline, color: Colors.red),
                  label: const Text('删除', style: TextStyle(color: Colors.red)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
