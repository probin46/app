import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Put this file at lib/services/call_server.dart
///
/// Where the app gets its Agora call token. No Render needed.
///
/// TWO WAYS TO RUN (pick one):
///
///  A) No server at all (simplest, works right now)
///     Agora console → your project → turn OFF "Primary certificate" (App Certificate).
///     Leave [tokenUrl] empty. The app then joins calls without a token.
///
///  B) Firebase Cloud Function (more secure)
///     Deploy the agoraToken function from server/functions/index.js, then paste its
///     URL into [tokenUrl], for example
///     'https://us-central1-YOUR-PROJECT.cloudfunctions.net/agoraToken'
class TokenResult {
  final String token;
  final String? error;
  const TokenResult(this.token, [this.error]);
  bool get ok => token.isNotEmpty;
}

class CallServer {
  /// '' = join without a token (option A).
  static const String tokenUrl = '';

  static bool get needsToken => tokenUrl.isNotEmpty;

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
    if (!needsToken) return const TokenResult(''); // option A: no token needed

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
