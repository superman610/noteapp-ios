import 'package:flutter/material.dart';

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

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final all = await NoteDatabase.instance.all();
    if (!mounted) return;
    setState(() {
      _notes = all.where((n) => n.starred == 1).toList();
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('重点标记')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _notes.isEmpty
              ? const EmptyHint(text: '还没有重点标记的笔记')
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 20),
                  itemCount: _notes.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, i) {
                    final n = _notes[i];
                    return Card(
                      elevation: 1,
                      child: ListTile(
                        leading: const Icon(Icons.star, color: Colors.amber),
                        title: Text(n.title.trim().isEmpty ? '（无标题）' : n.title,
                            style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text(metaLine(n)),
                        trailing: IconButton(
                          icon: const Icon(Icons.star_border),
                          onPressed: () async {
                            n.starred = 0;
                            await NoteDatabase.instance.update(n);
                            _load();
                          },
                        ),
                        onTap: () async {
                          await Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => DetailNotePage(noteId: n.id)),
                          );
                          _load();
                        },
                      ),
                    );
                  },
                ),
    );
  }
}
