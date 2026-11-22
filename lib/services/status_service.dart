import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../services/cloudinary_service.dart';

class StatusService {
  static final FirebaseFirestore _db = FirebaseFirestore.instance;
  static const String _statuses = 'statuses';
  static const Duration _lifetime = Duration(hours: 24);

  // Fill these from cloudinary_service.dart.
  // The upload preset must be UNSIGNED.
  static const String _cloudName = 'YOUR_CLOUD_NAME';
  static const String _uploadPreset = 'YOUR_UNSIGNED_PRESET';

  // ── Media upload (Cloudinary REST, returns the public_id cleanup needs) ───

  /// Returns {'url': ..., 'public_id': ...} or null on failure.
  static Future<Map<String, String>?> uploadStatusMedia(
      File file, String userId, String type) async {
    try {
      final resourceType = type == 'video' ? 'video' : 'image';
      final uri = Uri.parse(
          'https://api.cloudinary.com/v1_1/$_cloudName/$resourceType/upload');

      final request = http.MultipartRequest('POST', uri)
        ..fields['upload_preset'] = _uploadPreset
        ..fields['folder'] = 'statuses/$userId'
        ..files.add(await http.MultipartFile.fromPath('file', file.path));

      final streamed = await request.send();
      final raw = await streamed.stream.bytesToString();
      final body = jsonDecode(raw) as Map<String, dynamic>;

      if (streamed.statusCode != 200) {
        debugPrint('[STATUS] cloudinary ${streamed.statusCode}: $body');
        return null;
      }

      final url = body['secure_url'] as String?;
      final publicId = body['public_id'] as String?;
      if (url == null || publicId == null) return null;
      return {'url': url, 'public_id': publicId};
    } catch (e) {
      debugPrint('[STATUS] upload failed: $e');
      return null;
    }
  }

  // ── Create ────────────────────────────────────────────────────────────────

  /// Single write path for every status type. Throws on failure so the
  /// caller can show the real reason.
  static Future<String> createStatus({
    required String userId,
    required String type, // image | video | text
    String? mediaUrl,
    String? cloudinaryPublicId,
    String caption = '',
    List<int>? bgColors,
    int fontStyle = 0,
    required String audience, // contacts | exclude | only
    List<String> audienceIds = const [],
  }) async {
    final now = DateTime.now();
    final ref = await _db.collection(_statuses).add({
      'user_id': userId,
      'type': type,
      'media_url': mediaUrl,
      'cloudinary_public_id': cloudinaryPublicId,
      'caption': caption,
      'bg_colors': bgColors,
      'font_style': fontStyle,
      'gradient_index': 0,
      'created_at': Timestamp.fromDate(now),
      'expires_at': Timestamp.fromDate(now.add(_lifetime)),
      'view_count': 0,
      'likes': <String>[],
      'viewed_by': <String>[],
      'audience': audience,
      'audience_ids': audienceIds,
    });
    return ref.id;
  }

  // ── Read ──────────────────────────────────────────────────────────────────

  /// Active statuses from the user's contacts that this user may see.
  static Future<List<Map<String, dynamic>>> getContactStatuses(
      String userId) async {
    final contacts = await _db
        .collection('users')
        .doc(userId)
        .collection('contacts')
        .get();
    final ids = contacts.docs.map((d) => d.id).toList();
    if (ids.isEmpty) return [];

    final now = Timestamp.fromDate(DateTime.now());
    final raw = <Map<String, dynamic>>[];

    // whereIn accepts at most 10 values on older SDKs.
    for (var i = 0; i < ids.length; i += 10) {
      final batch = ids.sublist(i, _end(i, ids.length));
      final snap = await _db
          .collection(_statuses)
          .where('user_id', whereIn: batch)
          .where('expires_at', isGreaterThan: now)
          .get();
      raw.addAll(snap.docs.map((d) => {'id': d.id, ...d.data()}));
    }

    final visible = raw.where((s) => _canView(s, userId)).toList();
    return _attachOwners(visible, userId);
  }

  /// My own active statuses, newest first.
  static Future<List<Map<String, dynamic>>> getMyStatuses(String userId) async {
    final now = Timestamp.fromDate(DateTime.now());
    final snap = await _db
        .collection(_statuses)
        .where('user_id', isEqualTo: userId)
        .where('expires_at', isGreaterThan: now)
        .get();
    final list =
        snap.docs.map((d) => <String, dynamic>{'id': d.id, ...d.data()}).toList();
    list.sort(_newestFirst);
    return list;
  }

  static bool _canView(Map<String, dynamic> s, String viewerId) {
    final ids = List<String>.from(s['audience_ids'] ?? const []);
    switch (s['audience']) {
      case 'exclude':
        return !ids.contains(viewerId);
      case 'only':
        return ids.contains(viewerId);
      default:
        // 'contacts' is already limited by the contacts query.
        return true;
    }
  }

  /// Attaches owner username and avatar using batched user lookups.
  static Future<List<Map<String, dynamic>>> _attachOwners(
      List<Map<String, dynamic>> list, String viewerId) async {
    final ownerIds = list.map((s) => s['user_id'] as String).toSet().toList();
    final owners = <String, Map<String, dynamic>>{};

    for (var i = 0; i < ownerIds.length; i += 10) {
      final batch = ownerIds.sublist(i, _end(i, ownerIds.length));
      final snap = await _db
          .collection('users')
          .where(FieldPath.documentId, whereIn: batch)
          .get();
      for (final d in snap.docs) {
        owners[d.id] = d.data();
      }
    }

    final out = list.map((s) {
      final o = owners[s['user_id']] ?? const <String, dynamic>{};
      return <String, dynamic>{
        ...s,
        'is_mine': s['user_id'] == viewerId,
        'likes': s['likes'] ?? <String>[],
        'users': {
          'username': o['username'] ?? 'Unknown',
          'avatar_url': o['avatar_url'],
        },
      };
    }).toList();

    out.sort(_newestFirst);
    return out;
  }

  static int _newestFirst(Map<String, dynamic> a, Map<String, dynamic> b) {
    final at = a['created_at'] is Timestamp
        ? (a['created_at'] as Timestamp).toDate()
        : DateTime.now();
    final bt = b['created_at'] is Timestamp
        ? (b['created_at'] as Timestamp).toDate()
        : DateTime.now();
    return bt.compareTo(at);
  }

  static int _end(int start, int length) => math.min(start + 10, length);

  // ── Views, likes, replies ─────────────────────────────────────────────────

  /// Records a view once. Writes the viewer to `views/{uid}` for the viewer
  /// list and to `viewed_by` so the UI can draw seen rings.
  static Future<void> markAsViewed(String statusId, String userId) async {
    try {
      final statusRef = _db.collection(_statuses).doc(statusId);
      final viewRef = statusRef.collection('views').doc(userId);
      if ((await viewRef.get()).exists) return;

      final batch = _db.batch();
      batch.set(viewRef, {'viewed_at': Timestamp.now()});
      batch.update(statusRef, {
        'view_count': FieldValue.increment(1),
        'viewed_by': FieldValue.arrayUnion([userId]),
      });
      await batch.commit();
    } catch (e) {
      debugPrint('[STATUS] markAsViewed failed: $e');
    }
  }

  static Future<void> toggleLike(String statusId, String userId) async {
    final ref = _db.collection(_statuses).doc(statusId);
    await _db.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return;
      final likes = List<String>.from(snap.data()?['likes'] ?? const []);
      if (likes.contains(userId)) {
        likes.remove(userId);
      } else {
        likes.add(userId);
      }
      tx.update(ref, {'likes': likes});
    });
  }

  static Future<List<Map<String, dynamic>>> getViews(String statusId) async {
    final snap = await _db
        .collection(_statuses)
        .doc(statusId)
        .collection('views')
        .orderBy('viewed_at', descending: true)
        .get();
    if (snap.docs.isEmpty) return [];

    final ids = snap.docs.map((d) => d.id).toList();
    final users = <String, Map<String, dynamic>>{};
    for (var i = 0; i < ids.length; i += 10) {
      final batch = ids.sublist(i, _end(i, ids.length));
      final u = await _db
          .collection('users')
          .where(FieldPath.documentId, whereIn: batch)
          .get();
      for (final d in u.docs) {
        users[d.id] = d.data();
      }
    }

    return snap.docs.map((d) {
      final u = users[d.id] ?? const <String, dynamic>{};
      return <String, dynamic>{
        'user_id': d.id,
        'username': u['username'] ?? 'Unknown',
        'avatar_url': u['avatar_url'],
        'viewed_at': d.data()['viewed_at'],
      };
    }).toList();
  }

  /// Sends a reply as a direct message. Match the collection and fields to
  /// what your chat screens read.
  static Future<bool> replyToStatus(
      String statusId, String userId, String text) async {
    try {
      final status = await _db.collection(_statuses).doc(statusId).get();
      if (!status.exists) return false;
      await _db.collection('messages').add({
        'sender_id': userId,
        'recipient_id': status.data()!['user_id'],
        'text': text,
        'status_reply_to': statusId,
        'created_at': Timestamp.now(),
        'read': false,
      });
      return true;
    } catch (e) {
      debugPrint('[STATUS] reply failed: $e');
      return false;
    }
  }

  // ── Contacts ──────────────────────────────────────────────────────────────

  static Future<bool> isContact(String currentUserId, String contactUserId) async {
    final doc = await _db
        .collection('users')
        .doc(currentUserId)
        .collection('contacts')
        .doc(contactUserId)
        .get();
    return doc.exists;
  }

  static Future<bool> saveContact(String currentUserId, String contactUserId) async {
    try {
      await _db
          .collection('users')
          .doc(currentUserId)
          .collection('contacts')
          .doc(contactUserId)
          .set({'saved_at': Timestamp.now()});
      return true;
    } catch (e) {
      debugPrint('[STATUS] saveContact failed: $e');
      return false;
    }
  }

  // ── Cleanup ───────────────────────────────────────────────────────────────

  /// Deletes expired statuses and their Cloudinary media.
  /// Run this from a Cloud Function if CloudinaryService needs the API secret.
  static Future<void> deleteExpiredStatuses() async {
    try {
      final snap = await _db
          .collection(_statuses)
          .where('expires_at', isLessThan: Timestamp.now())
          .limit(100)
          .get();

      for (final doc in snap.docs) {
        final data = doc.data();
        final publicId = data['cloudinary_public_id'] as String?;
        final mediaUrl = data['media_url'] as String?;
        if (publicId != null && publicId.isNotEmpty) {
          await CloudinaryService.deleteByPublicId(publicId);
        } else if (mediaUrl != null && mediaUrl.isNotEmpty) {
          await CloudinaryService.deleteFile(mediaUrl);
        }
        await doc.reference.delete();
      }
    } catch (e) {
      debugPrint('[STATUS] cleanup failed: $e');
    }
  }
}
