import 'dart:async';
import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

/// Calls the authenticated Vercel notification API after a message is saved.
/// Legacy local/mock sessions are covered by the trusted Firestore trigger.
class NotificationApiService {
  static const String _endpoint =
      'https://luma-chat-web-telex5.vercel.app/api/notifications/message';

  static Future<void> notifyMessage({
    required String chatId,
    required String messageId,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return; // Mock sessions use the Firestore server trigger.
    try {
      final token = await user.getIdToken();
      if (token == null || token.isEmpty) return;
      await http.post(
        Uri.parse(_endpoint),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'chatId': chatId, 'messageId': messageId}),
      ).timeout(const Duration(seconds: 12));
    } catch (_) {
      // A push failure must never make message sending fail.
    }
  }
}
