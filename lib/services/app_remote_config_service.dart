import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

/// Live, server-controlled app settings and announcements.
/// The Admin dashboard writes these documents; every connected app receives
/// changes through Firestore snapshots without requiring a reinstall.
class AppRemoteConfigService extends ChangeNotifier {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _flagsSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _broadcastsSub;

  final Map<String, bool> _flags = <String, bool>{};
  Map<String, dynamic>? _latestBroadcast;
  bool _started = false;

  Map<String, bool> get flags => Map.unmodifiable(_flags);
  Map<String, dynamic>? get latestBroadcast =>
      _latestBroadcast == null ? null : Map.unmodifiable(_latestBroadcast!);

  bool isEnabled(String key, {bool defaultValue = false}) =>
      _flags[key] ?? defaultValue;

  void start() {
    if (_started) return;
    _started = true;

    _flagsSub = _firestore.collection('app_remote_config').snapshots().listen(
      (snapshot) {
        _flags
          ..clear()
          ..addEntries(snapshot.docs.map((doc) => MapEntry(
                doc.id,
                doc.data()['enabled'] == true,
              )));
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
            .where((item) => item['status'] == 'published' &&
                (item['audience'] == null || item['audience'] == 'all'))
            .toList();
        published.sort((a, b) {
          final at = a['published_at'] is Timestamp
              ? (a['published_at'] as Timestamp).millisecondsSinceEpoch
              : (a['created_at'] is Timestamp
                  ? (a['created_at'] as Timestamp).millisecondsSinceEpoch
                  : 0);
          final bt = b['published_at'] is Timestamp
              ? (b['published_at'] as Timestamp).millisecondsSinceEpoch
              : (b['created_at'] is Timestamp
                  ? (b['created_at'] as Timestamp).millisecondsSinceEpoch
                  : 0);
          return bt.compareTo(at);
        });
        _latestBroadcast = published.isEmpty ? null : published.first;
        notifyListeners();
      },
      onError: (Object error) =>
          debugPrint('[BROADCAST] listener failed: $error'),
    );
  }

  @override
  void dispose() {
    _flagsSub?.cancel();
    _broadcastsSub?.cancel();
    super.dispose();
  }
}
