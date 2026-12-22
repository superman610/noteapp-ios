import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/app_log.dart';
import '../core/prefs.dart';

/// OpenAI 兼容接口，用来给笔记提炼短标题。对齐安卓端 LlmClient.java。
class LlmClient {
  LlmClient._();

  static const String systemPrompt =
      '你是物业工作笔记的标题助手。根据下面的正文，提炼一个不超过10个字的事项短语，'
      '只保留做了什么事、需要什么处理；去掉房号、日期时间、重复的称呼和口语废话；'
      '直接给短语，不要写成完整句子，不要加标点符号，不要解释原因。';

  static Future<bool> enabled() => Prefs.llmEnabled();

  static Future<String> summarizeEvent(String body) async {
    final base = await Prefs.llmBase();
    final model = await Prefs.llmModel();
    final key = await Prefs.llmKey();
    if (base.isEmpty || key.isEmpty) {
      throw Exception('还没填写模型接口地址和密钥');
    }
    if (body.trim().isEmpty) return '';

    var prompt = await Prefs.llmPrompt();
    if (prompt.trim().isEmpty) prompt = systemPrompt;
    final content =
        await _postChat(base, model, key, prompt.trim(), body.trim(), 32);
    return _clean(content);
  }

  static Future<String> testConnection(
      String base, String model, String key) async {
    if (base.trim().isEmpty) throw Exception('请先填写接口地址');
    if (key.trim().isEmpty) throw Exception('请先填写密钥');
    final reply = await _postChat(
      base.trim(),
      model.trim(),
      key.trim(),
      '你是连接测试助手，按用户要求简短回复。',
      '连接测试，请只回复“正常”两个字。',
      8,
    );
    return reply.trim().isEmpty ? '正常' : reply.trim();
  }

  static Future<String> _postChat(String base, String model, String key,
      String systemPrompt, String userContent, int maxTokens) async {
    final url = _buildUrl(base);

    final payload = <String, dynamic>{
      if (model.isNotEmpty) 'model': model,
      'messages': [
        {'role': 'system', 'content': systemPrompt},
        {'role': 'user', 'content': userContent},
      ],
      'temperature': 0.2,
      'max_tokens': maxTokens,
    };

    final resp = await http.post(
      Uri.parse(url),
      headers: {
        'Content-Type': 'application/json; charset=utf-8',
        'Authorization': 'Bearer $key',
      },
      body: jsonEncode(payload),
    );
    final code = resp.statusCode;
    if (code < 200 || code >= 300) {
      AppLog.instance.e('标题模型', '请求失败 HTTP $code，返回：${resp.body}');
      throw Exception('接口返回 $code：${_brief(resp.body)}');
    }

    final obj = jsonDecode(resp.body) as Map<String, dynamic>;
    final choices = obj['choices'] as List?;
    if (choices == null || choices.isEmpty) {
      AppLog.instance.e('标题模型', '返回里没有 choices：${resp.body}');
      throw Exception('模型返回内容为空');
    }
    final choice = choices.first as Map<String, dynamic>;
    final message = choice['message'] as Map<String, dynamic>?;
    return message?['content'] as String? ?? '';
  }

  static String _brief(String resp) {
    final text = resp.trim();
    return text.length > 120 ? '${text.substring(0, 120)}…' : text;
  }

  static String _buildUrl(String base) {
    var b = base.trim();
    while (b.endsWith('/')) {
      b = b.substring(0, b.length - 1);
    }
    if (b.contains('/chat/completions')) return b;
    if (RegExp(r'(/v\d+)$').hasMatch(b)) return '$b/chat/completions';
    return '$b/v1/chat/completions';
  }

  static String _clean(String raw) {
    if (raw.isEmpty) return '';
    var text = raw.trim();
    while (text.startsWith('"') ||
        text.startsWith('“') ||
        text.startsWith('「')) {
      text = text.substring(1).trim();
    }
    while (text.endsWith('"') ||
        text.endsWith('”') ||
        text.endsWith('」') ||
        text.endsWith('。') ||
        text.endsWith('，') ||
        text.endsWith('、')) {
      text = text.substring(0, text.length - 1).trim();
    }
    text = text.replaceAll(
        RegExp(r'^[0-9A-Za-z]+(?:[-—][0-9A-Za-z]+)*\s*'), '');
    text = text.replaceAll(RegExp(r'[，。、：:；;\s]+'), '');
    if (text.length > 12) text = text.substring(0, 12);
    return text;
  }
}
