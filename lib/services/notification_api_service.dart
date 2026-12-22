import 'dart:async';
import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

/// Calls the authenticated Vercel notification API after a message is saved.
/// Only Firebase-authenticated accounts can request server-side FCM delivery.
class NotificationApiService {
  static const String _endpoint =
      'https://luma-chat-web-git-main-telex5.vercel.app/api/notifications/message';

  static Future<void> notifyMessage({
    required String chatId,
    required String messageId,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return; // Server endpoint requires a verified Firebase ID token.
    try {
      final token = await user.getIdToken();
      if (token == null || token.isEmpty) return;
      final response = await http.post(
        Uri.parse(_endpoint),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'chatId': chatId, 'messageId': messageId}),
      ).timeout(const Duration(seconds: 10));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        assert(() {
          // ignore: avoid_print
          print('Luma notification API failed: ' + response.statusCode.toString());
          return true;
        }());
      }
    } catch (_) {
      // A push failure must never make message sending fail.
    }
  }
}
