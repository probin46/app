import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Pulls the signed-in user's live app controls from the Luma Control website API.
/// The website API verifies Firebase ID tokens and reads the existing Firebase data.
class AppRemoteConfigService extends ChangeNotifier {
  static const String _endpoint =
      'https://luma-control-preview.vercel.app/api/mobile/config';
  static const Duration _refreshInterval = Duration(seconds: 20);

  final FirebaseAuth _auth = FirebaseAuth.instance;
  Timer? _pollTimer;
  StreamSubscription<User?>? _authSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _flagsSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _userSub;

  final Map<String, bool> _flags = <String, bool>{};
  Map<String, dynamic>? _latestBroadcast;
  List<Map<String, dynamic>> _officialStatuses = <Map<String, dynamic>>[];
  Map<String, dynamic> _userControls = <String, dynamic>{};
  String? _watchedUid;
  bool _started = false;
  bool _loading = false;

  Map<String, bool> get flags => Map.unmodifiable(_flags);
  Map<String, dynamic>? get latestBroadcast =>
      _latestBroadcast == null ? null : Map.unmodifiable(_latestBroadcast!);
  List<Map<String, dynamic>> get officialStatuses =>
      List.unmodifiable(_officialStatuses.map((item) => Map.unmodifiable(item)));
  String? get officialStatusAccountUid =>
      _officialStatusAccountUid;
  String? _officialStatusAccountUid;

  bool get hasAdminPremium {
    final expiry = _date(_userControls['admin_premium_expires_at']);
    return expiry != null && expiry.isAfter(DateTime.now());
  }

  bool get isBanned => _userControls['account_status'] == 'banned';
  Map<String, dynamic> get banStatus => <String, dynamic>{
    'is_banned': isBanned,
    'ban_level': 'permanent',
    'ban_reason': _userControls['moderation_reason'] ?? 'Violation of Luma Chat rules',
    'banned_until': null,
  };
  bool get messagingRestricted => _userControls['messaging_restricted'] == true;
  bool get callingRestricted => _userControls['calling_restricted'] == true;
  bool get groupCreationRestricted =>
      _userControls['group_creation_restricted'] == true;

  bool isEnabled(String key, {bool defaultValue = false}) =>
      _flags[key] ?? defaultValue;

  bool featureAllowed(String key) => isEnabled(key, defaultValue: true);

  DateTime? _date(dynamic value) {
    if (value is DateTime) return value;
    if (value is String) return DateTime.tryParse(value);
    return null;
  }

  void _clearForSignedOut() {
    _flags.clear();
    _latestBroadcast = null;
    _officialStatuses = <Map<String, dynamic>>[];
    _officialStatusAccountUid = null;
    _userControls = <String, dynamic>{};
    notifyListeners();
  }

  void watchUser(String? uid) {
    if (_watchedUid == uid) return;
    _watchedUid = uid;
    if (uid == null || uid.isEmpty) {
      _pollTimer?.cancel();
      _flagsSub?.cancel();
      _userSub?.cancel();
      _clearForSignedOut();
      return;
    }
    _flagsSub?.cancel();
    _userSub?.cancel();

    // Listen directly to the existing Firebase project for immediate control
    // updates. The authenticated Vercel API remains as a fallback for fields
    // protected from direct client reads by Firestore security rules.
    _flagsSub = FirebaseFirestore.instance
        .collection('app_remote_config')
        .snapshots()
        .listen((snapshot) {
      _flags
        ..clear()
        ..addEntries(snapshot.docs.map((doc) =>
            MapEntry(doc.id, doc.data()['enabled'] == true)));
      notifyListeners();
    }, onError: (Object error) {
      debugPrint('[REMOTE CONFIG FIRESTORE] flags listener failed: $error');
    });

    _userSub = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .snapshots()
        .listen((snapshot) {
      if (snapshot.exists) {
        _userControls = <String, dynamic>{
          ..._userControls,
          ...?snapshot.data(),
        };
      }
      notifyListeners();
    }, onError: (Object error) {
      debugPrint('[REMOTE CONFIG FIRESTORE] user listener failed: $error');
    });

    _refresh();
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(_refreshInterval, (_) => _refresh());
  }

  Future<void> _refresh() async {
    if (_loading) return;
    final user = _auth.currentUser;
    if (user == null || user.uid != _watchedUid) return;
    _loading = true;
    try {
      final token = await user.getIdToken();
      if (token == null || token.isEmpty) return;
      final response = await http.get(
        Uri.parse(_endpoint),
        headers: <String, String>{
          'Authorization': 'Bearer $token',
          'Accept': 'application/json',
        },
      ).timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        // An API/network failure is not evidence that an account is banned.
        // Keep the last verified controls and retry on the next poll.
        debugPrint('[REMOTE CONFIG API] HTTP ${response.statusCode}');
        if (response.statusCode == 401) {
          try {
            await user.getIdToken(true);
          } catch (error) {
            debugPrint('[REMOTE CONFIG API] token refresh failed: $error');
          }
        }
        return;
      }
      final payload = jsonDecode(response.body) as Map<String, dynamic>;
      if (payload['ok'] != true || payload['uid'] != user.uid) return;

      final flags = payload['flags'];
      _flags
        ..clear()
        ..addEntries(flags is Map
            ? flags.entries.map((entry) =>
                MapEntry(entry.key.toString(), entry.value == true))
            : const <MapEntry<String, bool>>[]);

      final controls = payload['user'];
      _userControls = controls is Map
          ? Map<String, dynamic>.from(controls)
          : <String, dynamic>{};
      final expiry = _userControls['admin_premium_expires_at'];
      if (expiry is String) _userControls['admin_premium_expires_at'] = expiry;

      _officialStatusAccountUid = payload['official_status_account_uid']?.toString();

      final broadcast = payload['latest_broadcast'];
      _latestBroadcast = broadcast is Map
          ? Map<String, dynamic>.from(broadcast)
          : null;

      final statuses = payload['official_statuses'];
      _officialStatuses = statuses is List
          ? statuses.whereType<Map>().map((item) =>
              Map<String, dynamic>.from(item)).toList()
          : <Map<String, dynamic>>[];

      notifyListeners();
    } catch (error) {
      debugPrint('[REMOTE CONFIG API] refresh failed: $error');
    } finally {
      _loading = false;
    }
  }

  void start() {
    if (_started) return;
    _started = true;
    _authSub = _auth.authStateChanges().listen((user) => watchUser(user?.uid));
    watchUser(_auth.currentUser?.uid);
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _flagsSub?.cancel();
    _userSub?.cancel();
    _authSub?.cancel();
    super.dispose();
  }
}
