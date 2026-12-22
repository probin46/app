import 'package:cloud_firestore/cloud_firestore.dart';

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
