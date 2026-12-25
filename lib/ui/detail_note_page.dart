import 'package:flutter/material.dart';

import '../cloud/qiniu_client.dart';
import '../core/cloud_delete.dart';
import '../core/export_helper.dart';
import '../core/note_uploader.dart';
import '../core/password_gate.dart';
import '../core/share_helper.dart';
import '../db/note_database.dart';
import '../models/block.dart';
import '../models/note.dart';
import 'common.dart';
import 'edit_note_page.dart';
import 'image_viewer_page.dart';
import 'webview_page.dart';

/// 笔记详情查看。
class DetailNotePage extends StatefulWidget {
  final int noteId;
  const DetailNotePage({super.key, required this.noteId});

  @override
  State<DetailNotePage> createState() => _DetailNotePageState();
}

class _DetailNotePageState extends State<DetailNotePage> {
  Note? _note;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final n = await NoteDatabase.instance.get(widget.noteId);
    if (!mounted) return;
    setState(() {
      _note = n;
      _loading = false;
    });
  }

  Future<void> _toggleStar() async {
    final n = _note;
    if (n == null) return;
    n.starred = n.starred == 1 ? 0 : 1;
    await NoteDatabase.instance.update(n);
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _openWebView() async {
    final n = _note;
    if (n == null || n.status != 2) return;
    final key = QiniuClient.noteKey(n, 'html');
    final url = await QiniuClient.versionedUrl(n, key);
    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => WebViewPage(title: n.title, url: url)),
    );
  }

  Future<void> _retryUpload() async {
    final n = _note;
    if (n == null) return;
    NoteUploader.upload(n.id, onDone: (_) => _load(), onError: (m) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
    });
    _load();
  }

  Future<void> _deleteNote() async {
    final n = _note;
    if (n == null) return;
    final passed = await PasswordGate.require(context, message: '删除笔记前，请先输入密码。');
    if (!passed) return;

    String? scope = 'local';
    if (n.status == 2) {
      scope = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('删除这条笔记？'),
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
          title: const Text('删除这条笔记？'),
          content: const Text('这条还没上传云端，删掉后只在手机本地清除。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('删除')),
          ],
        ),
      );
      if (ok != true) return;
    }
    if (scope == null) return;

    if (scope == 'cloud') {
      try {
        await CloudDelete.deleteNote(n);
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('云端删除部分失败：$e')));
      }
    }
    await NoteDatabase.instance.delete(n.id);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _shareNote() async {
    final n = _note;
    if (n == null) return;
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
      await ShareHelper.shareText(ShareHelper.composeText([n]), subject: n.title);
    } else if (action == 'html') {
      try {
        final res = await ShareHelper.withLoading(context, '正在生成网页…', () async {
          final full = await ExportHelper.resolveWithCloud(n);
          final url = await ShareHelper.uploadMergeHtml([full]);
          return (url: url, title: full.title);
        });
        if (res == null) return;
        if (mounted) await ShareHelper.shareText('${res.title}\n${res.url}', subject: res.title);
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('生成网页失败：$e')));
      }
    } else if (action == 'pdf') {
      try {
        final f = await ShareHelper.withLoading(context, '正在生成 PDF…', () => ExportHelper.exportNotePdf(context, n));
        if (f == null) return;
        if (mounted) await ShareHelper.shareFile(f, subject: n.title);
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('生成 PDF 失败：$e')));
      }
    } else if (action == 'long') {
      try {
        final f = await ShareHelper.withLoading(context, '正在生成长图…', () => ExportHelper.exportNoteLongImage(context, n));
        if (f == null) return;
        if (mounted) await ShareHelper.shareFile(f, subject: n.title);
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('生成长图失败：$e')));
      }
    } else if (action == 'photos') {
      try {
        await ShareHelper.shareLocalPhotos([n]);
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final n = _note;
    if (n == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('详情')),
        body: const EmptyHint(text: '这条笔记不存在或已删除'),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('详情'),
        actions: [
          IconButton(
            tooltip: n.starred == 1 ? '取消重点' : '标为重点',
            onPressed: _toggleStar,
            icon: Icon(
              n.starred == 1 ? Icons.star : Icons.star_border,
              color: n.starred == 1 ? Colors.amber : Colors.white,
            ),
          ),
          IconButton(
            tooltip: '编辑',
            onPressed: () async {
              final passed = await PasswordGate.require(
                context,
                message: '修改笔记前，请先输入密码。',
              );
              if (!passed) return;
              if (!mounted) return;
              await Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => EditNotePage(note: n)),
              );
              _load();
            },
            icon: const Icon(Icons.edit),
          ),
          IconButton(
            tooltip: '分享',
            onPressed: _shareNote,
            icon: const Icon(Icons.share_outlined),
          ),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'retry') _retryUpload();
              if (v == 'web') _openWebView();
              if (v == 'delete') _deleteNote();
            },
            itemBuilder: (_) => [
              if (n.status == 3) const PopupMenuItem(value: 'retry', child: Text('重新上传')),
              if (n.status == 2) const PopupMenuItem(value: 'web', child: Text('网页查看')),
              const PopupMenuItem(value: 'delete', child: Text('删除', style: TextStyle(color: Colors.red))),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 60),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  n.title.trim().isEmpty ? '（无标题）' : n.title,
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                ),
              ),
              StatusBadge.chip(n),
            ],
          ),
          const SizedBox(height: 8),
          Text(metaLine(n), style: TextStyle(fontSize: 13, color: Colors.grey[700])),
          const SizedBox(height: 16),
          ...n.blocks.map((b) {
            if (b.isImage) return _imageBlock(b);
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                b.text,
                style: const TextStyle(fontSize: 15, height: 1.5),
              ),
            );
          }),
          if (n.blocks.isEmpty && n.body.trim().isNotEmpty)
            Text(n.body, style: const TextStyle(fontSize: 15, height: 1.5)),
          const SizedBox(height: 20),
          Text(n.statusText(), style: TextStyle(fontSize: 12, color: Colors.grey[600])),
        ],
      ),
    );
  }

  void _openViewer(Block b) {
    final n = _note;
    if (n == null) return;
    final imgs = n.blocks.where((x) => x.isImage).toList();
    final idx = imgs.indexOf(b);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ImageViewerPage(blocks: imgs, startIndex: idx < 0 ? 0 : idx),
      ),
    );
  }

  Widget _imageBlock(Block b) {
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
          if (b.text.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(b.text, style: TextStyle(fontSize: 12, color: Colors.grey[700])),
            ),
        ],
      ),
    );
  }
}
