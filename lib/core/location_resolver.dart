/// 从正文里识别位置。
/// 规则（按优先级）：
/// 1. 关键字贴着编号：关键字（如百家店、车位）和横杠编号或纯数字紧挨在一起，合成一个位置。
/// 2. 裸横杠编号：房号、车位号这类带横杠的编号，自动识别；单独一串数字不认。
/// 3. 纯文字区域：正文里出现设置里录过的区域名（如幼儿园、公区），直接取这个词。
/// 片段里出现计量类词（电表、水表、水码、电量、余量、余额、读数、度数）时，
/// 只跳过贴着它的纯数字读数；同一段里带横杠的房号（如 1-2-1801）仍然保留。
/// 对齐安卓端 LocationResolver.java。
class LocationResolver {
  LocationResolver._();

  static const List<String> _excludeWords = [
    '电表', '水码', '电量', '余量', '余额', '读数', '度数',
  ];

  // 横杠编号：一段 - 一段，最多再接两段；段是数字或字母数字
  static final RegExp _code =
      RegExp(r'[0-9A-Za-z]+[-—][0-9A-Za-z]+(?:[-—][0-9A-Za-z]+){0,2}');
  // 纯数字：至少两位，必须贴着关键字才算位置
  static final RegExp _num = RegExp(r'[0-9]{2,}');

  static String resolve(String? body, List<String>? keywords) {
    if (body == null || body.trim().isEmpty) return '';

    final kws = <String>[];
    if (keywords != null) {
      for (final k in keywords) {
        final t = k.trim();
        if (t.isNotEmpty && !kws.contains(t)) kws.add(t);
      }
    }
    // 长的优先，避免短词盖住长词
    kws.sort((a, b) => b.length.compareTo(a.length));

    final segments = body.split(RegExp(r'[\n，。、；;！!？?：:]+'));
    var fallback = '';

    for (final seg in segments) {
      final s = seg.trim();
      if (s.isEmpty) continue;
      final excluded = _containsAny(s);

      final attached = _matchAttached(s, kws, excluded);
      if (attached.isNotEmpty) return attached;

      // 横杠房号不受计量词影响；纯数字读数已在 _matchAttached 内排除
      if (fallback.isEmpty) {
        final bare = _matchBareCode(s, kws);
        if (bare.isNotEmpty) fallback = bare;
      }
      if (fallback.isEmpty) {
        final kw = _matchKeyword(s, kws);
        if (kw.isNotEmpty) fallback = kw;
      }
    }
    return fallback;
  }

  static bool _containsAny(String s) =>
      _excludeWords.any((w) => s.contains(w));

  // 关键字贴着编号，合成一个位置；计量词段内跳过纯数字编号
  static String _matchAttached(
      String s, List<String> kws, bool excluded) {
    for (final m in _code.allMatches(s)) {
      final code = m.group(0)!;
      final attached = _attachKeyword(s, m.start, m.end, code, kws);
      if (attached.isNotEmpty) return attached;
    }
    if (excluded) return '';
    for (final m in _num.allMatches(s)) {
      final num = m.group(0)!;
      final attached = _attachKeyword(s, m.start, m.end, num, kws);
      if (attached.isNotEmpty) return attached;
    }
    return '';
  }

  // 编号左侧或右侧紧挨关键字，按原文顺序拼接；关键字与编号之间允许夹空格
  static String _attachKeyword(
      String s, int start, int end, String token, List<String> kws) {
    for (final kw in kws) {
      if (kw.isEmpty) continue;
      final left = s.substring(0, start).trim();
      if (left.endsWith(kw)) return '$kw$token';
      final right = s.substring(end).trim();
      if (right.startsWith(kw)) return '$token$kw';
    }
    return '';
  }

  // 裸横杠编号，且不贴着关键字
  static String _matchBareCode(String s, List<String> kws) {
    for (final m in _code.allMatches(s)) {
      final code = m.group(0)!;
      var leftKw = false;
      var rightKw = false;
      for (final kw in kws) {
        if (kw.isEmpty) continue;
        if (s.substring(0, m.start).trim().endsWith(kw)) leftKw = true;
        if (s.substring(m.end).trim().startsWith(kw)) rightKw = true;
      }
      if (!leftKw && !rightKw) return code;
    }
    return '';
  }

  // 纯文字区域
  static String _matchKeyword(String s, List<String> kws) {
    for (final kw in kws) {
      if (kw.isNotEmpty && s.contains(kw)) return kw;
    }
    return '';
  }
}
