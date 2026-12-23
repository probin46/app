import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// Live server-controlled settings, account moderation and announcements.
class AppRemoteConfigService extends ChangeNotifier {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _flagsSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _broadcastsSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _officialStatusesSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _userSub;
  StreamSubscription<User?>? _authSub;

  final Map<String, bool> _flags = <String, bool>{};
  Map<String, dynamic>? _latestBroadcast;
  List<Map<String, dynamic>> _officialStatuses = <Map<String, dynamic>>[];
  Map<String, dynamic> _userControls = <String, dynamic>{};
  String? _watchedUid;
  bool _started = false;

  Map<String, bool> get flags => Map.unmodifiable(_flags);
  Map<String, dynamic>? get latestBroadcast =>
      _latestBroadcast == null ? null : Map.unmodifiable(_latestBroadcast!);
  List<Map<String, dynamic>> get officialStatuses =>
      List.unmodifiable(_officialStatuses.map((item) => Map.unmodifiable(item)));
  bool get hasAdminPremium {
    final expiry = _userControls['admin_premium_expires_at'];
    if (expiry is Timestamp) return expiry.toDate().isAfter(DateTime.now());
    if (expiry is DateTime) return expiry.isAfter(DateTime.now());
    return false;
  }
  bool get isBanned => _userControls['account_status'] == 'banned';
  bool get messagingRestricted => _userControls['messaging_restricted'] == true;
  bool get callingRestricted => _userControls['calling_restricted'] == true;
  bool get groupCreationRestricted =>
      _userControls['group_creation_restricted'] == true;

  bool isEnabled(String key, {bool defaultValue = false}) =>
      _flags[key] ?? defaultValue;

  /// Feature controls default to enabled until an Owner explicitly changes them.
  bool featureAllowed(String key) => isEnabled(key, defaultValue: true);

  void watchUser(String? uid) {
    if (_watchedUid == uid) return;
    _watchedUid = uid;
    _userSub?.cancel();
    _userControls = <String, dynamic>{};
    if (uid == null || uid.isEmpty) return;
    _userSub = _firestore.collection('users').doc(uid).snapshots().listen(
      (snapshot) {
        _userControls = snapshot.data() ?? <String, dynamic>{};
        notifyListeners();
      },
      onError: (Object error) =>
          debugPrint('[ACCOUNT CONTROL] listener failed: $error'),
    );
  }

  void start() {
    if (_started) return;
    _started = true;

    _flagsSub = _firestore.collection('app_remote_config').snapshots().listen(
      (snapshot) {
        _flags
          ..clear()
          ..addEntries(snapshot.docs.map((doc) =>
              MapEntry(doc.id, doc.data()['enabled'] == true)));
        notifyListeners();
      },
      onError: (Object error) =>
          debugPrint('[REMOTE CONFIG] listener failed: $error'),
    );

    _broadcastsSub =
        _firestore.collection('admin_broadcasts').snapshots().listen(
      (snapshot) {
        final published = snapshot.docs
            .map((doc) => <String, dynamic>{'id': doc.id, ...doc.data()})
            .where((item) {
              if (item['status'] != 'published' ||
                  (item['audience'] != null && item['audience'] != 'all')) {
                return false;
              }
              final expiry = item['expires_at'];
              return expiry is! Timestamp ||
                  expiry.millisecondsSinceEpoch > DateTime.now().millisecondsSinceEpoch;
            })
            .toList();
        published.sort((a, b) {
          int time(Map<String, dynamic> item) {
            final value = item['published_at'] ?? item['created_at'];
            return value is Timestamp ? value.millisecondsSinceEpoch : 0;
          }
          return time(b).compareTo(time(a));
        });
        _latestBroadcast = published.isEmpty ? null : published.first;
        notifyListeners();
      },
      onError: (Object error) =>
          debugPrint('[BROADCAST] listener failed: $error'),
    );

    _officialStatusesSub = _firestore
        .collection('official_statuses')
        .where('status', isEqualTo: 'published')
        .snapshots()
        .listen(
      (snapshot) {
        final now = DateTime.now();
        final items = snapshot.docs
            .map((doc) => <String, dynamic>{'id': doc.id, ...doc.data()})
            .where((item) {
              final expiry = item['expires_at'];
              return expiry is! Timestamp || expiry.toDate().isAfter(now);
            })
            .toList();
        items.sort((a, b) {
          int time(Map<String, dynamic> item) {
            final value = item['published_at'] ?? item['created_at'];
            return value is Timestamp ? value.millisecondsSinceEpoch : 0;
          }
          return time(b).compareTo(time(a));
        });
        _officialStatuses = items;
        notifyListeners();
      },
      onError: (Object error) =>
          debugPrint('[OFFICIAL STATUS] listener failed: $error'),
    );

    _authSub = _auth.authStateChanges().listen((user) => watchUser(user?.uid));
    watchUser(_auth.currentUser?.uid);
  }

  @override
  void dispose() {
    _flagsSub?.cancel();
    _broadcastsSub?.cancel();
    _officialStatusesSub?.cancel();
    _userSub?.cancel();
    _authSub?.cancel();
    super.dispose();
  }
}
