import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../core/app_log.dart';
import '../core/crypto_util.dart';
import '../core/prefs.dart';
import '../models/memo.dart';
import '../models/note.dart';

/// 七牛直连客户端：签名、上传、列举、删除、公开链接。
/// 对齐安卓端 QiniuClient.java，key 编号规则和域名拼接保持一致。
class QiniuClient {
  QiniuClient._();

  static const _uuid = Uuid();

  // ===== 编号与链接（纯逻辑，可单测）=====

  static String noteKey(Note n, String suffix) =>
      'notes/${n.dayPath()}/${n.remoteId}.$suffix';

  static String mergeKey() =>
      'notes/merge/merge_${_uuid.v4().replaceAll('-', '')}.html';

  static String memoHtmlKey(Memo m) => 'memos/html/${m.remoteId}.html';

  /// 备忘 JSON：memos/<remoteId>.json。
  static String memoJsonKey(Memo m) => 'memos/${m.remoteId}.json';

  /// 备忘照片：memos/photos/<remoteId>/img_<uuid>.jpg。
  static String memoPhotoKey(Memo m) =>
      'memos/photos/${m.remoteId}/img_${_uuid.v4().replaceAll('-', '')}.jpg';

  static String photoKey(Note n, int index) =>
      'notes/${n.dayPath()}/${n.remoteId}/$index.jpg';

  static String newPhotoKey(Note n) =>
      'notes/${n.dayPath()}/${n.remoteId}/img_'
      '${_uuid.v4().replaceAll('-', '')}.jpg';

  /// 高清 xxx.jpg 对应 xxx_thumb.jpg。
  static String thumbKeyFor(String hdKey) {
    if (hdKey.isEmpty) return '';
    if (hdKey.endsWith('.jpg')) {
      return '${hdKey.substring(0, hdKey.length - 4)}_thumb.jpg';
    }
    return '${hdKey}_thumb';
  }

  static Future<String> publicUrl(String key) async {
    var domain = await Prefs.domain();
    while (domain.endsWith('/')) {
      domain = domain.substring(0, domain.length - 1);
    }
    return '$domain/$key';
  }

  static Future<String> versionedUrl(Note? n, String key) async {
    final url = await publicUrl(key);
    var version = n == null ? 0 : n.updatedAt;
    if (version <= 0) version = DateTime.now().millisecondsSinceEpoch;
    return '$url${url.contains('?') ? '&' : '?'}v=$version';
  }

  /// 按编号拉取云端这份笔记的 JSON 原文（公开可读，不需要签名）。
  /// 拉不到返回 null，调用方照旧使用本地记录。
  static Future<String?> fetchNoteJson(Note n) async {
    if (n.remoteId.trim().isEmpty) return null;
    try {
      final url = await publicUrl(noteKey(n, 'json'));
      final resp = await http.get(Uri.parse(url));
      if (resp.statusCode == 200 && resp.body.trim().isNotEmpty) {
        return resp.body;
      }
    } catch (e) {
      AppLog.instance.w('导出补全', '拉取云端笔记 JSON 失败：$e');
    }
    return null;
  }

  // ===== 签名 =====

  static String _managementToken(String ak, String sk, String path,
      String? query) {
    final signString =
        (query == null || query.isEmpty) ? '$path\n' : '$path?$query\n';
    final sign = CryptoUtil.hmacSha1(sk, utf8.encode(signString));
    return '$ak:${CryptoUtil.base64Url(sign)}';
  }

  static String _uploadToken(String ak, String sk, String bucket, String key) {
    final deadline =
        DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
    final policy = {
      'scope': '$bucket:$key',
      'deadline': deadline,
    };
    final encodedPolicy =
        CryptoUtil.base64Url(utf8.encode(jsonEncode(policy)));
    final sign = CryptoUtil.hmacSha1(sk, utf8.encode(encodedPolicy));
    return '$ak:${CryptoUtil.base64Url(sign)}:$encodedPolicy';
  }

  static Future<String> fetchToken(String key) async {
    if (!await Prefs.directMode()) {
      throw Exception('还没填写七牛 AccessKey 和 SecretKey，请到“设置 → 七牛上传”填写');
    }
    final ak = (await Prefs.ak()).trim();
    final sk = (await Prefs.sk()).trim();
    final bucket = (await Prefs.bucket()).trim();
    return _uploadToken(ak, sk, bucket, key);
  }

  // ===== 上传 =====

  static Future<String> uploadText(
      String text, String key, String token) async {
    final bytes = utf8.encode(text);
    return _uploadBytes(bytes, key, token);
  }

  static Future<String> uploadBytes(
      Uint8List bytes, String key, String token) async {
    return _uploadBytes(bytes, key, token);
  }

  static Future<String> _uploadBytes(
      List<int> bytes, String key, String token) async {
    var host = await Prefs.uploadHost();
    host = host.trim();
    if (host.isEmpty || host.contains('.php')) {
      host = 'https://up-z1.qiniup.com';
    }
    AppLog.instance.i('七牛上传', '开始上传文件：$key，大小 ${bytes.length} 字节');

    final contentType = _contentTypeForKey(key);
    final request = http.MultipartRequest('POST', Uri.parse(host))
      ..fields['token'] = token
      ..fields['key'] = key
      ..files.add(http.MultipartFile.fromBytes(
        'file',
        bytes,
        filename: key,
        contentType: _mime(contentType),
      ));

    final streamed = await request.send();
    final resp = await streamed.stream.bytesToString();
    final code = streamed.statusCode;

    if (code < 200 || code >= 300) {
      AppLog.instance
          .e('七牛上传', '上传失败：$key，HTTP $code，返回：$resp');
      throw Exception('七牛上传失败 $code：$resp');
    }
    final obj = jsonDecode(resp) as Map<String, dynamic>;
    final returnedKey = (obj['key'] as String? ?? key);
    AppLog.instance.i('七牛上传', '上传成功：$returnedKey');
    return returnedKey;
  }

  static String _contentTypeForKey(String k) {
    final key = k.toLowerCase();
    if (key.endsWith('.json')) return 'application/json; charset=utf-8';
    if (key.endsWith('.html') || key.endsWith('.htm')) {
      return 'text/html; charset=utf-8';
    }
    if (key.endsWith('.jpg') || key.endsWith('.jpeg')) return 'image/jpeg';
    if (key.endsWith('.png')) return 'image/png';
    if (key.endsWith('.webp')) return 'image/webp';
    if (key.endsWith('.gif')) return 'image/gif';
    return 'application/octet-stream';
  }

  static http.MediaType _mime(String contentType) =>
      http.MediaType.parse(contentType);

  // ===== 列举云端 =====

  static Future<Map<String, dynamic>> listCloudNotes() async {
    if (!await Prefs.directMode()) {
      throw Exception('还没填写七牛 AccessKey 和 SecretKey，无法列出云端笔记');
    }
    final ak = (await Prefs.ak()).trim();
    final sk = (await Prefs.sk()).trim();
    final bucket = (await Prefs.bucket()).trim();
    final domain = await Prefs.domain();

    final notes = <Map<String, dynamic>>[];
    Map<String, dynamic>? settings;
    var marker = '';

    for (var loop = 0; loop < 100; loop++) {
      final params = <String, String>{
        'bucket': bucket,
        'prefix': 'notes/',
        'limit': '1000',
      };
      if (marker.isNotEmpty) params['marker'] = marker;
      final query = _buildQuery(params);
      final token = _managementToken(ak, sk, '/list', query);

      final uri = Uri.parse('https://rsf.qbox.me/list?$query');
      final resp = await http.get(uri, headers: {
        'Authorization': 'QBox $token',
        'Content-Type': 'application/x-www-form-urlencoded',
      });
      final code = resp.statusCode;
      if (code < 200 || code >= 300) {
        AppLog.instance.e('七牛恢复', '列出云端笔记失败 HTTP $code，返回：${resp.body}');
        throw Exception('直连列出笔记失败 $code：${resp.body}');
      }

      final obj = jsonDecode(resp.body) as Map<String, dynamic>;
      final items = obj['items'] as List?;
      if (items != null) {
        for (final it in items) {
          final item = it as Map<String, dynamic>;
          final key = (item['key'] as String? ?? '');
          if (key.isEmpty) continue;
          final size = (item['fsize'] as num? ?? 0).toInt();
          if (key == 'notes/_backup/settings.json') {
            settings = {'key': key, 'url': '$domain/$key', 'size': size};
          } else if (RegExp(r'^notes/\d{4}/\d{2}/\d{2}/[^/]+\.json$')
              .hasMatch(key)) {
            notes.add({
              'key': key,
              'url': '$domain/$key',
              'size': size,
              'putTime': (item['putTime'] as num? ?? 0).toInt(),
            });
          }
        }
      }

      if (obj['eof'] == true) break;
      marker = obj['marker'] as String? ?? '';
      if (marker.isEmpty) break;
    }

    AppLog.instance.i('七牛恢复', '云端清单读取成功：笔记 ${notes.length} 条');
    return {
      'ok': true,
      'bucket': bucket,
      'domain': domain,
      'count': notes.length,
      'notes': notes,
      'settings': settings,
    };
  }

  static Future<List<Map<String, dynamic>>> listCloudKeys(
      String prefix, String? nameRegex) async {
    if (!await Prefs.directMode()) {
      throw Exception('还没填写七牛 AccessKey 和 SecretKey');
    }
    final ak = (await Prefs.ak()).trim();
    final sk = (await Prefs.sk()).trim();
    final bucket = (await Prefs.bucket()).trim();
    final domain = await Prefs.domain();

    final out = <Map<String, dynamic>>[];
    var marker = '';
    RegExp? regex =
        (nameRegex == null || nameRegex.isEmpty) ? null : RegExp(nameRegex);

    for (var loop = 0; loop < 100; loop++) {
      final params = <String, String>{
        'bucket': bucket,
        'prefix': prefix,
        'limit': '1000',
      };
      if (marker.isNotEmpty) params['marker'] = marker;
      final query = _buildQuery(params);
      final token = _managementToken(ak, sk, '/list', query);

      final uri = Uri.parse('https://rsf.qbox.me/list?$query');
      final resp = await http.get(uri, headers: {
        'Authorization': 'QBox $token',
        'Content-Type': 'application/x-www-form-urlencoded',
      });
      final code = resp.statusCode;
      if (code < 200 || code >= 300) {
        throw Exception('列出云端文件失败 $code：${resp.body}');
      }

      final obj = jsonDecode(resp.body) as Map<String, dynamic>;
      final items = obj['items'] as List?;
      if (items != null) {
        for (final it in items) {
          final item = it as Map<String, dynamic>;
          final key = (item['key'] as String? ?? '');
          if (key.isEmpty) continue;
          if (regex != null && !regex.hasMatch(key)) continue;
          out.add({
            'key': key,
            'url': '$domain/$key',
            'size': (item['fsize'] as num? ?? 0).toInt(),
          });
        }
      }
      if (obj['eof'] == true) break;
      marker = obj['marker'] as String? ?? '';
      if (marker.isEmpty) break;
    }
    return out;
  }

  // ===== 删除 =====

  static Future<void> deleteObject(String key) async {
    if (!await Prefs.directMode()) {
      throw Exception('还没填写七牛 AccessKey 和 SecretKey');
    }
    key = key.trim();
    if (key.isEmpty) return;

    final ak = (await Prefs.ak()).trim();
    final sk = (await Prefs.sk()).trim();
    final bucket = (await Prefs.bucket()).trim();
    final entry = '$bucket:$key';
    final encodedEntry = CryptoUtil.base64Url(utf8.encode(entry));
    final path = '/delete/$encodedEntry';
    final token = _managementToken(ak, sk, path, '');

    AppLog.instance.i('七牛删除', '开始删除云端文件：$key');
    final uri = Uri.parse('https://rs.qiniu.com$path');
    // 七牛删除接口官方要求 POST（与列举的 GET 不同），不能用 DELETE。
    final resp = await http.post(uri,
        headers: {
          'Authorization': 'QBox $token',
          'Content-Type': 'application/x-www-form-urlencoded',
        },
        body: '');
    final code = resp.statusCode;
    if (code != 200 && code != 404) {
      AppLog.instance.e('七牛删除', '删除失败：$key，HTTP $code，返回：${resp.body}');
      throw Exception('七牛删除失败 $code：${resp.body}');
    }
    AppLog.instance.i('七牛删除', '云端文件已删除或原本不存在：$key');
  }

  static String _buildQuery(Map<String, String> params) {
    final sb = StringBuffer();
    params.forEach((k, v) {
      if (sb.length > 0) sb.write('&');
      sb.write('${Uri.encodeQueryComponent(k)}=');
      sb.write(Uri.encodeQueryComponent(v));
    });
    return sb.toString();
  }
}
