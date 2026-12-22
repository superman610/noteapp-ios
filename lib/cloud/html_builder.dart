import '../models/memo.dart';
import '../models/note.dart';
import 'qiniu_client.dart';

/// 生成分享用的网页（单条笔记 / 多条合并 / 单条备忘）。
/// 对齐安卓端 HtmlBuilder.java，模板和卡片标签保持一致。
class HtmlBuilder {
  HtmlBuilder._();

  /// 单条笔记完整网页。
  static Future<String> build(Note n) async {
    final meta = await _metaLine(n);
    final content = await _renderContent(n);
    final imageKey = _noteImageKey(n);
    final imageUrl =
        imageKey.isEmpty ? '' : await QiniuClient.publicUrl(imageKey);
    final pageUrl =
        await QiniuClient.publicUrl(QiniuClient.noteKey(n, 'html'));
    final og = _ogTags(n.title, _noteSummary(n), imageUrl, pageUrl);

    return '<!doctype html><html lang="zh-CN"><head>'
        '<meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width,initial-scale=1">'
        '<title>${_escape(n.title)}</title>$og'
        '<style>${_style()}</style></head>'
        '<body><main>'
        '<h1>${_escape(n.title)}</h1>'
        '<div class="meta">$meta</div>'
        '<div class="content">$content</div>'
        '<footer>工作笔记 · 手机端生成</footer>'
        '</main></body></html>';
  }

  /// 多条笔记合并成一个网页，每条一张卡片。
  static Future<String> buildMerge(List<Note> notes) async {
    final count = notes.length;
    final cards = StringBuffer();
    final summary = StringBuffer();
    var firstImageKey = '';

    for (var i = 0; i < notes.length; i++) {
      final n = notes[i];
      final meta = await _metaLine(n);
      final content = await _renderContent(n);
      cards
        ..write('<section class="card">')
        ..write('<div class="cardNo">第 ${i + 1} 条</div>')
        ..write('<h2>${_escape(n.title)}</h2>')
        ..write('<div class="meta">$meta</div>')
        ..write('<div class="content">$content</div>')
        ..write('</section>');
      if (summary.length > 0) summary.write('、');
      summary.write(n.title.trim());
      if (firstImageKey.isEmpty) firstImageKey = _noteImageKey(n);
    }

    final mergeTitle = '工作笔记汇总（$count 条）';
    final imageUrl =
        firstImageKey.isEmpty ? '' : await QiniuClient.publicUrl(firstImageKey);
    final og = _ogTags(mergeTitle, summary.toString(), imageUrl, '');

    return '<!doctype html><html lang="zh-CN"><head>'
        '<meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width,initial-scale=1">'
        '<title>${_escape(mergeTitle)}</title>$og'
        '<style>${_style()}'
        '.card{background:#fff;border:1px solid #eef0f3;border-radius:14px;padding:16px 14px;margin-bottom:16px;}'
        '.cardNo{color:#86909c;font-size:12px;margin-bottom:6px;}'
        '.card h2{font-size:18px;line-height:1.45;margin:0 0 8px;}'
        '</style></head>'
        '<body><main>'
        '<h1>工作笔记汇总（$count 条）</h1>'
        '<div class="meta">共 $count 条笔记，手机端生成</div>'
        '$cards'
        '<footer>工作笔记 · 手机端生成</footer>'
        '</main></body></html>';
  }

  /// 单条备忘录完整网页。
  static Future<String> buildMemo(Memo m) async {
    var title = m.title.trim();
    if (title.isEmpty) title = m.body.trim();
    if (title.isEmpty) title = m.content.trim();
    final meta = _fmtTime(m.createdAt);
    final content = await _memoContent(m);
    final imageKey = _memoImageKey(m);
    final imageUrl =
        imageKey.isEmpty ? '' : await QiniuClient.publicUrl(imageKey);
    final pageUrl = await QiniuClient.publicUrl(QiniuClient.memoHtmlKey(m));
    final og = _ogTags(title, _memoSummary(m), imageUrl, pageUrl);

    return '<!doctype html><html lang="zh-CN"><head>'
        '<meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width,initial-scale=1">'
        '<title>${_escape(title)}</title>$og'
        '<style>${_style()}</style></head>'
        '<body><main>'
        '<h1>${_escape(title)}</h1>'
        '<div class="meta">${_escape(meta)}</div>'
        '<div class="content">$content</div>'
        '<footer>备忘录 · 手机端生成</footer>'
        '</main></body></html>';
  }

  static Future<String> _memoContent(Memo m) async {
    final sb = StringBuffer();
    if (m.blocks.isNotEmpty) {
      for (final b in m.blocks) {
        if (b.isImage) {
          var url = b.key.isEmpty ? '' : await QiniuClient.publicUrl(b.key);
          if (url.isEmpty) continue;
          url = '$url${url.contains('?') ? '&' : '?'}v=${m.updatedAt}';
          sb.write('<figure><img src="${_escape(url)}" alt="备忘照片">');
          if (b.text.trim().isNotEmpty) {
            sb.write('<figcaption>${_escape(b.text)}</figcaption>');
          }
          sb.write('</figure>');
        } else {
          final text = b.text.trim();
          if (text.isEmpty) continue;
          sb.write('<p class="text">${_escape(text).replaceAll('\n', '<br>')}</p>');
        }
      }
    } else {
      var body = m.body;
      if (body.trim().isEmpty) body = m.content;
      sb.write('<p class="text">${_escape(body).replaceAll('\n', '<br>')}</p>');
    }
    if (sb.length == 0) {
      sb.write('<p class="empty">这条备忘没有正文或照片。</p>');
    }
    return sb.toString();
  }

  static Future<String> _renderContent(Note n) async {
    final content = StringBuffer();

    if (n.blocks.isNotEmpty) {
      for (final b in n.blocks) {
        if (b.isImage) {
          final url = b.key.isEmpty
              ? ''
              : await QiniuClient.versionedUrl(n, b.key);
          if (url.isEmpty) continue;
          content
            ..write('<figure><img src="${_escape(url)}" alt="现场照片">');
          if (b.text.trim().isNotEmpty) {
            content.write('<figcaption>${_escape(b.text)}</figcaption>');
          }
          content.write('</figure>');
        } else {
          final text = b.text.trim();
          if (text.isEmpty) continue;
          content.write(
              '<p class="text">${_escape(text).replaceAll('\n', '<br>')}</p>');
        }
      }
    } else {
      content
          .write('<p class="text">${_escape(n.body).replaceAll('\n', '<br>')}</p>');
      for (final key in n.photoKeys) {
        if (key.isEmpty) continue;
        final url = await QiniuClient.versionedUrl(n, key);
        content.write('<figure><img src="${_escape(url)}" alt="现场照片"></figure>');
      }
    }

    if (content.length == 0) {
      content.write('<p class="empty">这条笔记没有正文或照片。</p>');
    }
    return content.toString();
  }

  static String _ogTags(String title, String desc, String imageUrl, String pageUrl) {
    final sb = StringBuffer();
    sb.write('<meta property="og:type" content="website">');
    if (title.trim().isNotEmpty) {
      sb.write(
          '<meta property="og:title" content="${_escape(title.trim())}">');
    }
    if (desc.trim().isNotEmpty) {
      sb.write(
          '<meta property="og:description" content="${_escape(_trimLen(desc.trim(), 100))}">');
    }
    if (pageUrl.isNotEmpty) {
      sb.write('<meta property="og:url" content="$pageUrl">');
    }
    if (imageUrl.isNotEmpty) {
      sb.write('<meta property="og:image" content="$imageUrl">');
    }
    return sb.toString();
  }

  static String _noteImageKey(Note n) {
    for (final b in n.blocks) {
      if (b.isImage && b.key.isNotEmpty) return b.key;
    }
    if (n.photoKeys.isNotEmpty) return n.photoKeys.first;
    return '';
  }

  static String _memoImageKey(Memo m) {
    for (final b in m.blocks) {
      if (b.isImage && b.key.isNotEmpty) return b.key;
    }
    return '';
  }

  static String _noteSummary(Note n) {
    final sb = StringBuffer();
    for (final b in n.blocks) {
      if (b.isImage) continue;
      final t = b.text.trim();
      if (t.isEmpty) continue;
      if (sb.length > 0) sb.write(' ');
      sb.write(t);
    }
    if (sb.length == 0) sb.write(n.body.trim());
    return _trimLen(sb.toString().replaceAll(RegExp(r'\s+'), ' ').trim(), 100);
  }

  static String _memoSummary(Memo m) {
    final sb = StringBuffer();
    for (final b in m.blocks) {
      if (b.isImage) continue;
      final t = b.text.trim();
      if (t.isEmpty) continue;
      if (sb.length > 0) sb.write(' ');
      sb.write(t);
    }
    if (sb.length == 0) {
      var body = m.body.trim();
      if (body.isEmpty) body = m.content.trim();
      sb.write(body);
    }
    return _trimLen(sb.toString().replaceAll(RegExp(r'\s+'), ' ').trim(), 100);
  }

  static String _trimLen(String s, int max) =>
      s.length <= max ? s : s.substring(0, max);

  static Future<String> _metaLine(Note n) async {
    final location = n.location.trim();
    final people = n.peopleText();
    var meta = '${_escape(n.type)} · ${_escape(n.dateText())}';
    if (location.isNotEmpty) meta += ' · ${_escape(location)}';
    if (people.isNotEmpty) meta += ' · 人员：${_escape(people)}';
    return meta;
  }

  static String _fmtTime(int millis) {
    final d = DateTime.fromMillisecondsSinceEpoch(millis);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}.${two(d.month)}.${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
  }

  static String _style() =>
      "body{margin:0;background:#f4f6f8;color:#1f2329;font-family:-apple-system,BlinkMacSystemFont,'PingFang SC','Microsoft YaHei',sans-serif;}"
      "main{max-width:760px;margin:0 auto;padding:20px 16px 40px;background:#fff;min-height:100vh;box-sizing:border-box;}"
      "h1{font-size:22px;line-height:1.45;margin:0 0 10px;}"
      ".meta{color:#646a73;font-size:13px;margin-bottom:18px;}"
      ".text{font-size:16px;line-height:1.8;white-space:normal;word-break:break-word;margin:0 0 16px;}"
      "figure{margin:0 0 18px;}"
      "img{width:100%;border-radius:10px;display:block;background:#eee;}"
      "figcaption{color:#646a73;font-size:13px;line-height:1.6;margin-top:6px;text-align:left;}"
      ".empty{color:#86909c;}"
      "footer{margin-top:28px;padding-top:14px;border-top:1px solid #e5e6eb;color:#86909c;font-size:12px;text-align:center;}";

  static String _escape(String? s) {
    if (s == null) return '';
    return s
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&#39;');
  }
}
