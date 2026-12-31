import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

DateTime? _dateValue(dynamic value) {
  if (value is Timestamp) return value.toDate();
  if (value is DateTime) return value;
  // Remote Control API serialises Firestore timestamps as ISO-8601 strings.
  if (value is String) return DateTime.tryParse(value)?.toLocal();
  // Also accept millisecond timestamps from trusted server responses.
  if (value is num && value > 100000000000) {
    return DateTime.fromMillisecondsSinceEpoch(value.toInt());
  }
  return null;
}

/// Premium is active when either a verified store purchase or a separate,
/// server-issued admin grant is still valid. Admin grants never overwrite
/// Google Play entitlement fields.
bool hasVerifiedPremium(Map<String, dynamic>? data, {DateTime? now}) {
  if (data == null) return false;
  final current = now ?? DateTime.now();
  final paidExpiry = _dateValue(data['premium_expires_at']);
  final paid = data['is_premium'] == true &&
      data['premium_verified'] == true &&
      paidExpiry != null && paidExpiry.isAfter(current);
  final adminExpiry = _dateValue(data['admin_premium_expires_at']);
  final adminGrant = data['admin_premium_grant_source'] == 'admin_grant' &&
      adminExpiry != null && adminExpiry.isAfter(current);
  return paid || adminGrant;
}

/// Confirms a server-issued Firebase claim for either entitlement source.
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
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final paidExpiry = claims['luma_premium_expires_at'];
    final adminExpiry = claims['luma_admin_premium_expires_at'];
    final paidValid = claims['luma_premium'] == true &&
        paidExpiry is num && paidExpiry.toInt() > now;
    final adminValid = adminExpiry is num && adminExpiry.toInt() > now;
    return paidValid || adminValid;
  } catch (_) {
    return false;
  }
}
