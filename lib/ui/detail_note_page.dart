import 'package:flutter/material.dart';

import '../db/note_database.dart';
import '../models/note.dart';
import 'common.dart';
import 'edit_note_page.dart';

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
            tooltip: '编辑',
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => EditNotePage(note: n)),
              );
              _load();
            },
            icon: const Icon(Icons.edit),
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

  Widget _imageBlock(dynamic b) {
    final hasFile = (b.localPath as String).isNotEmpty;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            height: 160,
            decoration: BoxDecoration(
              color: Colors.grey[200],
              borderRadius: BorderRadius.circular(8),
            ),
            child: Center(
              child: Text(
                hasFile ? '本地照片' : '云端照片（待接入懒加载）',
                style: TextStyle(color: Colors.grey[600], fontSize: 13),
              ),
            ),
          ),
          if (b.text.toString().trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(b.text, style: TextStyle(fontSize: 12, color: Colors.grey[700])),
            ),
        ],
      ),
    );
  }
}
