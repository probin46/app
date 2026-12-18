import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:agora_token_service/agora_token_service.dart';
import 'package:http/http.dart' as http;

/// Put this file at lib/services/call_server.dart
///
/// Where the app gets its Agora call token. No Render needed.
///
/// THREE WAYS TO RUN (pick one):
///
///  A) In-app tokens, no server (easiest if the Agora project requires tokens)
///     Fill in [appId] and [appCertificate] below. The app makes its own tokens.
///     Downside: the certificate is inside the app, so someone who takes your app apart
///     could find it. Fine for testing and small apps; move to B later.
///     Needs:  flutter pub add agora_token_service
///
///  B) Firebase Cloud Function (secure)
///     Deploy the agoraToken function from server/functions/index.js, then paste its
///     URL into [tokenUrl], for example
///     'https://us-central1-YOUR-PROJECT.cloudfunctions.net/agoraToken'
///
///  C) No token at all
///     Only works if the Agora project has no certificate. Leave both empty.
class TokenResult {
  final String token;
  final String? error;
  const TokenResult(this.token, [this.error]);
  bool get ok => token.isNotEmpty;
}

class CallServer {
  /// Agora console → your project → App ID. Main.dart uses this one too.
  static const String appId = '2321bc5959704b50abeed4024f903497'; // ← replace with the NEW App ID

  /// Agora console → your project → Config → Primary certificate. '' = not used.
  static const String appCertificate = '8ba11340868849a3a6bd6a7a35dfe15f';

  /// URL of the agoraToken Cloud Function (option B). '' = not used.
  static const String tokenUrl = '';

  static bool get needsToken => tokenUrl.isNotEmpty || appCertificate.isNotEmpty;

  // Nothing to keep awake any more. Kept so existing calls still compile.
  static void warmUp() {}
  static void startKeepAlive() {}
  static void stopKeepAlive() {}

  /// The call push is sent by the Cloud Function the moment the call is created,
  /// so the app has nothing to ask the server for. Kept so existing calls still compile.
  static Future<void> notify(String callId, String action) async {}

  static Future<TokenResult> fetchToken(
    String channel, {
    void Function(String hint)? onProgress,
  }) async {
    if (!needsToken) return const TokenResult(''); // option C: no token needed

    // Option A: make the token right here (instant, works offline)
    if (tokenUrl.isEmpty) {
      try {
        final expire = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
        final t = RtcTokenBuilder.build(
          appId: appId,
          appCertificate: appCertificate,
          channelName: channel,
          uid: '0', // 0 = valid for any uid, which is what the app joins with
          role: RtcRole.publisher,
          expireTimestamp: expire,
        );
        return TokenResult(t);
      } catch (e) {
        return TokenResult('', 'could not build token: $e');
      }
    }

    // Option B: ask the Cloud Function
    final uri = Uri.parse(tokenUrl).replace(queryParameters: {'channelName': channel});
    const timeouts = [10, 15, 20]; // seconds per attempt
    String? lastError;

    for (var round = 0; round < timeouts.length; round++) {
      try {
        final r = await http.get(uri).timeout(Duration(seconds: timeouts[round]));
        if (r.statusCode == 200) {
          final data = jsonDecode(r.body);
          final t = (data['token'] ?? '').toString();
          if (t.isNotEmpty) return TokenResult(t);
          lastError = 'server sent an empty token';
        } else {
          lastError = 'server answered HTTP ${r.statusCode}';
        }
      } on TimeoutException {
        lastError = 'server did not answer in time';
      } on SocketException {
        lastError = 'no internet connection';
      } catch (e) {
        lastError = e.runtimeType.toString();
      }
      debugPrint('Token fetch (try ${round + 1}) → $lastError');
      if (round == 0) onProgress?.call('Still connecting…');
      await Future.delayed(const Duration(seconds: 1));
    }
    return TokenResult('', lastError);
  }
}
