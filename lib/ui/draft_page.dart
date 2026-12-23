import 'package:flutter/material.dart';

import '../core/draft_store.dart';
import 'common.dart';
import 'edit_note_page.dart';

/// 草稿箱：本地没写完的临时内容，按保存时间倒序。
class DraftPage extends StatefulWidget {
  const DraftPage({super.key});

  @override
  State<DraftPage> createState() => _DraftPageState();
}

class _DraftPageState extends State<DraftPage> {
  List<Draft> _drafts = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final drafts = await DraftStore.list();
    if (!mounted) return;
    setState(() {
      _drafts = drafts;
      _loading = false;
    });
  }

  String _preview(Draft d) {
    final texts = <String>[];
    var hasImage = false;
    for (final b in d.blocks) {
      if (b.type == 'image') {
        hasImage = true;
      } else if (b.type == 'text' && b.text.trim().isNotEmpty) {
        texts.add(b.text.trim());
      }
    }
    var result = texts.join(' ');
    if (result.length > 40) result = '${result.substring(0, 40)}…';
    if (hasImage) result = result.isEmpty ? '（含图片）' : '$result （含图片）';
    return result;
  }

  String _time(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}.${two(t.month)}.${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  Future<void> _openDraft(Draft d) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => EditNotePage(draftId: d.draftId)),
    );
    _load();
  }

  Future<void> _confirmDelete(Draft d) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除这条草稿？'),
        content: const Text('草稿只是没写完的临时内容，删掉后不能恢复。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    await DraftStore.delete(d.draftId);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('草稿箱')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _drafts.isEmpty
              ? const EmptyHint(text: '没有草稿，新建笔记时未保存的内容会自动存到这里')
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 20),
                    itemCount: _drafts.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, i) => _buildCard(_drafts[i]),
                  ),
                ),
    );
  }

  Widget _buildCard(Draft d) {
    final title = d.title.trim().isEmpty ? '无标题草稿' : d.title.trim();
    final preview = _preview(d);
    return Card(
      elevation: 1,
      child: InkWell(
        onTap: () => _openDraft(d),
        onLongPress: () => _confirmDelete(d),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Text(_time(d.savedAt),
                        style: TextStyle(fontSize: 12, color: Colors.grey[600])),
                    if (preview.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(preview,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: Colors.grey[700])),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 10),
              TextButton(
                onPressed: () => _confirmDelete(d),
                child: const Text('删除', style: TextStyle(color: Colors.red)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
