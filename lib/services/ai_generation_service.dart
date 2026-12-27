import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api_config.dart';

/// Shared Gemini text-generation client for Luma's AI features.
class AiGenerationService {
  AiGenerationService._();

  static const String model = 'gemini-3.8-flash';
  static const Duration _timeout = Duration(seconds: 45);

  static Future<String> generate(
    String prompt, {
    String systemInstruction = 'You are Luma AI, a helpful assistant inside Luma Chat. Be accurate, clear, and concise.',
    double temperature = 0.7,
  }) async {
    final apiKey = ApiConfig.geminiApiKey.trim();
    if (apiKey.isEmpty) {
      throw const AiGenerationException('Luma AI is not configured yet. Please try again later.');
    }
    if (prompt.trim().isEmpty) {
      throw const AiGenerationException('Please enter a prompt.');
    }

    final uri = Uri.https('generativelanguage.googleapis.com',
        '/v1beta/models/$model:generateContent', {'key': apiKey});
    late final http.Response response;
    try {
      response = await http.post(uri,
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode({
          'systemInstruction': {'parts': [{'text': systemInstruction}]},
          'contents': [{'role': 'user', 'parts': [{'text': prompt.trim()}]}],
          'generationConfig': {'temperature': temperature.clamp(0.0, 1.0), 'maxOutputTokens': 4096},
        }),
      ).timeout(_timeout);
    } on Exception {
      throw const AiGenerationException('Could not connect to Luma AI. Check your connection and try again.');
    }

    Map<String, dynamic> payload;
    try {
      final decoded = jsonDecode(response.body);
      payload = decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
    } catch (_) {
      throw const AiGenerationException('Luma AI returned an unreadable response. Please try again.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final error = payload['error'];
      final message = error is Map ? (error['message'] ?? '').toString() : '';
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw const AiGenerationException('Luma AI could not authenticate. Please contact support.');
      }
      if (response.statusCode == 429) {
        throw const AiGenerationException('Luma AI is busy right now. Please wait a moment and try again.');
      }
      throw AiGenerationException(message.isNotEmpty ? message : 'Luma AI request failed (${response.statusCode}).');
    }

    final candidates = payload['candidates'];
    if (candidates is List && candidates.isNotEmpty && candidates.first is Map) {
      final content = candidates.first['content'];
      final parts = content is Map ? content['parts'] : null;
      if (parts is List) {
        final answer = parts.whereType<Map>().map((part) => part['text'])
            .whereType<String>().join('\n').trim();
        if (answer.isNotEmpty) return answer;
      }
    }
    throw const AiGenerationException('Luma AI could not generate an answer for that request.');
  }
  static Future<String> transcribeAudio(
    List<int> audioBytes, {
    String mimeType = 'audio/mp4',
  }) async {
    final apiKey = ApiConfig.geminiApiKey.trim();
    if (apiKey.isEmpty) {
      throw const AiGenerationException('Luma AI is not configured yet.');
    }
    if (audioBytes.isEmpty) {
      throw const AiGenerationException('This voice message is empty.');
    }
    final uri = Uri.https('generativelanguage.googleapis.com',
        '/v1beta/models/$model:generateContent', {'key': apiKey});
    late final http.Response response;
    try {
      response = await http.post(
        uri,
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode({
          'contents': [{
            'role': 'user',
            'parts': [
              {'text': 'Transcribe the spoken words in this audio exactly. Return only the transcript. If no speech is present, say that no speech was detected.'},
              {'inline_data': {'mime_type': mimeType, 'data': base64Encode(audioBytes)}},
            ],
          }],
          'generationConfig': {'temperature': 0.1, 'maxOutputTokens': 4096},
        }),
      ).timeout(_timeout);
    } on Exception {
      throw const AiGenerationException('Could not connect to Luma AI. Please try again.');
    }
    Map<String, dynamic> payload;
    try {
      final decoded = jsonDecode(response.body);
      payload = decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
    } catch (_) {
      throw const AiGenerationException('Luma AI returned an unreadable response.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final error = payload['error'];
      final message = error is Map ? (error['message'] ?? '').toString() : '';
      throw AiGenerationException(message.isNotEmpty ? message : 'Transcription failed (' + response.statusCode.toString() + ').');
    }
    final candidates = payload['candidates'];
    if (candidates is List && candidates.isNotEmpty && candidates.first is Map) {
      final content = candidates.first['content'];
      final parts = content is Map ? content['parts'] : null;
      if (parts is List) {
        final answer = parts.whereType<Map>().map((part) => part['text'])
            .whereType<String>().join('\\n').trim();
        if (answer.isNotEmpty) return answer;
      }
    }
    throw const AiGenerationException('No transcript was returned for this voice message.');
  }

}

class AiGenerationException implements Exception {
  final String message;
  const AiGenerationException(this.message);
  @override
  String toString() => message;
}