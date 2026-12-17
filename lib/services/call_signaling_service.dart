import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';

/// Signals travel on TWO routes so a call never depends on one of them:
///   1. Realtime Database  call_signals/{userId}   (fast)
///   2. Firestore user doc fields: incoming_call / call_response / call_end (fallback)
/// Every signal is de-duplicated, so receiving it on both routes only counts once.
class CallSignalingService {
  static DatabaseReference? _userSignalRef;
  static StreamSubscription<DatabaseEvent>? _signalSubscription;
  static StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _docSubscription;
  static final _callStreamController = StreamController<CallSignal>.broadcast();
  static Stream<CallSignal> get onCallSignal => _callStreamController.stream;

  static String? _listeningUserId;
  static final Set<String> _seen = {};

  static const _freshSeconds = 60;

  static bool _fresh(DateTime? t, {int seconds = _freshSeconds}) {
    if (t == null) return true;
    return DateTime.now().difference(t).inSeconds.abs() < seconds;
  }

  static bool _truthy(dynamic v) => v == true || v == 'true';

  /// Emits a signal once. Returns false if it was already handled.
  static void _emit(String key, CallSignal signal) {
    if (_seen.contains(key)) return;
    if (_seen.length > 200) _seen.clear();
    _seen.add(key);
    if (!_callStreamController.isClosed) _callStreamController.add(signal);
  }

  static void startListening(String userId) {
    // Already listening for this user. A different user (account switch) restarts it.
    if (_listeningUserId == userId) return;
    _stopListening();
    _listeningUserId = userId;

    // ── Route 1: Realtime Database ──
    try {
      _userSignalRef = FirebaseDatabase.instance.ref('call_signals/$userId');
      _signalSubscription = _userSignalRef!.onChildAdded.listen((event) {
        final raw = event.snapshot.value;
        if (raw is! Map) return;
        final data = raw;
        final ts = DateTime.tryParse((data['timestamp'] ?? '').toString());
        final callId = data['call_id']?.toString();

        // Old leftovers (user was offline) must not ring or end anything
        if (!_fresh(ts)) {
          event.snapshot.ref.remove();
          return;
        }

        switch (data['type']) {
          case 'incoming_call':
            _emit(
              'incoming:$callId',
              CallSignal(
                type: CallSignalType.incoming,
                callId: callId,
                callerId: data['caller_id']?.toString(),
                callerName: data['caller_name']?.toString(),
                callerAvatar: data['caller_avatar']?.toString(),
                channelName: data['channel_name']?.toString(),
                isVideoCall: _truthy(data['is_video_call']),
                timestamp: ts,
              ),
            );
            break;
          case 'call_answered':
            final accepted = _truthy(data['accepted']);
            _emit(
              'answered:$callId:$accepted',
              CallSignal(
                type: CallSignalType.answered,
                callId: callId,
                accepted: accepted,
                channelName: data['channel_name']?.toString(),
              ),
            );
            break;
          case 'call_ended':
            _emit('ended:$callId', CallSignal(type: CallSignalType.ended, callId: callId));
            break;
        }

        event.snapshot.ref.remove();
      }, onError: (e) => debugPrint('Call RTDB listener error: $e'));
    } catch (e) {
      debugPrint('Call RTDB listen failed: $e');
    }

    // ── Route 2: Firestore user doc (works even when Realtime Database is not) ──
    _docSubscription = FirebaseFirestore.instance
        .collection('users')
        .doc(userId)
        .snapshots()
        .listen((doc) {
      final d = doc.data();
      if (d == null) return;

      DateTime when(dynamic at) => at is Timestamp ? at.toDate() : DateTime.now();

      final call = d['incoming_call'];
      if (call is Map && call['call_id'] != null) {
        final date = when(call['at']);
        if (_fresh(date, seconds: 40)) {
          final callId = call['call_id'].toString();
          _emit(
            'incoming:$callId',
            CallSignal(
              type: CallSignalType.incoming,
              callId: callId,
              callerId: call['caller_id']?.toString(),
              callerName: call['caller_name']?.toString(),
              callerAvatar: call['caller_avatar']?.toString(),
              channelName: call['channel_name']?.toString(),
              isVideoCall: _truthy(call['is_video_call']),
              timestamp: date,
            ),
          );
        }
      }

      final resp = d['call_response'];
      if (resp is Map && resp['call_id'] != null && _fresh(when(resp['at']))) {
        final callId = resp['call_id'].toString();
        final accepted = _truthy(resp['accepted']);
        _emit(
          'answered:$callId:$accepted',
          CallSignal(
            type: CallSignalType.answered,
            callId: callId,
            accepted: accepted,
            channelName: resp['channel_name']?.toString(),
          ),
        );
      }

      final end = d['call_end'];
      if (end is Map && end['call_id'] != null && _fresh(when(end['at']))) {
        final callId = end['call_id'].toString();
        _emit('ended:$callId', CallSignal(type: CallSignalType.ended, callId: callId));
      }
    }, onError: (e) => debugPrint('Call Firestore listener error: $e'));
  }

  static void _stopListening() {
    _signalSubscription?.cancel();
    _docSubscription?.cancel();
    _signalSubscription = null;
    _docSubscription = null;
    _userSignalRef = null;
    _listeningUserId = null;
  }

  /// Realtime Database route only. Throws if it fails (CallNotificationService.sendCallFCM
  /// catches that and returns false).
  static Future<void> sendCallInvitation({
    required String targetUserId,
    required String callId,
    required String callerId,
    required String callerName,
    String? callerAvatar,
    required String channelName,
    required bool isVideoCall,
  }) async {
    final ref = FirebaseDatabase.instance.ref('call_signals/$targetUserId').push();
    await ref.set({
      'type': 'incoming_call',
      'call_id': callId,
      'caller_id': callerId,
      'caller_name': callerName,
      'caller_avatar': callerAvatar,
      'channel_name': channelName,
      'is_video_call': isVideoCall,
      'timestamp': DateTime.now().toIso8601String(),
    });
  }

  static Future<void> answerCall({
    required String callerId,
    required String callId,
    required bool accepted,
    required String channelName,
  }) async {
    var sent = false;

    // Route 1: Realtime Database
    try {
      final ref = FirebaseDatabase.instance.ref('call_signals/$callerId').push();
      await ref.set({
        'type': 'call_answered',
        'call_id': callId,
        'accepted': accepted,
        'channel_name': channelName,
        'timestamp': DateTime.now().toIso8601String(),
      });
      sent = true;
    } catch (e) {
      debugPrint('answerCall RTDB failed: $e');
    }

    // Route 2: Firestore, on the caller's doc
    try {
      await FirebaseFirestore.instance.collection('users').doc(callerId).set({
        'call_response': {
          'call_id': callId,
          'accepted': accepted,
          'channel_name': channelName,
          'at': FieldValue.serverTimestamp(),
        },
      }, SetOptions(merge: true));
      sent = true;
    } catch (e) {
      debugPrint('answerCall Firestore failed: $e');
    }

    // Stop the ringing badge on MY OWN doc (it was wrongly cleared on the caller's doc before,
    // so it stayed for 40s and could pop the incoming screen up again during the call).
    final me = _listeningUserId;
    if (me != null) {
      try {
        await FirebaseFirestore.instance.collection('users').doc(me).set({
          'incoming_call': FieldValue.delete(),
        }, SetOptions(merge: true));
      } catch (_) {}
    }

    if (!sent) throw Exception('Could not send the answer');
  }

  static Future<void> endCall({
    required String targetUserId,
    required String callId,
  }) async {
    var sent = false;

    try {
      final ref = FirebaseDatabase.instance.ref('call_signals/$targetUserId').push();
      await ref.set({
        'type': 'call_ended',
        'call_id': callId,
        'timestamp': DateTime.now().toIso8601String(),
      });
      sent = true;
    } catch (e) {
      debugPrint('endCall RTDB failed: $e');
    }

    // Firestore route + remove the other person's ringing badge (caller cancelled)
    try {
      await FirebaseFirestore.instance.collection('users').doc(targetUserId).set({
        'call_end': {
          'call_id': callId,
          'at': FieldValue.serverTimestamp(),
        },
        'incoming_call': FieldValue.delete(),
      }, SetOptions(merge: true));
      sent = true;
    } catch (e) {
      debugPrint('endCall Firestore failed: $e');
    }

    if (!sent) throw Exception('Could not send the end signal');
  }

  static void dispose() {
    // Subscriptions only. The stream stays open so a later startListening still works.
    _stopListening();
  }
}

enum CallSignalType { incoming, answered, ended }

class CallSignal {
  final CallSignalType type;
  final String? callId;
  final String? callerId;
  final String? callerName;
  final String? callerAvatar;
  final String? channelName;
  final bool? isVideoCall;
  final bool? accepted;
  final DateTime? timestamp;

  CallSignal({
    required this.type,
    this.callId,
    this.callerId,
    this.callerName,
    this.callerAvatar,
    this.channelName,
    this.isVideoCall,
    this.accepted,
    this.timestamp,
  });
}
