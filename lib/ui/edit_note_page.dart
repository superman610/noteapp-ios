import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../core/draft_store.dart';
import '../core/location_resolver.dart';
import '../core/note_uploader.dart';
import '../core/photo_store.dart';
import '../core/prefs.dart';
import '../db/note_database.dart';
import '../models/block.dart';
import '../models/note.dart';
import 'common.dart';
import 'image_viewer_page.dart';

/// 新建 / 编辑笔记。
class EditNotePage extends StatefulWidget {
  final Note? note;
  final String? draftId;
  const EditNotePage({super.key, this.note, this.draftId});

  @override
  State<EditNotePage> createState() => _EditNotePageState();
}

class _EditNotePageState extends State<EditNotePage> {
  late TextEditingController _titleCtrl;
  late TextEditingController _locationCtrl;
  late DateTime _eventTime;
  late String _type;
  late List<Block> _blocks;
  late Set<String> _people;
  late List<String> _typeOptions;
  bool _locationTouched = false;
  final TextEditingController _tempPerson = TextEditingController();
  List<String> _locationPool = [];
  final Map<Block, TextEditingController> _ctrls = {};

  String? _draftId;
  bool _saved = false;
  Timer? _draftTimer;

  bool get _editing => widget.note != null;

  @override
  void initState() {
    super.initState();
    final n = widget.note;
    _titleCtrl = TextEditingController(text: n?.title ?? '');
    _locationCtrl = TextEditingController(text: n?.location ?? '');
    _eventTime = DateTime.fromMillisecondsSinceEpoch(
        n?.eventTime ?? DateTime.now().millisecondsSinceEpoch);
    _type = n?.type ?? '巡检';
    _blocks = n?.blocks.map((b) => b.copy()).toList() ?? [Block(type: 'text', text: '')];
    if (_blocks.isEmpty) _blocks = [Block(type: 'text', text: '')];
    _people = Set<String>.from(n?.people ?? []);
    _typeOptions = ['巡检', '报修'];
    for (final b in _blocks) {
      if (!b.isImage) _ctrls[b] = TextEditingController(text: b.text);
    }
    _loadOptions();
    _loadDraft();
  }

  Future<void> _loadDraft() async {
    final id = widget.draftId;
    if (id == null || id.trim().isEmpty) return;
    final draft = await DraftStore.load(id);
    if (draft == null || !mounted) return;
    _draftId = draft.draftId;
    _titleCtrl.text = draft.title;
    _locationCtrl.text = draft.location;
    _locationTouched = draft.location.trim().isNotEmpty;
    _eventTime = DateTime.fromMillisecondsSinceEpoch(draft.eventTime);
    _type = draft.type;
    _people = Set<String>.from(draft.people);
    _blocks = draft.blocks.map((b) => b.copy()).toList();
    if (_blocks.isEmpty) _blocks = [Block(type: 'text', text: '')];
    _ctrls.clear();
    for (final b in _blocks) {
      if (!b.isImage) _ctrls[b] = TextEditingController(text: b.text);
    }
    setState(() {});
  }

  Draft _collectDraft() {
    final d = Draft();
    d.draftId = _draftId ?? '';
    d.title = _titleCtrl.text.trim();
    d.location = _locationCtrl.text.trim();
    d.type = _type;
    d.eventTime = _eventTime.millisecondsSinceEpoch;
    d.people = _people.toList();
    d.blocks = _collectBlocks();
    return d;
  }

  void _scheduleDraftSave() {
    if (_editing) return;
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 800), _saveDraftNow);
  }

  Future<void> _saveDraftNow() async {
    if (_editing || _saved) return;
    final draft = _collectDraft();
    if (!DraftStore.hasContent(draft)) return;
    _draftId = await DraftStore.save(draft);
  }

  Future<void> _pickFromCamera() async {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.camera,
      imageQuality: 85,
      maxWidth: 1600,
    );
    if (picked == null) return;
    final path = await PhotoStore.persistPicked(picked);
    setState(() {
      _blocks.add(Block(type: 'image', localPath: path));
    });
    _scheduleDraftSave();
  }

  Future<void> _pickFromGallery() async {
    final picked = await ImagePicker().pickMultiImage(
      imageQuality: 85,
      maxWidth: 1600,
    );
    if (picked.isEmpty) return;
    for (final x in picked) {
      final path = await PhotoStore.persistPicked(x);
      _blocks.add(Block(type: 'image', localPath: path));
    }
    setState(() {});
    _scheduleDraftSave();
  }

  /// 收块：空文字丢掉；图片块本地文件在、或云端已有编号才保留。
  List<Block> _collectBlocks() {
    final kept = <Block>[];
    for (final b in _blocks) {
      if (b.isImage) {
        final localOk = b.localPath.isNotEmpty && File(b.localPath).existsSync();
        if (localOk || b.key.isNotEmpty) kept.add(b);
      } else {
        final t = b.text.trim();
        if (t.isNotEmpty) {
          b.text = t;
          kept.add(b);
        }
      }
    }
    return kept;
  }

  Future<void> _loadOptions() async {
    final types = await Prefs.types();
    final people = await Prefs.people();
    _locationPool = await Prefs.locations();
    if (!mounted) return;
    setState(() {
      _typeOptions = types;
      // 新建且没有草稿要恢复时，默认取排序后的第一项；草稿恢复会用草稿类型。
      final hasDraft = widget.draftId != null && widget.draftId!.trim().isNotEmpty;
      if (!_editing && !hasDraft && types.isNotEmpty) _type = types.first;
      if (!_typeOptions.contains(_type)) _typeOptions.add(_type);
    });
    // 人员名单用于渲染复选框，暂存到内存供下方读取
    _peoplePool = people;
  }

  List<String> _peoplePool = [];

  /// 拼标题：日期 + 位置 + 正文首句事件。对齐安卓本地规则。
  void _refreshTitle() {
    final date = '${_eventTime.year}.${_two(_eventTime.month)}.${_two(_eventTime.day)}';
    final loc = _locationCtrl.text.trim();
    final event = _extractEvent();
    final prefix = date + (loc.isEmpty ? '' : ' 【$loc】');
    final newTitle = prefix + (event.isEmpty ? '' : ' $event');
    if (_titleCtrl.text != newTitle) {
      _titleCtrl.text = newTitle;
    }
  }

  String _extractEvent() {
    for (final b in _blocks) {
      if (b.type != 'text') continue;
      var t = b.text.replaceAll('[图片]', '').trim();
      if (t.isEmpty) continue;
      // 去掉开头房号编码段
      t = t.replaceFirst(RegExp(r'^\s*[0-9A-Za-z]+(?:[-—][0-9A-Za-z]+)*\s*'), '');
      t = t.replaceAll(RegExp(r'^[，。、：:；;\s]+'), '').trim();
      t = t.replaceAll(RegExp(r'[。，、；;！!？?]+$'), '').trim();
      if (t.isEmpty) continue;
      final parts = t.split(RegExp(r'[，。、；;！!？?\n]+'));
      var event = parts.first.trim();
      if (event.length <= 3 && parts.length > 1) event = '$event，${parts[1].trim()}';
      if (event.length > 16) event = event.substring(0, 16);
      return event.replaceAll(RegExp(r'[，。、；;\s]+$'), '').trim();
    }
    return '';
  }

  String _two(int v) => v.toString().padLeft(2, '0');

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _eventTime,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (d == null) return;
    setState(() {
      _eventTime = DateTime(d.year, d.month, d.day, _eventTime.hour, _eventTime.minute);
    });
    _refreshTitle();
    _scheduleDraftSave();
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_eventTime),
    );
    if (t == null) return;
    setState(() {
      _eventTime = DateTime(_eventTime.year, _eventTime.month, _eventTime.day,
          t.hour, t.minute);
    });
    _refreshTitle();
    _scheduleDraftSave();
  }

  String _mergedBody() {
    final sb = StringBuffer();
    for (final b in _blocks) {
      if (b.type != 'text') continue;
      final t = b.text.replaceAll('[图片]', '').trim();
      if (t.isEmpty) continue;
      if (sb.length > 0) sb.write('\n');
      sb.write(t);
    }
    return sb.toString();
  }

  void _autoFillLocation() {
    if (_locationTouched && _locationCtrl.text.trim().isNotEmpty) return;
    final loc = LocationResolver.resolve(_mergedBody(), _locationPool);
    if (loc.isNotEmpty) {
      _locationCtrl.text = loc;
      _refreshTitle();
    }
  }

  Future<void> _save() async {
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('请先填写标题')));
      return;
    }
    final location = _locationCtrl.text.trim();
    final body = _mergedBody();

    if (_editing) {
      final note = widget.note!;
      note.title = title;
      note.location = location;
      note.type = _type;
      note.oldDayPath = note.dayPath();
      note.eventTime = _eventTime.millisecondsSinceEpoch;
      note.body = body;
      note.blocks = _collectBlocks();
      note.people = _people.toList();
      note.syncPhotoLists();
      note.lastError = '';
      note.updatedAt = DateTime.now().millisecondsSinceEpoch;
      await NoteDatabase.instance.update(note);
      NoteUploader.upload(note.id, oldDayPath: note.oldDayPath);
      if (mounted) Navigator.pop(context);
      return;
    }

    final note = Note();
    note.remoteId = const Uuid().v4();
    note.title = title;
    note.location = location;
    note.type = _type;
    note.eventTime = _eventTime.millisecondsSinceEpoch;
    note.body = body;
    note.blocks = _collectBlocks();
    note.people = _people.toList();
    note.syncPhotoLists();
    note.createdAt = DateTime.now().millisecondsSinceEpoch;
    note.updatedAt = note.createdAt;
    await NoteDatabase.instance.insert(note);
    _saved = true;
    _draftTimer?.cancel();
    if (_draftId != null) {
      await DraftStore.delete(_draftId!);
      _draftId = null;
    }
    NoteUploader.upload(note.id, oldDayPath: note.oldDayPath);
    if (mounted) Navigator.pop(context);
  }

  @override
  void dispose() {
    _draftTimer?.cancel();
    if (!_editing && !_saved) _saveDraftNow();
    _titleCtrl.dispose();
    _locationCtrl.dispose();
    _tempPerson.dispose();
    for (final c in _ctrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_editing ? '编辑笔记' : '新建笔记'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 120),
        children: [
          _field(
            label: '标题',
            child: TextField(
              controller: _titleCtrl,
              decoration: const InputDecoration(hintText: '标题自动由日期、位置和正文事项组成，可手动改'),
              onChanged: (_) => _scheduleDraftSave(),
            ),
          ),
          _field(
            label: '位置',
            child: TextField(
              controller: _locationCtrl,
              onChanged: (v) {
                _locationTouched = true;
                _refreshTitle();
                _scheduleDraftSave();
              },
              decoration: const InputDecoration(hintText: '例如：4-2-2102'),
            ),
          ),
          _field(
            label: '类型',
            child: DropdownButtonFormField<String>(
              value: _typeOptions.contains(_type) ? _type : null,
              items: _typeOptions
                  .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                  .toList(),
              onChanged: (v) => setState(() {
                _type = v ?? _type;
                _scheduleDraftSave();
              }),
            ),
          ),
          _field(label: '人员', child: _buildPeople()),
          _field(
            label: '日期和时间',
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _pickDate,
                    child: Text('${_two(_eventTime.month)}.${_two(_eventTime.day)}'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton(
                    onPressed: _pickTime,
                    child: Text('${_two(_eventTime.hour)}:${_two(_eventTime.minute)}'),
                  ),
                ),
              ],
            ),
          ),
          _field(label: '正文和附图', child: _buildBlocks()),
          const Text('可以先写一段说明，再插入照片；照片下面也能单独写介绍。',
              style: TextStyle(fontSize: 12, color: Colors.grey)),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 16),
          child: SizedBox(
            height: 50,
            child: FilledButton(
              onPressed: _save,
              child: const Text('保存并上传', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _field({required String label, required Widget child}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
          const SizedBox(height: 6),
          child,
        ],
      ),
    );
  }

  Widget _buildPeople() {
    final people = _peoplePool;
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        ...people.map((p) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Checkbox(
                  value: _people.contains(p),
                  onChanged: (v) => setState(() {
                    if (v == true) {
                      _people.add(p);
                    } else {
                      _people.remove(p);
                    }
                    _scheduleDraftSave();
                  }),
                ),
                Text(p),
              ],
            )),
        SizedBox(
          width: 160,
          child: TextField(
            controller: _tempPerson,
            decoration: const InputDecoration(hintText: '临时人员姓名'),
            onSubmitted: (v) {
              final t = v.trim();
              if (t.isEmpty) return;
              setState(() {
                _people.add(t);
                _peoplePool.add(t);
                _scheduleDraftSave();
              });
              _tempPerson.clear();
            },
          ),
        ),
      ],
    );
  }

  Widget _buildBlocks() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ..._blocks.asMap().entries.map((entry) {
          final i = entry.key;
          final b = entry.value;
          if (b.isImage) return _imageBlock(b, i);
          return _textBlock(b, i);
        }),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () {
                  final nb = Block(type: 'text', text: '');
                  setState(() {
                    _blocks.add(nb);
                    _ctrls[nb] = TextEditingController();
                  });
                  _refreshTitle();
                  _scheduleDraftSave();
                },
                icon: const Icon(Icons.edit, size: 18),
                label: buttonLabel('加文字'),
              ),
            ),
            const SizedBox(width: 5),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _pickFromCamera(),
                icon: const Icon(Icons.camera_alt, size: 18),
                label: buttonLabel('拍照附图'),
              ),
            ),
            const SizedBox(width: 5),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _pickFromGallery(),
                icon: const Icon(Icons.photo_library, size: 18),
                label: buttonLabel('相册附图'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _textBlock(Block b, int i) {
    final ctrl = _ctrls[b]!;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              minLines: 2,
              maxLines: null,
              controller: ctrl,
              onChanged: (v) {
                b.text = v;
                _autoFillLocation();
                _refreshTitle();
                _scheduleDraftSave();
              },
              decoration: const InputDecoration(hintText: '这段文字内容'),
            ),
          ),
          IconButton(
            onPressed: () => setState(() {
              if (_blocks.length > 1) {
                final removed = _blocks.removeAt(i);
                _ctrls.remove(removed);
              }
              _refreshTitle();
              _scheduleDraftSave();
            }),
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
          const SizedBox(height: 4),
          Text('现场照片', style: TextStyle(fontSize: 11, color: Colors.grey[600])),
          Align(
            alignment: Alignment.centerRight,
            child: IconButton(
              onPressed: () => setState(() => _blocks.removeAt(i)),
              icon: const Icon(Icons.delete_outline, color: Colors.grey),
            ),
          ),
        ],
      ),
    );
  }
}
