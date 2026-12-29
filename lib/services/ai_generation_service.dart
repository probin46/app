import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:http/http.dart' as http;

/// Premium AI requests are routed through the Luma server so the Gemini key
/// never ships inside the Android APK or Flutter Web bundle.
class AiGenerationService {
  AiGenerationService._();

  static const String _endpoint =
      'https://luma-chat-web-git-main-telex5.vercel.app/api/premium/ai';
  static const Duration _timeout = Duration(seconds: 50);

  static Future<String> generate(
    String prompt, {
    String feature = 'ai_assistant',
    String systemInstruction =
        'You are Luma AI, a helpful assistant inside Luma Chat. Be accurate, clear, and concise.',
    double temperature = 0.7,
  }) async {
    if (prompt.trim().isEmpty) {
      throw const AiGenerationException('Please enter a prompt.');
    }
    final token = await _getToken();
    late final http.Response response;
    try {
      response = await http.post(
        Uri.parse(_endpoint),
        headers: {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'},
        body: jsonEncode({
          'feature': feature,
          'prompt': prompt.trim(),
          'systemInstruction': systemInstruction,
          'temperature': temperature.clamp(0.0, 1.0),
        }),
      ).timeout(_timeout);
    } on Exception {
      throw const AiGenerationException('Could not connect to Luma AI. Check your connection and try again.');
    }
    final payload = _decode(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AiGenerationException((payload['error'] ?? 'Luma AI request failed (${response.statusCode}).').toString());
    }
    final answer = (payload['text'] ?? '').toString().trim();
    if (answer.isEmpty) throw const AiGenerationException('Luma AI could not generate an answer for that request.');
    return answer;
  }

  static Future<String> transcribeAudio(List<int> audioBytes, {String mimeType = 'audio/mp4'}) async {
    if (audioBytes.isEmpty) throw const AiGenerationException('This voice message is empty.');
    if (audioBytes.length > 2900000) {
      throw const AiGenerationException('For online transcription, choose an audio file smaller than 3MB.');
    }
    final token = await _getToken();
    late final http.Response response;
    try {
      response = await http.post(
        Uri.parse(_endpoint),
        headers: {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'},
        body: jsonEncode({
          'feature': 'voice_transcription',
          'mimeType': mimeType,
          'audioBase64': base64Encode(audioBytes),
        }),
      ).timeout(_timeout);
    } on Exception {
      throw const AiGenerationException('Could not connect to Luma AI. Please try again.');
    }
    final payload = _decode(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AiGenerationException((payload['error'] ?? 'Voice transcription failed (${response.statusCode}).').toString());
    }
    final transcript = (payload['text'] ?? '').toString().trim();
    if (transcript.isEmpty) throw const AiGenerationException('No transcript was returned for this voice message.');
    return transcript;
  }



  static Future<String> transcribeAudioUrl(String audioUrl) async {
    if (audioUrl.trim().isEmpty) {
      throw const AiGenerationException('This voice message has no audio file.');
    }
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw const AiGenerationException('Sign in to transcribe voice messages.');
    var sourceUrl = audioUrl;
    Reference? temporaryUpload;
    try {
      final parsed = Uri.tryParse(audioUrl);
      if (parsed == null || parsed.scheme != 'https') {
        throw const AiGenerationException('This voice message has an invalid media link.');
      }
      // Chat voice recordings are stored on Cloudinary. Copy them to a short-
      // lived Firebase Storage object so the existing server endpoint can
      // securely fetch the audio without sending a large base64 request.
      if (parsed.host == 'res.cloudinary.com') {
        final download = await http.get(parsed).timeout(const Duration(seconds: 40));
        if (download.statusCode < 200 || download.statusCode >= 300) {
          throw const AiGenerationException('Could not download this voice message.');
        }
        if (download.bodyBytes.length > 20 * 1024 * 1024) {
          throw const AiGenerationException('Voice messages must be 20MB or smaller to transcribe.');
        }
        final path = parsed.path.toLowerCase();
        final mimeType = path.endsWith('.mp3') ? 'audio/mpeg'
            : path.endsWith('.wav') ? 'audio/wav'
            : path.endsWith('.ogg') ? 'audio/ogg' : 'audio/mp4';
        temporaryUpload = FirebaseStorage.instance.ref()
            .child('users/${user.uid}/transcription_temp/${DateTime.now().microsecondsSinceEpoch}.audio');
        await temporaryUpload.putData(download.bodyBytes, SettableMetadata(contentType: mimeType));
        sourceUrl = await temporaryUpload.getDownloadURL();
      }
      final token = await _getToken();
      final response = await http.post(
        Uri.parse(_endpoint),
        headers: {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'},
        body: jsonEncode({'feature': 'voice_transcription', 'audioUrl': sourceUrl}),
      ).timeout(const Duration(seconds: 80));
      final payload = _decode(response.body);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw AiGenerationException((payload['error'] ?? 'Voice transcription failed (${response.statusCode}).').toString());
      }
      final transcript = (payload['text'] ?? '').toString().trim();
      if (transcript.isEmpty) throw const AiGenerationException('No transcript was returned for this voice message.');
      return transcript;
    } on AiGenerationException {
      rethrow;
    } on Exception {
      throw const AiGenerationException('Could not connect to Luma AI. Please try again.');
    } finally {
      if (temporaryUpload != null) {
        try { await temporaryUpload.delete(); } catch (_) {}
      }
    }
  }

  static Future<Uint8List> generateWallpaperImage(String description) async {
    if (description.trim().isEmpty) {
      throw const AiGenerationException('Describe the wallpaper you want.');
    }
    final token = await _getToken();
    late final http.Response response;
    try {
      response = await http.post(
        Uri.parse(_endpoint),
        headers: {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'},
        body: jsonEncode({
          'feature': 'ai_wallpaper_creator',
          'prompt': description.trim(),
        }),
      ).timeout(const Duration(seconds: 100));
    } on Exception {
      throw const AiGenerationException('Could not connect to Luma AI image generation.');
    }
    final payload = _decode(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AiGenerationException((payload['error'] ?? 'Wallpaper generation failed (${response.statusCode}).').toString());
    }
    final encoded = (payload['imageBase64'] ?? '').toString();
    if (encoded.isEmpty) throw const AiGenerationException('Luma AI did not return a wallpaper image.');
    try {
      return base64Decode(encoded);
    } catch (_) {
      throw const AiGenerationException('Luma AI returned an invalid wallpaper image.');
    }
  }

  static Future<String> _getToken() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw const AiGenerationException('Sign in to use Luma Premium AI.');
    final token = await user.getIdToken();
    if (token == null || token.isEmpty) throw const AiGenerationException('Your Luma session expired. Sign in again.');
    return token;
  }

  static Map<String, dynamic> _decode(String body) {
    try {
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
    } catch (_) {
      throw const AiGenerationException('Luma AI returned an unreadable response.');
    }
  }
}

class AiGenerationException implements Exception {
  final String message;
  const AiGenerationException(this.message);
  @override
  String toString() => message;
}
