import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

class TtsException implements Exception {
  TtsException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// OpenAI `/audio/speech` 兼容的语音合成客户端。
///
/// 支持 OpenAI、Azure OpenAI 兼容网关、OneAPI、以及本地部署的兼容服务
/// （如 openedai-speech / LocalAI）。
class TtsService {
  TtsService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  String _endpoint(String baseUrl) {
    var base = baseUrl.trim();
    if (base.isEmpty) {
      throw TtsException('请先在设置中填写 TTS 接口地址');
    }
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    if (base.endsWith('/audio/speech')) return base;
    return '$base/audio/speech';
  }

  Future<Uint8List> synthesize({
    required String baseUrl,
    required String apiKey,
    required String model,
    required String voice,
    required String text,
    String format = 'mp3',
    double speed = 1.0,
    String instructions = '',
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      throw TtsException('歌词行为空，无法合成');
    }
    if (apiKey.trim().isEmpty) {
      throw TtsException('请先在设置中填写 TTS API Key');
    }
    final uri = Uri.tryParse(_endpoint(baseUrl));
    if (uri == null || !uri.hasScheme) {
      throw TtsException('TTS 接口地址格式不正确');
    }

    late http.Response response;
    try {
      response = await _client
          .post(
            uri,
            headers: <String, String>{
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${apiKey.trim()}',
            },
            body: jsonEncode(<String, dynamic>{
              'model': model.trim().isEmpty ? 'tts-1' : model.trim(),
              'input': trimmed,
              'voice': voice.trim().isEmpty ? 'alloy' : voice.trim(),
              'response_format': format,
              'speed': speed.clamp(0.5, 2.0),
              // 只有支持该字段的模型（gpt-4o-mini-tts 等）才发，
              // 通过设置页开关控制，避免 tts-1 直接 400。
              if (instructions.trim().isNotEmpty)
                'instructions': instructions.trim(),
            }),
          )
          .timeout(const Duration(seconds: 60));
    } on TimeoutException {
      throw TtsException('TTS 请求超时');
    } catch (error) {
      throw TtsException('TTS 请求失败：$error');
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      var detail = '';
      try {
        final body = jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
        if (body is Map) {
          final err = body['error'];
          if (err is Map) {
            detail = (err['message'] ?? '').toString();
          } else {
            detail = (body['message'] ?? '').toString();
          }
        }
      } catch (_) {
        detail = utf8.decode(response.bodyBytes, allowMalformed: true);
        if (detail.length > 160) detail = detail.substring(0, 160);
      }
      throw TtsException(
        'TTS 返回 ${response.statusCode}${detail.isEmpty ? '' : '：$detail'}',
      );
    }

    final bytes = response.bodyBytes;
    if (bytes.length < 512) {
      throw TtsException('TTS 返回的音频数据为空（可能是接口不支持 /audio/speech）');
    }
    return bytes;
  }
}
