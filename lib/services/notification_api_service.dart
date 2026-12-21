/// Mobile message notifications are sent by the trusted Firestore onCreate
/// function. This covers both Firebase Auth sessions and the app's legacy
/// locally persisted account sessions without trusting a client-supplied UID.
/// Kept as a compatibility shim because existing chat screens still call it.
class NotificationApiService {
  static Future<void> notifyMessage({
    required String chatId,
    required String messageId,
  }) async {
    // The server-side onNewMessage trigger owns mobile push fan-out.
  }
}
