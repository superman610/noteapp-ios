import 'package:flutter/material.dart';

import '../db/note_database.dart';
import '../models/note.dart';
import 'common.dart';
import 'detail_note_page.dart';

/// 搜索：本地按标题、位置、人员、类型、正文匹配。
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

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _all = await NoteDatabase.instance.all();
    if (!mounted) return;
    setState(() {
      _loaded = true;
      _result = _all;
    });
  }

  void _search(String kw) {
    final k = kw.trim().toLowerCase();
    setState(() {
      if (k.isEmpty) {
        _result = _all;
        return;
      }
      _result = _all.where((n) {
        final hay = [
          n.title,
          n.location,
          n.type,
          n.peopleText(),
          n.body,
          ...n.blocks.map((b) => b.text),
        ].join(' ').toLowerCase();
        return hay.contains(k);
      }).toList();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('搜索')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              controller: _ctrl,
              autofocus: true,
              onChanged: _search,
              decoration: const InputDecoration(
                hintText: '输入关键词，匹配标题 / 位置 / 人员 / 正文',
                prefixIcon: Icon(Icons.search),
              ),
            ),
          ),
          Expanded(
            child: !_loaded
                ? const Center(child: CircularProgressIndicator())
                : _result.isEmpty
                    ? const EmptyHint(text: '没有匹配的笔记')
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
                        itemCount: _result.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (_, i) {
                          final n = _result[i];
                          return Card(
                            elevation: 1,
                            child: ListTile(
                              title: Text(n.title.trim().isEmpty ? '（无标题）' : n.title,
                                  style: const TextStyle(fontWeight: FontWeight.w600)),
                              subtitle: Text(metaLine(n)),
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
          ),
        ],
      ),
    );
  }
}
