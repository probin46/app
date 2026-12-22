import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// Premium is active only when a trusted backend has verified the store
/// purchase and its expiry is still in the future.
bool hasVerifiedPremium(Map<String, dynamic>? data, {DateTime? now}) {
  if (data == null || data['is_premium'] != true || data['premium_verified'] != true) {
    return false;
  }
  final expiry = data['premium_expires_at'];
  DateTime? expiresAt;
  if (expiry is Timestamp) {
    expiresAt = expiry.toDate();
  } else if (expiry is DateTime) {
    expiresAt = expiry;
  }
  return expiresAt != null && expiresAt.isAfter(now ?? DateTime.now());
}

/// Confirms the server-issued Firebase custom claim as well as the mirrored
/// Firestore expiry. A client cannot grant itself this custom claim.
Future<bool> hasVerifiedPremiumForCurrentUser(
  Map<String, dynamic>? data, {
  bool forceRefresh = false,
}) async {
  if (!hasVerifiedPremium(data)) return false;
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) return false;
  try {
    final token = await user.getIdTokenResult(forceRefresh);
    final claims = token.claims ?? const <String, dynamic>{};
    final expires = claims['luma_premium_expires_at'];
    final expirySeconds = expires is num ? expires.toInt() : 0;
    return claims['luma_premium'] == true &&
        expirySeconds * 1000 > DateTime.now().millisecondsSinceEpoch;
  } catch (_) {
    return false;
  }
}
