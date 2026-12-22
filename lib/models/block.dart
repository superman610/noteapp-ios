/// 图文块：一段文字或一张照片。
/// 对齐安卓端 Block.java，字段含义保持一致。
class Block {
  /// text=文字段落，image=图片
  String type;

  /// 文字内容，或图片说明
  String text;

  /// 高清图本地路径
  String localPath;

  /// 高清图云端编号
  String key;

  /// 小图云端编号（浏览页先看的那份）
  String thumbKey;

  /// 小图本地路径，仅内存用，不写进数据库
  String thumbLocal;

  Block({
    this.type = 'text',
    this.text = '',
    this.localPath = '',
    this.key = '',
    this.thumbKey = '',
    this.thumbLocal = '',
  });

  bool get isImage => type == 'image';

  factory Block.fromJson(Map<String, dynamic> json) => Block(
        type: (json['type'] as String? ?? 'text'),
        text: (json['text'] as String? ?? ''),
        localPath: (json['localPath'] as String? ?? ''),
        key: (json['key'] as String? ?? ''),
        thumbKey: (json['thumbKey'] as String? ?? ''),
        thumbLocal: (json['thumbLocal'] as String? ?? ''),
      );

  Map<String, dynamic> toJson() => {
        'type': type,
        'text': text,
        'localPath': localPath,
        'key': key,
        'thumbKey': thumbKey,
        // thumbLocal 是内存字段，不落库
      };

  Block copy() => Block(
        type: type,
        text: text,
        localPath: localPath,
        key: key,
        thumbKey: thumbKey,
        thumbLocal: thumbLocal,
      );
}
