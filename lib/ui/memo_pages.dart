import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../cloud/qiniu_client.dart';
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

  Widget _memoImage(Block b) {
    final hasFile = b.localPath.isNotEmpty && File(b.localPath).existsSync();
    Widget thumb;
    if (hasFile) {
      thumb = Image.file(File(b.localPath),
          height: 140, width: double.infinity, fit: BoxFit.cover);
    } else if (b.key.isNotEmpty) {
      thumb = FutureBuilder<String>(
        future: QiniuClient.publicUrl(b.key),
        builder: (_, snap) {
          if (!snap.hasData) {
            return Container(
                height: 140,
                color: Colors.grey[200],
                child: const Center(child: CircularProgressIndicator()));
          }
          return Image.network(
            snap.data!,
            height: 140,
            width: double.infinity,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => Container(
                height: 140,
                color: Colors.grey[200],
                child: Center(
                    child: Text('照片加载失败',
                        style: TextStyle(color: Colors.grey[600])))),
          );
        },
      );
    } else {
      thumb = Container(
          height: 140,
          color: Colors.grey[200],
          child: const Center(child: Text('暂无照片', style: TextStyle(color: Colors.grey))));
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: ClipRRect(borderRadius: BorderRadius.circular(8), child: thumb),
    );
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
              ? _memoImage(b)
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

  Future<void> _pickImage(ImageSource source) async {
    final picked = await ImagePicker().pickImage(source: source, imageQuality: 85);
    if (picked == null) return;
    setState(() {
      _blocks.add(Block(type: 'image', localPath: picked.path));
    });
  }

  Future<void> _save() async {
    final title = _titleCtrl.text.trim();
    final body = _bodyCtrl.text.trim();
    final hasImage = _blocks.any((b) => b.isImage);
    if (title.isEmpty && body.isEmpty && !hasImage) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('写点内容再保存')));
      return;
    }
    // 正文框拆成文字块，已选的图片块保留在后。
    final imageBlocks = _blocks.where((b) => b.isImage).toList();
    final textBlocks = body
        .split('\n')
        .where((t) => t.trim().isNotEmpty)
        .map((t) => Block(type: 'text', text: t))
        .toList();
    final blocks = <Block>[...textBlocks, ...imageBlocks];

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
          if (_blocks.any((b) => b.isImage)) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: _blocks
                  .where((b) => b.isImage)
                  .map((b) => ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: b.localPath.isNotEmpty && File(b.localPath).existsSync()
                            ? Image.file(File(b.localPath), width: 90, height: 90, fit: BoxFit.cover)
                            : Container(width: 90, height: 90, color: Colors.grey[200]),
                      ))
                  .toList(),
            ),
          ],
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () {
              showModalBottomSheet<void>(
                context: context,
                builder: (ctx) => SafeArea(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ListTile(
                        leading: const Icon(Icons.camera_alt),
                        title: const Text('拍照'),
                        onTap: () {
                          Navigator.pop(ctx);
                          _pickImage(ImageSource.camera);
                        },
                      ),
                      ListTile(
                        leading: const Icon(Icons.photo_library),
                        title: const Text('从相册选择'),
                        onTap: () {
                          Navigator.pop(ctx);
                          _pickImage(ImageSource.gallery);
                        },
                      ),
                    ],
                  ),
                ),
              );
            },
            icon: const Icon(Icons.image_outlined),
            label: const Text('插图片'),
          ),
        ],
      ),
    );
  }
}
