import 'dart:io';

import 'package:flutter/material.dart';

import 'block.dart';

/// 工作笔记。对齐安卓端 Note.java。
class Note {
  int id = 0;
  String remoteId = '';
  String title = '';
  String location = '';
  String type = '巡检';
  int eventTime = DateTime.now().millisecondsSinceEpoch;
  String body = '';
  List<Block> blocks = [];
  List<String> people = [];
  List<String> photoPaths = [];
  List<String> photoKeys = [];

  /// 0=本地，1=上传中，2=已上传，3=失败
  int status = 0;

  /// 1=重点标记
  int starred = 0;
  String lastError = '';
  int createdAt = DateTime.now().millisecondsSinceEpoch;
  int updatedAt = DateTime.now().millisecondsSinceEpoch;

  /// 云端这份笔记文字文件的上传时间（七牛 putTime），增量比对用
  int cloudPutTime = 0;

  /// 仅内存用：修改前笔记所在的云端日期目录，改日期上传后删旧目录残留，不写库
  String oldDayPath = '';

  Note();

  DateTime get eventDate => DateTime.fromMillisecondsSinceEpoch(eventTime);

  String dateText() => _fmt(eventDate, 'yyyy.MM.dd HH:mm');
  String dateOnly() => _fmt(eventDate, 'yyyy.MM.dd');
  String timeOnly() => _fmt(eventDate, 'HH:mm');
  String dayPath() => _fmt(eventDate, 'yyyy/MM/dd');

  List<Block> imageBlocks() =>
      blocks.where((b) => b.isImage).toList();

  /// 应有照片数：本地文件真在，或云端有编号，都算一张；路径失效的不算。
  int countPhotos() {
    var c = 0;
    for (final b in imageBlocks()) {
      final hasKey = b.key.isNotEmpty;
      final hasFile = b.localPath.isNotEmpty && File(b.localPath).existsSync();
      if (hasKey || hasFile) c++;
    }
    return c;
  }

  void syncPhotoLists() {
    photoPaths = [];
    photoKeys = [];
    for (final b in imageBlocks()) {
      photoPaths.add(b.localPath);
      photoKeys.add(b.key);
    }
  }

  String statusText() {
    switch (status) {
      case 1:
        return '正在上传到七牛…';
      case 2:
        return '已上传，可分享链接/PDF/长图/照片';
      case 3:
        return lastError.trim().isEmpty
            ? '上传失败，可点重新上传'
            : '上传失败：$lastError';
      default:
        return '已保存在手机本地，尚未上传';
    }
  }

  String peopleText() {
    final sb = StringBuffer();
    for (final name in people) {
      final t = name.trim();
      if (t.isEmpty) continue;
      if (sb.length > 0) sb.write('、');
      sb.write(t);
    }
    return sb.toString();
  }

  static String _fmt(DateTime d, String pattern) {
    // 安卓端用 SimpleDateFormat，这里手工拼，避免引入 intl。
    String two(int v) => v.toString().padLeft(2, '0');
    final y = d.year.toString();
    final m = two(d.month);
    final day = two(d.day);
    final hh = two(d.hour);
    final mm = two(d.minute);
    switch (pattern) {
      case 'yyyy.MM.dd HH:mm':
        return '$y.$m.$day $hh:$mm';
      case 'yyyy.MM.dd':
        return '$y.$m.$day';
      case 'HH:mm':
        return '$hh:$mm';
      case 'yyyy/MM/dd':
        return '$y/$m/$day';
      default:
        return '$y.$m.$day';
    }
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'remoteId': remoteId,
        'title': title,
        'location': location,
        'type': type,
        'eventTime': eventTime,
        'body': body,
        'blocks': blocks.map((b) => b.toJson()).toList(),
        'people': people,
        'photoPaths': photoPaths,
        'photoKeys': photoKeys,
        'status': status,
        'starred': starred,
        'lastError': lastError,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
        'cloudPutTime': cloudPutTime,
      };

  factory Note.fromJson(Map<String, dynamic> json) {
    final n = Note();
    n.id = (json['id'] as num? ?? 0).toInt();
    n.remoteId = (json['remoteId'] as String? ?? '');
    n.title = (json['title'] as String? ?? '');
    n.location = (json['location'] as String? ?? '');
    n.type = (json['type'] as String? ?? '巡检');
    n.eventTime = (json['eventTime'] as num? ?? n.eventTime).toInt();
    n.body = (json['body'] as String? ?? '');
    n.blocks = ((json['blocks'] as List?) ?? [])
        .map((e) => Block.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    n.people = ((json['people'] as List?) ?? [])
        .map((e) => e.toString())
        .toList();
    n.photoPaths = ((json['photoPaths'] as List?) ?? [])
        .map((e) => e.toString())
        .toList();
    n.photoKeys = ((json['photoKeys'] as List?) ?? [])
        .map((e) => e.toString())
        .toList();
    n.status = (json['status'] as num? ?? 0).toInt();
    n.starred = (json['starred'] as num? ?? 0).toInt();
    n.lastError = (json['lastError'] as String? ?? '');
    n.createdAt = (json['createdAt'] as num? ?? n.createdAt).toInt();
    n.updatedAt = (json['updatedAt'] as num? ?? n.updatedAt).toInt();
    n.cloudPutTime = (json['cloudPutTime'] as num? ?? 0).toInt();
    return n;
  }
}

/// 供界面层取色等辅助（占位，后续补）。
extension NoteColor on Note {
  Color get statusColor => switch (status) {
        2 => Colors.green,
        3 => Colors.red,
        _ => Colors.grey,
      };
}
