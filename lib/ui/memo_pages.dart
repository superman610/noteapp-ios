import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../cloud/qiniu_client.dart';
import '../core/cloud_delete.dart';
import '../core/memo_uploader.dart';
import '../core/password_gate.dart';
import '../core/share_helper.dart';
import '../db/note_database.dart';
import '../models/block.dart';
import '../models/memo.dart';
import 'image_viewer_page.dart';

/// 备忘列表。
class MemoListPage extends StatefulWidget {
  const MemoListPage({super.key});

  @override
  State<MemoListPage> createState() => _MemoListPageState();
}

class _MemoListPageState extends State<MemoListPage> {
  List<Memo> _memos = [];
  bool _loading = true;
  final _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final m = await NoteDatabase.instance.allMemos();
    if (!mounted) return;
    setState(() {
      _memos = m;
      _loading = false;
    });
    MemoUploader.retryPending();
  }

  List<Memo> get _filtered {
    final k = _searchCtrl.text.trim().toLowerCase();
    if (k.isEmpty) return _memos;
    return _memos.where((m) {
      final text = [
        m.title,
        m.body,
        ...m.blocks.map((b) => b.text),
      ].join(' ').toLowerCase();
      return text.contains(k);
    }).toList();
  }

  Future<void> _openEdit([Memo? m]) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => MemoEditPage(memo: m)),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('备忘录'),
        actions: [
          IconButton(tooltip: '刷新', onPressed: _load, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                hintText: '搜索备忘标题和内容',
                prefixIcon: Icon(Icons.search),
              ),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : RefreshIndicator(
                    onRefresh: _load,
                    child: _filtered.isEmpty
                        ? ListView(children: const [Center(child: Padding(padding: EdgeInsets.all(32), child: Text('还没有备忘')))])
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(12, 10, 12, 20),
                            itemCount: _filtered.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 10),
                            itemBuilder: (_, i) => _card(_filtered[i]),
                          ),
                  ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 16),
          child: SizedBox(
            height: 50,
            child: FilledButton(
              onPressed: () => _openEdit(),
              child: const Text('＋ 新建备忘', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ),
          ),
        ),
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
          onPressed: () => _openEdit(m),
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

  void _openViewer(Block b) {
    final m = _memo;
    if (m == null) return;
    final imgs = m.blocks.where((x) => x.isImage).toList();
    final idx = imgs.indexOf(b);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ImageViewerPage(blocks: imgs, startIndex: idx < 0 ? 0 : idx),
      ),
    );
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
      child: GestureDetector(
        onTap: () => _openViewer(b),
        child: ClipRRect(borderRadius: BorderRadius.circular(8), child: thumb),
      ),
    );
  }

  Future<void> _shareMemo() async {
    final m = _memo;
    if (m == null) return;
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
              title: const Text('生成网页链接'),
              onTap: () => Navigator.pop(ctx, 'html'),
            ),
            ListTile(
              leading: const Icon(Icons.image_outlined),
              title: const Text('分享照片'),
              onTap: () => Navigator.pop(ctx, 'photos'),
            ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;

    if (action == 'text') {
      final text = ShareHelper.composeMemoText(m);
      if (text.trim().isEmpty) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('这条备忘没有可分享的文字')));
        return;
      }
      await ShareHelper.shareText(text, subject: m.title);
    } else if (action == 'html') {
      try {
        final url = await ShareHelper.uploadMemoHtml(m);
        if (mounted) await ShareHelper.shareText('${m.title}\n$url', subject: m.title);
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('生成网页失败：$e')));
      }
    } else if (action == 'photos') {
      try {
        await ShareHelper.shareMemoPhotos(m);
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _retryUpload() async {
    final m = _memo;
    if (m == null) return;
    MemoUploader.upload(m.id, onDone: (_) => _load(), onError: (msg) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    });
  }

  Future<void> _deleteMemo() async {
    final m = _memo;
    if (m == null) return;
    final passed = await PasswordGate.require(context, message: '删除备忘前，请先输入密码。');
    if (!passed) return;

    String? scope = 'local';
    if (m.status == 2) {
      scope = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('删除这条备忘？'),
          content: const Text('可以只删手机本地记录，也可以把七牛上的备忘一起删掉。'),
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
          title: const Text('删除这条备忘？'),
          content: const Text('这条还没上传云端，删掉后只在手机本地清除。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('删除', style: TextStyle(color: Colors.red))),
          ],
        ),
      );
      if (ok != true) return;
    }
    if (scope == null) return;

    if (scope == 'cloud') {
      await CloudDelete.deleteMemo(m);
    }
    await NoteDatabase.instance.deleteMemo(m.id);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _openEdit() async {
    final m = _memo;
    if (m == null) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => MemoEditPage(memo: m)),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final m = _memo;
    if (m == null) {
      return Scaffold(appBar: AppBar(title: const Text('备忘')), body: const Center(child: Text('备忘不存在')));
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('备忘详情'),
        actions: [
          IconButton(tooltip: '分享', onPressed: _shareMemo, icon: const Icon(Icons.share_outlined)),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'edit') _openEdit();
              if (v == 'retry') _retryUpload();
              if (v == 'delete') _deleteMemo();
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'edit', child: Text('编辑')),
              if (m.status == 3) const PopupMenuItem(value: 'retry', child: Text('重新上传')),
              const PopupMenuItem(value: 'delete', child: Text('删除', style: TextStyle(color: Colors.red))),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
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
          const SizedBox(height: 16),
          Text(m.statusText(), style: TextStyle(fontSize: 12, color: Colors.grey[600])),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 16),
          child: SizedBox(
            height: 50,
            child: FilledButton(
              onPressed: _openEdit,
              child: const Text('编辑这条备忘', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ),
          ),
        ),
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
      MemoUploader.upload(m.id);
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
    MemoUploader.upload(m.id);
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
