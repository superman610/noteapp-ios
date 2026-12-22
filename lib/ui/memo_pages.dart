import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../db/note_database.dart';
import '../models/block.dart';
import '../models/memo.dart';

/// 备忘列表。
class MemoListPage extends StatefulWidget {
  const MemoListPage({super.key});

  @override
  State<MemoListPage> createState() => _MemoListPageState();
}

class _MemoListPageState extends State<MemoListPage> {
  List<Memo> _memos = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final m = await NoteDatabase.instance.allMemos();
    if (!mounted) return;
    setState(() {
      _memos = m;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('备忘录')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: _memos.isEmpty
                  ? ListView(children: const [Center(child: Padding(padding: EdgeInsets.all(32), child: Text('还没有备忘')))])
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 90),
                      itemCount: _memos.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (_, i) => _card(_memos[i]),
                    ),
            ),
      floatingActionButton: FloatingActionButton(
        onPressed: () async {
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const MemoEditPage()),
          );
          _load();
        },
        child: const Icon(Icons.add),
      ),
    );
  }

  Widget _card(Memo m) {
    final preview = m.blocks
        .where((b) => b.type == 'text' && b.text.trim().isNotEmpty)
        .map((b) => b.text.trim())
        .join('\n');
    return Card(
      elevation: 1,
      child: ListTile(
        leading: Checkbox(
          value: m.isDone,
          onChanged: (v) async {
            m.done = v == true ? 1 : 0;
            await NoteDatabase.instance.updateMemo(m);
            _load();
          },
        ),
        title: Text(
          m.title.trim().isEmpty ? '（无标题）' : m.title,
          style: TextStyle(
            fontWeight: FontWeight.w600,
            decoration: m.isDone ? TextDecoration.lineThrough : null,
          ),
        ),
        subtitle: Text(preview, maxLines: 2, overflow: TextOverflow.ellipsis),
        onTap: () async {
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => MemoDetailPage(memoId: m.id)),
          );
          _load();
        },
        trailing: IconButton(
          icon: const Icon(Icons.edit_outlined),
          onPressed: () async {
            await Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => MemoEditPage(memo: m)),
            );
            _load();
          },
        ),
      ),
    );
  }
}

/// 备忘详情。
class MemoDetailPage extends StatefulWidget {
  final int memoId;
  const MemoDetailPage({super.key, required this.memoId});

  @override
  State<MemoDetailPage> createState() => _MemoDetailPageState();
}

class _MemoDetailPageState extends State<MemoDetailPage> {
  Memo? _memo;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final m = await NoteDatabase.instance.getMemo(widget.memoId);
    if (!mounted) return;
    setState(() {
      _memo = m;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final m = _memo;
    if (m == null) {
      return Scaffold(appBar: AppBar(title: const Text('备忘')), body: const Center(child: Text('备忘不存在')));
    }
    return Scaffold(
      appBar: AppBar(title: const Text('备忘详情')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 60),
        children: [
          Text(m.title.trim().isEmpty ? '（无标题）' : m.title,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 16),
          ...m.blocks.map((b) => b.isImage
              ? Container(
                  margin: const EdgeInsets.symmetric(vertical: 8),
                  height: 140,
                  decoration: BoxDecoration(color: Colors.grey[200], borderRadius: BorderRadius.circular(8)),
                  child: const Center(child: Text('云端照片待接入', style: TextStyle(color: Colors.grey))),
                )
              : Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(b.text, style: const TextStyle(fontSize: 15, height: 1.5)),
                )),
          if (m.blocks.isEmpty && m.content.trim().isNotEmpty)
            Text(m.content, style: const TextStyle(fontSize: 15, height: 1.5)),
        ],
      ),
    );
  }
}

/// 备忘新建 / 编辑。
class MemoEditPage extends StatefulWidget {
  final Memo? memo;
  const MemoEditPage({super.key, this.memo});

  @override
  State<MemoEditPage> createState() => _MemoEditPageState();
}

class _MemoEditPageState extends State<MemoEditPage> {
  late TextEditingController _titleCtrl;
  late TextEditingController _bodyCtrl;
  late List<Block> _blocks;
  bool get _editing => widget.memo != null;

  @override
  void initState() {
    super.initState();
    final m = widget.memo;
    _titleCtrl = TextEditingController(text: m?.title ?? '');
    _blocks = m?.blocks.map((b) => b.copy()).toList() ?? [Block(type: 'text', text: '')];
    if (_blocks.isEmpty) _blocks = [Block(type: 'text', text: '')];
    _bodyCtrl = TextEditingController(
      text: _blocks.where((b) => b.type == 'text').map((b) => b.text).join('\n'),
    );
  }

  Future<void> _save() async {
    final title = _titleCtrl.text.trim();
    final body = _bodyCtrl.text.trim();
    if (title.isEmpty && body.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('写点内容再保存')));
      return;
    }
    final textBlocks = body.split('\n').map((t) => Block(type: 'text', text: t)).toList();
    final blocks = <Block>[...textBlocks];

    if (_editing) {
      final m = widget.memo!;
      m.title = title;
      m.body = body;
      m.blocks = blocks;
      m.updatedAt = DateTime.now().millisecondsSinceEpoch;
      await NoteDatabase.instance.updateMemo(m);
      if (mounted) Navigator.pop(context);
      return;
    }

    final m = Memo();
    m.remoteId = const Uuid().v4();
    m.title = title;
    m.body = body;
    m.blocks = blocks;
    m.createdAt = DateTime.now().millisecondsSinceEpoch;
    m.updatedAt = m.createdAt;
    await NoteDatabase.instance.insertMemo(m);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_editing ? '编辑备忘' : '新建备忘'),
        actions: [
          TextButton(onPressed: _save, child: const Text('保存', style: TextStyle(color: Colors.white))),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
        children: [
          TextField(
            controller: _titleCtrl,
            decoration: const InputDecoration(labelText: '标题'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _bodyCtrl,
            minLines: 4,
            maxLines: null,
            decoration: const InputDecoration(labelText: '正文'),
          ),
        ],
      ),
    );
  }
}
