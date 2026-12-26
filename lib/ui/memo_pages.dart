import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../core/cloud_delete.dart';
import '../core/cloud_sync.dart';
import '../core/export_helper.dart';
import '../core/memo_uploader.dart';
import '../core/password_gate.dart';
import '../core/photo_store.dart';
import '../core/share_helper.dart';
import '../db/note_database.dart';
import '../models/block.dart';
import '../models/memo.dart';
import 'common.dart';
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
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    MemoUploader.addListener(_onMemoUploadChanged);
    _load();
    _pollTimer = Timer.periodic(const Duration(seconds: 20), (_) => _syncSilent());
  }

  @override
  void dispose() {
    MemoUploader.removeListener(_onMemoUploadChanged);
    _pollTimer?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  /// 备忘上传一开始/传完/失败时，顺手重读本地列表，让角标跟着变。
  void _onMemoUploadChanged() {
    if (mounted) _reload();
  }

  Future<void> _syncSilent() async {
    final r = await CloudSync.sync();
    if (!mounted) return;
    final changed = (r['added'] ?? 0) + (r['updated'] ?? 0) + (r['purgedMemos'] ?? 0);
    if (changed > 0) _reload();
  }

  Future<void> _load({bool manual = false}) async {
    final m = await NoteDatabase.instance.allMemos();
    if (!mounted) return;
    setState(() {
      _memos = m;
      _loading = false;
    });
    MemoUploader.retryPending();
    CloudSync.sync(manual: manual).then((r) {
      if (!mounted) return;
      final changed = (r['added'] ?? 0) + (r['updated'] ?? 0) + (r['purgedMemos'] ?? 0);
      if (changed > 0) _reload();
    });
  }

  Future<void> _reload() async {
    final m = await NoteDatabase.instance.allMemos();
    if (!mounted) return;
    setState(() => _memos = m);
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
                    onRefresh: () => _load(manual: true),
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
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: () => _openViewer(b),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: CachedImage(block: b, adaptive: true),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(imageStatusHint(b),
                style: TextStyle(fontSize: 11, color: Colors.grey[600])),
          ),
        ],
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
              leading: const Icon(Icons.picture_as_pdf_outlined),
              title: const Text('分享 PDF'),
              onTap: () => Navigator.pop(ctx, 'pdf'),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('分享长图'),
              onTap: () => Navigator.pop(ctx, 'long'),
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
        final url = await ShareHelper.withLoading(context, '正在生成网页…', () => ShareHelper.uploadMemoHtml(m));
        if (url == null) return;
        if (mounted) await ShareHelper.shareText('${m.title}\n$url', subject: m.title);
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('生成网页失败：$e')));
      }
    } else if (action == 'pdf') {
      try {
        final f = await ShareHelper.withLoading(context, '正在生成 PDF…', () => ExportHelper.exportMemoPdf(context, m));
        if (f == null) return;
        if (mounted) await ShareHelper.shareFile(f, subject: m.title);
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('生成 PDF 失败：$e')));
      }
    } else if (action == 'long') {
      try {
        final f = await ShareHelper.withLoading(context, '正在生成长图…', () => ExportHelper.exportMemoLongImage(context, m));
        if (f == null) return;
        if (mounted) await ShareHelper.shareFile(f, subject: m.title);
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('生成长图失败：$e')));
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
  late List<Block> _blocks;
  final Map<Block, TextEditingController> _ctrls = {};
  bool get _editing => widget.memo != null;

  @override
  void initState() {
    super.initState();
    final m = widget.memo;
    _titleCtrl = TextEditingController(text: m?.title ?? '');
    _blocks = m?.blocks.map((b) => b.copy()).toList() ?? [Block(type: 'text', text: '')];
    if (_blocks.isEmpty) _blocks = [Block(type: 'text', text: '')];
    for (final b in _blocks) {
      _ctrls[b] = TextEditingController(text: b.text);
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    for (final c in _ctrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _ctrl(Block b) => _ctrls[b]!;

  void _addTextAfter(int index) {
    final nb = Block(type: 'text', text: '');
    _blocks.insert(index + 1, nb);
    _ctrls[nb] = TextEditingController();
    setState(() {});
  }

  void _removeAt(int i) {
    final removed = _blocks.removeAt(i);
    _ctrls.remove(removed)?.dispose();
    setState(() {});
  }

  Future<void> _pickFromCamera(int index) async {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.camera,
      imageQuality: 85,
      maxWidth: 1600,
    );
    if (picked == null) return;
    final path = await PhotoStore.persistPicked(picked);
    final nb = Block(type: 'image', localPath: path);
    _blocks.insert(index + 1, nb);
    _ctrls[nb] = TextEditingController();
    if (mounted) setState(() {});
  }

  Future<void> _pickFromGallery(int index) async {
    final picked = await ImagePicker().pickMultiImage(
      imageQuality: 85,
      maxWidth: 1600,
    );
    if (picked.isEmpty) return;
    var at = index + 1;
    for (final x in picked) {
      final path = await PhotoStore.persistPicked(x);
      final nb = Block(type: 'image', localPath: path);
      _blocks.insert(at, nb);
      _ctrls[nb] = TextEditingController();
      at++;
    }
    if (mounted) setState(() {});
  }

  Future<void> _showImageMenu(int index) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt),
              title: const Text('拍照'),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('从相册选择'),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == ImageSource.camera) {
      await _pickFromCamera(index);
    } else if (source == ImageSource.gallery) {
      await _pickFromGallery(index);
    }
  }

  Future<void> _save() async {
    final title = _titleCtrl.text.trim();
    final kept = <Block>[];
    final bodySb = StringBuffer();
    for (final b in _blocks) {
      if (b.isImage) {
        final localOk = b.localPath.isNotEmpty && File(b.localPath).existsSync();
        if (localOk || b.key.isNotEmpty) kept.add(b);
      } else {
        final t = _ctrl(b).text.trim();
        b.text = t;
        if (t.isNotEmpty) {
          kept.add(b);
          if (bodySb.length > 0) bodySb.write('\n');
          bodySb.write(t);
        }
      }
    }
    final body = bodySb.toString();
    final hasImage = kept.any((b) => b.isImage);
    if (title.isEmpty && body.isEmpty && !hasImage) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('写点内容再保存')));
      }
      return;
    }
    var finalTitle = title;
    if (finalTitle.isEmpty) {
      finalTitle = body.length > 20 ? body.substring(0, 20) : body;
    }

    if (_editing) {
      final m = widget.memo!;
      m.title = finalTitle;
      m.body = body;
      m.content = body;
      m.blocks = kept;
      m.updatedAt = DateTime.now().millisecondsSinceEpoch;
      await NoteDatabase.instance.updateMemo(m);
      MemoUploader.upload(m.id);
      if (mounted) Navigator.pop(context);
      return;
    }

    final m = Memo();
    m.remoteId = const Uuid().v4();
    m.title = finalTitle;
    m.body = body;
    m.content = body;
    m.blocks = kept;
    m.createdAt = DateTime.now().millisecondsSinceEpoch;
    m.updatedAt = m.createdAt;
    await NoteDatabase.instance.insertMemo(m);
    MemoUploader.upload(m.id);
    if (mounted) Navigator.pop(context);
  }

  Widget _textBlock(Block b, int i) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: TextField(
              controller: _ctrl(b),
              minLines: 2,
              maxLines: null,
              onChanged: (v) => b.text = v,
              decoration: const InputDecoration(hintText: '这段文字内容'),
            ),
          ),
          IconButton(
            onPressed: () => _removeAt(i),
            icon: const Icon(Icons.delete_outline, color: Colors.grey),
          ),
        ],
      ),
    );
  }

  void _openViewer(Block b) {
    final imgs = _blocks.where((x) => x.isImage).toList();
    final idx = imgs.indexOf(b);
    if (imgs.isEmpty) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ImageViewerPage(blocks: imgs, startIndex: idx < 0 ? 0 : idx),
      ),
    );
  }

  Widget _imageBlock(Block b, int i) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: () => _openViewer(b),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: CachedImage(block: b, adaptive: true),
            ),
          ),
          TextField(
            controller: _ctrl(b),
            minLines: 1,
            maxLines: 2,
            onChanged: (v) => b.text = v,
            decoration: const InputDecoration(hintText: '给这张图加一句说明（可选）'),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () => _removeAt(i),
              icon: const Icon(Icons.delete_outline, color: Colors.red),
              label: const Text('删除这张图', style: TextStyle(color: Colors.red)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _insertRow(int i) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => _addTextAfter(i),
              icon: const Icon(Icons.edit, size: 18),
              label: buttonLabel('＋ 插文字'),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => _showImageMenu(i),
              icon: const Icon(Icons.image_outlined, size: 18),
              label: buttonLabel('＋ 插图片'),
            ),
          ),
        ],
      ),
    );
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
          for (var i = 0; i < _blocks.length; i++) ...[
            _blocks[i].isImage ? _imageBlock(_blocks[i], i) : _textBlock(_blocks[i], i),
            _insertRow(i),
          ],
        ],
      ),
    );
  }
}
