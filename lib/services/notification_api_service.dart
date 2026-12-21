import 'package:firebase_auth/firebase_auth.dart';

/// Mobile message notifications are sent by the trusted Firestore onCreate
/// function. This covers both Firebase Auth sessions and the app's legacy
/// local/mock account sessions without trusting a client-supplied user ID.
/// Kept as a no-op shim because existing chat screens still call this method.
class NotificationApiService {
  static Future<void> notifyMessage({
    required String chatId,
    required String messageId,
  }) async {
    // Server-side onNewMessage trigger owns mobile push fan-out.
    // FirebaseAuth is intentionally not used here: some valid app sessions
    // are persisted locally and do not have a Firebase ID token.
    FirebaseAuth.instance.currentUser; // Keep Firebase Auth dependency initialized.
  }
}
