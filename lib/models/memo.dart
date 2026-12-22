import 'block.dart';

/// 随手记备忘录，和工作笔记分开存。
/// 只保留标题、正文和图片，不带位置、类型、人员、时间。对齐安卓端 Memo.java。
class Memo {
  int id = 0;
  String remoteId = '';
  String title = '';
  String body = '';
  List<Block> blocks = [];

  /// 0=待办，1=已完成
  int done = 0;

  /// 0=本地，1=上传中，2=已上传，3=失败
  int status = 0;
  String lastError = '';
  int createdAt = DateTime.now().millisecondsSinceEpoch;
  int updatedAt = DateTime.now().millisecondsSinceEpoch;

  /// 旧版纯文字字段，仅兼容历史数据，新备忘不再写
  String content = '';

  Memo();

  bool get isDone => done == 1;

  String statusText() {
    switch (status) {
      case 1:
        return '正在上传到七牛…';
      case 2:
        return '已上传备份';
      case 3:
        return '上传失败：${lastError.trim().isEmpty ? '点重新上传' : lastError}';
      default:
        return '仅保存在本机';
    }
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'remoteId': remoteId,
        'title': title,
        'body': body,
        'blocks': blocks.map((b) => b.toJson()).toList(),
        'done': done,
        'status': status,
        'lastError': lastError,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
        'content': content,
      };

  factory Memo.fromJson(Map<String, dynamic> json) {
    final m = Memo();
    m.id = (json['id'] as num? ?? 0).toInt();
    m.remoteId = (json['remoteId'] as String? ?? '');
    m.title = (json['title'] as String? ?? '');
    m.body = (json['body'] as String? ?? '');
    m.blocks = ((json['blocks'] as List?) ?? [])
        .map((e) => Block.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    m.done = (json['done'] as num? ?? 0).toInt();
    m.status = (json['status'] as num? ?? 0).toInt();
    m.lastError = (json['lastError'] as String? ?? '');
    m.createdAt = (json['createdAt'] as num? ?? m.createdAt).toInt();
    m.updatedAt = (json['updatedAt'] as num? ?? m.updatedAt).toInt();
    m.content = (json['content'] as String? ?? '');
    return m;
  }
}
