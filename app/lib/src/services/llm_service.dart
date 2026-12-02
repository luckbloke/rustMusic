import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/song.dart';

class LlmException implements Exception {
  LlmException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 兼容 OpenAI Chat Completions 协议的云端歌词服务。
///
/// 除了官方地址，也可以填入任意兼容网关（DeepSeek、Moonshot、Ollama、
/// OneAPI 等），只要支持 `POST {baseUrl}/chat/completions`。
class LlmService {
  LlmService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  String _endpoint(String baseUrl) {
    var base = baseUrl.trim();
    if (base.isEmpty) {
      throw LlmException('请先在设置中填写接口地址');
    }
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    if (base.endsWith('/chat/completions')) return base;
    return '$base/chat/completions';
  }

  Future<String> complete({
    required String baseUrl,
    required String apiKey,
    required String model,
    required List<Map<String, String>> messages,
    double temperature = 0.9,
    int maxTokens = 1800,
  }) async {
    if (apiKey.trim().isEmpty) {
      throw LlmException('请先在设置中填写 API Key');
    }
    if (model.trim().isEmpty) {
      throw LlmException('请先在设置中填写模型名称');
    }
    final uri = Uri.tryParse(_endpoint(baseUrl));
    if (uri == null || !uri.hasScheme) {
      throw LlmException('接口地址格式不正确');
    }

    http.Response response;
    try {
      response = await _client
          .post(
            uri,
            headers: <String, String>{
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${apiKey.trim()}',
            },
            body: jsonEncode(<String, dynamic>{
              'model': model.trim(),
              'messages': messages,
              'temperature': temperature,
              'max_tokens': maxTokens,
              'stream': false,
            }),
          )
          .timeout(const Duration(seconds: 90));
    } on TimeoutException {
      throw LlmException('云端接口超时，请检查网络或稍后重试');
    } catch (error) {
      throw LlmException('网络请求失败：$error');
    }

    final text = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      var detail = '';
      try {
        final body = jsonDecode(text);
        if (body is Map) {
          final err = body['error'];
          if (err is Map) {
            detail = (err['message'] ?? '').toString();
          } else {
            detail = (body['message'] ?? '').toString();
          }
        }
      } catch (_) {
        detail = text.length > 160 ? text.substring(0, 160) : text;
      }
      throw LlmException(
        '接口返回 ${response.statusCode}${detail.isEmpty ? '' : '：$detail'}',
      );
    }

    dynamic decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      throw LlmException('接口返回的不是合法 JSON');
    }
    if (decoded is! Map) {
      throw LlmException('接口返回格式异常');
    }
    final choices = decoded['choices'];
    if (choices is! List || choices.isEmpty) {
      throw LlmException('接口没有返回内容');
    }
    final first = choices.first;
    final message = first is Map ? first['message'] : null;
    final content = message is Map ? message['content'] : null;
    final result = content is String ? content.trim() : '';
    if (result.isEmpty) {
      throw LlmException('接口返回了空内容');
    }
    return result;
  }

  Future<String> testConnection({
    required String baseUrl,
    required String apiKey,
    required String model,
  }) {
    return complete(
      baseUrl: baseUrl,
      apiKey: apiKey,
      model: model,
      temperature: 0,
      maxTokens: 24,
      messages: const <Map<String, String>>[
        <String, String>{
          'role': 'user',
          'content': '只回复四个字：连接成功',
        },
      ],
    );
  }

  Future<LyricResult> generateLyrics({
    required String baseUrl,
    required String apiKey,
    required String model,
    required String topic,
    required String title,
    required String mood,
    required String style,
    required List<String> keywords,
    required int seed,
  }) async {
    final prompt = _lyricPrompt(
      topic: topic,
      title: title,
      mood: mood,
      style: style,
      keywords: keywords,
    );
    final raw = await complete(
      baseUrl: baseUrl,
      apiKey: apiKey,
      model: model,
      messages: <Map<String, String>>[
        <String, String>{
          'role': 'system',
          'content': '你只输出合法 JSON，不输出任何多余文字。',
        },
        <String, String>{'role': 'user', 'content': prompt},
      ],
      temperature: 0.95,
      maxTokens: 2200,
    );

    final fallbackTitle = title.trim().isEmpty ? _topicFallback(topic) : title.trim();
    return parseLyrics(
      raw,
      seed: seed,
      engine: 'cloud:${model.trim()}',
      fallbackTitle: fallbackTitle,
    );
  }

  String _topicFallback(String topic) =>
      topic.trim().isEmpty ? '一场夏夜的晚风' : topic.trim();

  String _lyricPrompt({
    required String topic,
    required String title,
    required String mood,
    required String style,
    required List<String> keywords,
  }) {
    final topicText = _topicFallback(topic);
    final keywordText = keywords.where((k) => k.trim().isNotEmpty).join('、');
    final titleHint = title.trim().isEmpty
        ? '标题由你拟定，四到八个汉字，有画面感'
        : '标题固定为《${title.trim()}》';
    return '''
你是华语流行乐坛的资深作词人，擅长把日常意象写成有画面感、可演唱的歌词。
请围绕主题「$topicText」创作一首$style风格的歌词。
情绪基调：$mood。
${keywordText.isEmpty ? '' : '必须自然融入这些意象：$keywordText。'}
$titleHint。

写作要求：
1. 结构至少包含 主歌1、副歌、主歌2、副歌、桥段、副歌（可用 [主歌1] 这样的方括号标记）。
2. 每行 6 到 12 个汉字，句子口语化、可演唱，避免生僻字和英文。
3. 副歌要有记忆点，重复句可以强化情绪。
4. 全篇押同一个韵或主副歌各自押韵，韵脚自然，不要为押韵牺牲语义。
5. 不要出现解释、标题以外的说明文字。

只输出一个 JSON 对象，不要 Markdown 代码块，格式如下：
{"title":"歌名","rhyme":"韵脚说明","sections":[{"name":"主歌1","kind":"verse","lines":["第一行","第二行"]}]}
其中 kind 只能是 verse、pre、chorus、bridge、intro、outro 之一。''';
  }

  /// 流式写词：SSE 增量回调，边生成边显示。
  ///
  /// 回调参数是“当前累计的完整文本”，UI 直接整体替换即可。
  Future<LyricResult> generateLyricsStream({
    required String baseUrl,
    required String apiKey,
    required String model,
    required String topic,
    required String title,
    required String mood,
    required String style,
    required List<String> keywords,
    required int seed,
    required void Function(String partial) onPartial,
    bool Function()? isCancelled,
  }) async {
    if (apiKey.trim().isEmpty) {
      throw LlmException('请先在设置中填写 API Key');
    }
    final uri = Uri.tryParse(_endpoint(baseUrl));
    if (uri == null || !uri.hasScheme) {
      throw LlmException('接口地址格式不正确');
    }
    final prompt = _lyricPrompt(
      topic: topic,
      title: title,
      mood: mood,
      style: style,
      keywords: keywords,
    );
    final request = http.Request('POST', uri)
      ..headers.addAll(<String, String>{
        'Content-Type': 'application/json',
        'Accept': 'text/event-stream',
        'Authorization': 'Bearer ${apiKey.trim()}',
      })
      ..body = jsonEncode(<String, dynamic>{
        'model': model.trim(),
        'messages': <Map<String, String>>[
          <String, String>{
            'role': 'system',
            'content': '你只输出合法 JSON，不输出任何多余文字。',
          },
          <String, String>{'role': 'user', 'content': prompt},
        ],
        'temperature': 0.95,
        'max_tokens': 2200,
        'stream': true,
      });

    late http.StreamedResponse response;
    try {
      response = await _client.send(request).timeout(const Duration(seconds: 40));
    } on TimeoutException {
      throw LlmException('云端接口超时，请检查网络');
    } catch (error) {
      throw LlmException('网络请求失败：$error');
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final text = await response.stream.bytesToString();
      throw LlmException('接口返回 ${response.statusCode}：${_short(text)}');
    }

    final buffer = StringBuffer();
    var received = false;
    await for (final line
        in response.stream.transform(utf8.decoder).transform(const LineSplitter())) {
      if (isCancelled?.call() ?? false) {
        throw LlmException('已取消');
      }
      final trimmed = line.trim();
      if (!trimmed.startsWith('data:')) continue;
      final payload = trimmed.substring(5).trim();
      if (payload.isEmpty) continue;
      if (payload == '[DONE]') break;
      dynamic decoded;
      try {
        decoded = jsonDecode(payload);
      } catch (_) {
        continue;
      }
      if (decoded is! Map) continue;
      final choices = decoded['choices'];
      if (choices is! List || choices.isEmpty) continue;
      final first = choices.first;
      final delta = first is Map ? first['delta'] : null;
      final content = delta is Map ? delta['content'] : null;
      if (content is String && content.isNotEmpty) {
        buffer.write(content);
        received = true;
        onPartial(buffer.toString());
      }
    }

    if (!received) {
      throw LlmException('流式接口没有返回内容');
    }

    final fallbackTitle = title.trim().isEmpty ? _topicFallback(topic) : title.trim();
    return parseLyrics(
      buffer.toString(),
      seed: seed,
      engine: 'cloud-stream:${model.trim()}',
      fallbackTitle: fallbackTitle,
    );
  }

  static String _short(String text) {
    final trimmed = text.trim();
    return trimmed.length > 160 ? trimmed.substring(0, 160) : trimmed;
  }

  /// 解析模型输出。优先按 JSON 解析，失败时退化为“方括号分段”文本解析。
  LyricResult parseLyrics(
    String raw, {
    required int seed,
    required String engine,
    required String fallbackTitle,
  }) {
    var text = raw.trim();
    if (text.startsWith('```')) {
      final firstNewline = text.indexOf('\n');
      if (firstNewline >= 0) text = text.substring(firstNewline + 1);
      if (text.endsWith('```')) {
        text = text.substring(0, text.length - 3);
      }
      text = text.trim();
    }

    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start >= 0 && end > start) {
      try {
        final decoded = jsonDecode(text.substring(start, end + 1));
        if (decoded is Map) {
          final title = (decoded['title'] ?? fallbackTitle).toString().trim();
          final rhyme = (decoded['rhyme'] ?? '').toString().trim();
          final rawSections = decoded['sections'];
          final sections = <LyricSection>[];
          if (rawSections is List) {
            for (final item in rawSections) {
              if (item is! Map) continue;
              final name = (item['name'] ?? '').toString().trim();
              final lines = <String>[];
              final rawLines = item['lines'];
              if (rawLines is List) {
                for (final line in rawLines) {
                  final value = line.toString().trim();
                  if (value.isNotEmpty) lines.add(value);
                }
              }
              if (lines.isEmpty) continue;
              final kindRaw = (item['kind'] ?? '').toString();
              sections.add(
                LyricSection(
                  name: name.isEmpty ? _kindLabel(kindRaw) : name,
                  kind: _kindFor(name, kindRaw),
                  lines: lines,
                ),
              );
            }
          }
          if (sections.isNotEmpty) {
            return LyricResult(
              title: title.isEmpty ? fallbackTitle : title,
              sections: sections,
              fullText: _render(sections),
              rhyme: rhyme,
              seed: seed,
              engine: engine,
            );
          }
        }
      } catch (_) {
        // Fall through to the plain-text parser.
      }
    }

    final sections = _parsePlain(text);
    if (sections.isEmpty) {
      throw LlmException('无法解析云端返回的歌词内容');
    }
    return LyricResult(
      title: fallbackTitle,
      sections: sections,
      fullText: _render(sections),
      rhyme: '',
      seed: seed,
      engine: engine,
    );
  }

  static String _render(List<LyricSection> sections) {
    final buffer = StringBuffer();
    for (var i = 0; i < sections.length; i++) {
      if (i > 0) buffer.writeln();
      buffer.writeln('[${sections[i].name}]');
      for (final line in sections[i].lines) {
        buffer.writeln(line);
      }
    }
    return buffer.toString().trimRight();
  }

  static String _kindLabel(String kind) {
    switch (kind.toLowerCase()) {
      case 'pre':
      case 'prechorus':
        return '预副歌';
      case 'chorus':
        return '副歌';
      case 'bridge':
        return '桥段';
      case 'intro':
        return '前奏';
      case 'outro':
        return '尾声';
      default:
        return '主歌';
    }
  }

  static String _kindFor(String name, String kind) {
    final k = kind.toLowerCase();
    if (k == 'verse' || k == 'pre' || k == 'chorus' || k == 'bridge' ||
        k == 'intro' || k == 'outro') {
      return k;
    }
    if (name.contains('预副歌') || name.contains('导歌')) return 'pre';
    if (name.contains('副歌')) return 'chorus';
    if (name.contains('桥')) return 'bridge';
    if (name.contains('前奏') || name.contains('间奏')) return 'intro';
    if (name.contains('尾声') || name.contains('尾奏')) return 'outro';
    return 'verse';
  }

  static List<LyricSection> _parsePlain(String text) {
    final sections = <LyricSection>[];
    var name = '主歌';
    var kind = 'verse';
    var lines = <String>[];

    void flush() {
      if (lines.isNotEmpty) {
        sections.add(
          LyricSection(name: name, kind: kind, lines: List<String>.of(lines)),
        );
        lines = <String>[];
      }
    }

    for (final rawLine in text.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final header = RegExp(r'^[\[【](.+?)[\]】]$').firstMatch(line);
      if (header != null) {
        flush();
        name = header.group(1)!.trim();
        kind = _kindFor(name, '');
        continue;
      }
      lines.add(line.replaceAll(RegExp(r'^[\[【].*?[\]】]\s*'), ''));
    }
    flush();
    return sections;
  }
}
