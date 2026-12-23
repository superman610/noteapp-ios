import 'package:flutter/material.dart';

import '../core/cloud_delete.dart';
import '../core/password_gate.dart';
import '../core/prefs.dart';
import '../core/share_helper.dart';
import '../db/note_database.dart';
import '../models/note.dart';
import 'common.dart';
import 'detail_note_page.dart';

/// 搜索：关键词 + 类型 / 人员 / 状态 / 日期筛选，对齐安卓端 SearchActivity。
class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _ctrl = TextEditingController();

  List<Note> _all = [];
  List<Note> _result = [];
  bool _loaded = false;

  // 筛选条件
  String _type = '全部类型';
  String _people = '全部人员';
  int _statusPos = 0; // 0 全部 1 本地 2 上传中 3 已上传 4 失败
  DateTime? _filterDay;

  List<String> _typeOptions = ['全部类型'];
  List<String> _peopleOptions = ['全部人员'];

  // 多选
  bool _multi = false;
  final Set<int> _selected = {};

  static const _statusLabels = ['全部状态', '本地未上传', '上传中', '已上传', '上传失败'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final all = await NoteDatabase.instance.all();
    final types = await Prefs.types();
    final prefPeople = await Prefs.people();
    // 人员名单：常用名单 + 现有笔记里出现过的人，合并去重。
    final peopleSet = <String>{...prefPeople};
    for (final n in all) {
      peopleSet.addAll(n.people.map((e) => e.trim()).where((e) => e.isNotEmpty));
    }
    if (!mounted) return;
    setState(() {
      _all = all;
      _typeOptions = ['全部类型', ...types];
      _peopleOptions = ['全部人员', ...peopleSet];
      // 上次选的筛选项如果名单里没了，退回“全部”。
      if (!_typeOptions.contains(_type)) _type = '全部类型';
      if (!_peopleOptions.contains(_people)) _people = '全部人员';
      _loaded = true;
      _applyFilters();
    });
  }

  void _applyFilters() {
    final k = _ctrl.text.trim().toLowerCase();
    final result = <Note>[];
    for (final n in _all) {
      if (k.isNotEmpty && !_matchesKeyword(n, k)) continue;
      if (_type != '全部类型' && n.type != _type) continue;
      if (_people != '全部人员' && !n.people.contains(_people)) continue;
      if (!_matchesStatus(n, _statusPos)) continue;
      if (_filterDay != null && !_isSameDay(n.eventDate, _filterDay!)) continue;
      result.add(n);
    }
    setState(() => _result = result);
  }

  bool _matchesKeyword(Note n, String keyword) {
    final parts = [
      n.title,
      n.location,
      n.type,
      n.body,
      n.peopleText(),
      n.dateText(),
      ...n.blocks.map((b) => b.text),
    ];
    final hay = parts.join(' ').toLowerCase();
    return hay.contains(keyword);
  }

  bool _matchesStatus(Note n, int pos) {
    switch (pos) {
      case 1:
        return n.status == 0;
      case 2:
        return n.status == 1;
      case 3:
        return n.status == 2;
      case 4:
        return n.status == 3;
      default:
        return true;
    }
  }

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _filterDay ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
    );
    if (picked == null) return;
    setState(() => _filterDay = picked);
    _applyFilters();
  }

  void _clearFilters() {
    _ctrl.clear();
    setState(() {
      _type = '全部类型';
      _people = '全部人员';
      _statusPos = 0;
      _filterDay = null;
    });
    _applyFilters();
  }

  // ===== 多选 =====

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
      if (_selected.length == _result.length) {
        _selected.clear();
      } else {
        _selected..clear()..addAll(_result.map((n) => n.id));
      }
    });
  }

  List<Note> get _selectedNotes =>
      _result.where((n) => _selected.contains(n.id)).toList();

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
      appBar: _multi ? _multiAppBar() : AppBar(title: const Text('搜索笔记')),
      body: Column(
        children: [
          _filterBar(),
          _countLine(),
          Expanded(child: _resultList()),
        ],
      ),
      bottomNavigationBar: _multi ? _multiBar() : null,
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

  Widget _filterBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      child: Column(
        children: [
          TextField(
            controller: _ctrl,
            autofocus: true,
            onChanged: (_) => _applyFilters(),
            decoration: const InputDecoration(
              hintText: '输入关键词，匹配标题 / 位置 / 人员 / 日期 / 正文',
              prefixIcon: Icon(Icons.search),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _typeDropdown(),
              _peopleDropdown(),
              _statusDropdown(),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              TextButton.icon(
                onPressed: _pickDate,
                icon: const Icon(Icons.calendar_today, size: 18),
                label: Text(_filterDay == null
                    ? '全部日期'
                    : '日期：${_filterDay!.year}.${_two(_filterDay!.month)}.${_two(_filterDay!.day)}'),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: _clearFilters,
                icon: const Icon(Icons.clear_all, size: 18),
                label: const Text('清空筛选'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _typeDropdown() {
    return DropdownButton<String>(
      value: _type,
      isDense: true,
      items: _typeOptions
          .map((t) => DropdownMenuItem(value: t, child: Text(t, style: const TextStyle(fontSize: 13))))
          .toList(),
      onChanged: (v) => setState(() {
        _type = v ?? _type;
        _applyFilters();
      }),
    );
  }

  Widget _peopleDropdown() {
    return DropdownButton<String>(
      value: _people,
      isDense: true,
      items: _peopleOptions
          .map((p) => DropdownMenuItem(value: p, child: Text(p, style: const TextStyle(fontSize: 13))))
          .toList(),
      onChanged: (v) => setState(() {
        _people = v ?? _people;
        _applyFilters();
      }),
    );
  }

  Widget _statusDropdown() {
    return DropdownButton<int>(
      value: _statusPos,
      isDense: true,
      items: _statusLabels
          .asMap()
          .entries
          .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value, style: const TextStyle(fontSize: 13))))
          .toList(),
      onChanged: (v) => setState(() {
        _statusPos = v ?? _statusPos;
        _applyFilters();
      }),
    );
  }

  Widget _countLine() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          '共 ${_result.length} 条',
          style: TextStyle(fontSize: 12, color: Colors.grey[600]),
        ),
      ),
    );
  }

  Widget _resultList() {
    if (!_loaded) return const Center(child: CircularProgressIndicator());
    if (_result.isEmpty) return const EmptyHint(text: '没有匹配的笔记');
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
        itemCount: _result.length,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (_, i) => _buildCard(_result[i]),
      ),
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
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            n.title.trim().isEmpty ? '（无标题）' : n.title,
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                          ),
                        ),
                        if (n.starred == 1)
                          const Icon(Icons.star, color: Colors.amber, size: 18),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(metaLine(n), style: TextStyle(fontSize: 12, color: Colors.grey[700])),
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

  Future<void> _openDetail(Note n) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => DetailNotePage(noteId: n.id)),
    );
    _load();
  }

  static String _two(int v) => v.toString().padLeft(2, '0');
}
