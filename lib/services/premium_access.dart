import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'account_manager.dart';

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

/// Checks the server-issued Firebase claims first. Admin grants are written
/// to both custom claims and the user document; the claim remains authoritative
/// even when a client Firestore read is delayed or filtered by security rules.
Future<bool> hasVerifiedPremiumForCurrentUser(
  Map<String, dynamic>? data, {
  bool forceRefresh = false,
  String? expectedUid,
}) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user != null && (expectedUid == null || user.uid == expectedUid)) {
    try {
      final token = await user.getIdTokenResult(forceRefresh);
      final claims = token.claims ?? const <String, dynamic>{};
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final paidExpiry = claims['luma_premium_expires_at'];
      final adminExpiry = claims['luma_admin_premium_expires_at'];
      final paidValid = claims['luma_premium'] == true &&
          paidExpiry is num && paidExpiry.toInt() > now;
      final adminValid = adminExpiry is num && adminExpiry.toInt() > now;
      if (paidValid || adminValid) return true;
    } catch (_) {
      // Continue to the Firestore entitlement fallback below.
    }
  }
  return hasVerifiedPremium(data);
}


/// Resolves Premium for a specific account. If the current Firebase session
/// belongs to another saved account (or the account is in local switch mode),
/// use the previously verified per-account entitlement rather than the other
/// Firebase user's claims.
Future<bool> hasVerifiedPremiumForAccount(
  String uid,
  Map<String, dynamic>? data, {
  bool forceRefresh = false,
}) async {
  final firebaseUid = FirebaseAuth.instance.currentUser?.uid;
  final entitlementInDocument = data?.containsKey('is_premium') == true ||
      data?.containsKey('admin_premium_grant_source') == true;
  if (firebaseUid == uid || entitlementInDocument) {
    return hasVerifiedPremiumForCurrentUser(
      data,
      forceRefresh: forceRefresh,
      expectedUid: uid,
    );
  }
  final accounts = await AccountManager.load();
  for (final account in accounts) {
    if (account.uid == uid) return account.isPremium;
  }
  return false;
}

/// Returns the verified entitlement end date, including admin-granted Premium.
Future<DateTime?> getPremiumExpiryForCurrentUser(
  Map<String, dynamic>? data, {
  String? expectedUid,
}) async {
  final paid = _dateValue(data?['premium_expires_at']);
  final admin = _dateValue(data?['admin_premium_expires_at']);
  DateTime? expiry;
  if (data?['is_premium'] == true && data?['premium_verified'] == true &&
      paid != null && paid.isAfter(DateTime.now())) {
    expiry = paid;
  }
  if (data?['admin_premium_grant_source'] == 'admin_grant' &&
      admin != null && admin.isAfter(DateTime.now()) &&
      (expiry == null || admin.isAfter(expiry))) {
    expiry = admin;
  }
  try {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null && (expectedUid == null || user.uid == expectedUid)) {
      final claims = (await user.getIdTokenResult()).claims ?? const <String, dynamic>{};
      for (final key in ['luma_premium_expires_at', 'luma_admin_premium_expires_at']) {
        final value = claims[key];
        if (value is num) {
          final candidate = DateTime.fromMillisecondsSinceEpoch(value.toInt() * 1000);
          if (candidate.isAfter(DateTime.now()) &&
              (expiry == null || candidate.isAfter(expiry))) expiry = candidate;
        }
      }
    }
  } catch (_) {}
  return expiry;
}
