import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../services/cloudinary_service.dart';

class StatusUploadException implements Exception {
  StatusUploadException(this.message);
  final String message;
  @override
  String toString() => message;
}

class _UploadFailure implements Exception {
  _UploadFailure(this.message);
  final String message;
}

class StatusService {
  static final FirebaseFirestore _db = FirebaseFirestore.instance;
  static const String _statuses = 'statuses';
  // The single first-party Luma account. Its public statuses are visible to every user.
  static const String officialAccountId = 'nCG15DmSpYaYmmZa4l8oIuAcoJC3';
  static const Duration _lifetime = Duration(hours: 24);

  // Copy these from cloudinary_service.dart. The preset must be UNSIGNED.
  static const String _cloudName = 'cgh0kgpb';
  static const String _uploadPreset = 'lumachat';

  // ── Upload (image, video or audio) ────────────────────────────────────────

  static Future<Map<String, String>> uploadStatusMedia(
      File file, String userId, String type) async {
    if (_cloudName.startsWith('YOUR_') || _uploadPreset.startsWith('YOUR_')) {
      throw StatusUploadException(
          'Set _cloudName and _uploadPreset in status_service.dart');
    }
    final resourceType = type == 'image' ? 'image' : 'video';

    Future<Map<String, String>> send(bool withFolder) async {
      final req = http.MultipartRequest(
        'POST',
        Uri.parse(
            'https://api.cloudinary.com/v1_1/$_cloudName/$resourceType/upload'),
      )..fields['upload_preset'] = _uploadPreset;
      if (withFolder) req.fields['folder'] = 'statuses/$userId';
      req.files.add(await http.MultipartFile.fromPath('file', file.path));

      final streamed = await req.send();
      final body = jsonDecode(await streamed.stream.bytesToString())
          as Map<String, dynamic>;

      if (streamed.statusCode != 200) {
        final msg = ((body['error'] as Map?)?['message'] ??
                'HTTP ${streamed.statusCode}')
            .toString();
        throw _UploadFailure(msg);
      }
      final url = body['secure_url'] as String?;
      final pid = body['public_id'] as String?;
      if (url == null || pid == null) {
        throw _UploadFailure('Cloudinary returned no URL');
      }
      return {'url': url, 'public_id': pid};
    }

    try {
      try {
        return await send(true);
      } on _UploadFailure catch (e) {
        if (e.message.toLowerCase().contains('folder')) {
          return await send(false);
        }
        rethrow;
      }
    } on _UploadFailure catch (e) {
      throw StatusUploadException('Upload failed: ${e.message}');
    } catch (e) {
      throw StatusUploadException('Upload failed: $e');
    }
  }

  // ── Create ────────────────────────────────────────────────────────────────

  static Future<String> createStatus({
    required String userId,
    required String type,
    String? mediaUrl,
    String? cloudinaryPublicId,
    String caption = '',
    List<int>? bgColors,
    int fontStyle = 0,
    List<Map<String, dynamic>> overlays = const [],
    String? musicUrl,
    String? musicTitle,
    String? musicPublicId,
    required String audience,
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
      'overlays': overlays,
      'music_url': musicUrl,
      'music_title': musicTitle,
      'music_public_id': musicPublicId,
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

  static String _ownerOf(Map<String, dynamic> d) =>
      (d['user_id'] ?? d['uid'] ?? d['owner_id'] ?? d['author_id'] ?? d['sender_id'])
          ?.toString() ??
      '';

  /// People whose statuses I can see: saved contacts + everyone I have a chat with.
  static Future<Set<String>> _knownPeople(String userId) async {
    final ids = <String>{};
    try {
      final contactsSnap =
          await _db.collection('users').doc(userId).collection('contacts').get();
      for (final doc in contactsSnap.docs) {
        final data = doc.data();
        var cid = (data['contact_user_id'] ?? data['uid'] ?? data['user_id'])?.toString();
        final phone = (data['phone_number'] ?? data['phone'])?.toString();
        if ((cid == null || cid.isEmpty) && phone != null && phone.isNotEmpty) {
          for (final field in ['phone', 'phone_number']) {
            try {
              final match = await _db.collection('users').where(field, isEqualTo: phone).limit(1).get();
              if (match.docs.isNotEmpty) { cid = match.docs.first.id; break; }
            } catch (_) {}
          }
        }
        if ((cid == null || cid.isEmpty) && !doc.id.startsWith('phone_')) {
          try {
            if ((await _db.collection('users').doc(doc.id).get()).exists) cid = doc.id;
          } catch (_) {}
        }
        if (cid != null && cid.isNotEmpty && cid != userId) ids.add(cid);
      }
    } catch (e) {
      debugPrint('[STATUS] contacts read failed: $e');
    }
    try {
      final chats = await _db
          .collection('chats')
          .where('participants', arrayContains: userId)
          .limit(300)
          .get();
      for (final c in chats.docs) {
        final data = c.data();
        final t = (data['type'] ?? 'direct').toString();
        if (t == 'group' || t == 'channel') continue;
        final p = data['participants'];
        if (p is List) {
          for (final x in p) {
            ids.add(x.toString());
          }
        }
      }
    } catch (e) {
      debugPrint('[STATUS] chats read failed: $e');
    }
    ids.remove(userId);
    return ids;
  }

  /// Same query the main screen uses for the rings (single field, no composite
  /// index needed), then filtered on the phone.
  static Future<List<Map<String, dynamic>>> getContactStatuses(
      String userId) async {
    final known = await _knownPeople(userId);
    // Luma Official is globally visible, even when it is not a saved contact.
    known.add(officialAccountId);
    if (known.isEmpty) return [];

    final nowDt = DateTime.now();
    final cutoff = Timestamp.fromDate(nowDt.subtract(_lifetime));
    final snap = await _db
        .collection(_statuses)
        .where('created_at', isGreaterThan: cutoff)
        .orderBy('created_at', descending: true)
        .limit(400)
        .get();

    final raw = <Map<String, dynamic>>[];
    for (final doc in snap.docs) {
      final data = doc.data();
      final owner = _ownerOf(data);
      if (owner.isEmpty || owner == userId || !known.contains(owner)) continue;
      final exp = data['expires_at'];
      if (exp is Timestamp && exp.toDate().isBefore(nowDt)) continue;
      raw.add(<String, dynamic>{'id': doc.id, ...data, 'user_id': owner});
    }

    final visible = raw.where((s) => _canView(s, userId)).toList();
    return _attachOwners(visible, userId);
  }

  /// Live signal for the Status screen: fires whenever any status changes.
  static Stream<QuerySnapshot<Map<String, dynamic>>> watchRecent() {
    final cutoff = Timestamp.fromDate(DateTime.now().subtract(_lifetime));
    return _db
        .collection(_statuses)
        .where('created_at', isGreaterThan: cutoff)
        .orderBy('created_at', descending: true)
        .limit(400)
        .snapshots();
  }

  // NEW: Fetch contacts for the Privacy Sheet
  static Future<List<Map<String, dynamic>>> getMyContacts(String userId) async {
    final snap = await _db
        .collection('users')
        .doc(userId)
        .collection('contacts')
        .get();
        
    final List<Map<String, dynamic>> contacts = [];
    for (final doc in snap.docs) {
      final data = doc.data();
      var cid = (data['contact_user_id'] ?? data['uid'] ?? data['user_id'])?.toString();
      final phone = (data['phone_number'] ?? data['phone'])?.toString();
      if ((cid == null || cid.isEmpty) && phone != null && phone.isNotEmpty) {
        for (final field in ['phone', 'phone_number']) {
          try {
            final match = await _db.collection('users').where(field, isEqualTo: phone).limit(1).get();
            if (match.docs.isNotEmpty) { cid = match.docs.first.id; break; }
          } catch (_) {}
        }
      }
      if ((cid == null || cid.isEmpty) && !doc.id.startsWith('phone_')) {
        try {
          if ((await _db.collection('users').doc(doc.id).get()).exists) cid = doc.id;
        } catch (_) {}
      }
      if (cid != null && cid.isNotEmpty && cid != userId) {
        var name = (data['display_name'] ?? data['name'] ?? data['username'] ?? '').toString();
        var avatar = (data['avatar_url'] ?? data['photo_url'])?.toString();
        if (name.isEmpty || name == 'Unknown') {
          try {
            final user = await _db.collection('users').doc(cid).get();
            name = (user.data()?['display_name'] ?? user.data()?['username'] ?? 'Contact').toString();
            avatar ??= user.data()?['avatar_url']?.toString();
          } catch (_) {}
        }
        contacts.add({'id': cid, 'name': name.isEmpty ? 'Contact' : name, 'avatar': avatar});
      }
    }
    return contacts;
  }

  static Future<List<Map<String, dynamic>>> getMyStatuses(String userId) async {
    final nowDt = DateTime.now();
    final snap = await _db
        .collection(_statuses)
        .where('user_id', isEqualTo: userId)
        .get();
    final list = <Map<String, dynamic>>[];
    for (final d in snap.docs) {
      final data = d.data();
      final exp = data['expires_at'];
      if (exp is Timestamp && exp.toDate().isBefore(nowDt)) continue;
      list.add(<String, dynamic>{'id': d.id, ...data});
    }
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
        return true;
    }
  }

  static Future<List<Map<String, dynamic>>> _attachOwners(
      List<Map<String, dynamic>> list, String viewerId) async {
    final ownerIds = list.map((s) => s['user_id'] as String).toSet().toList();
    final owners = <String, Map<String, dynamic>>{};
    for (var i = 0; i < ownerIds.length; i += 10) {
      final batch = ownerIds.sublist(i, math.min(i + 10, ownerIds.length));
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
          'username': s['user_id'] == officialAccountId
              ? 'Luma Official'
              : (o['display_name'] ?? o['username'] ?? 'Unknown'),
          'avatar_url': o['avatar_url'],
          'email': o['email'],
          'is_verified': o['is_verified'] == true,
          'verified_badge_style': o['verified_badge_style'],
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

  // ── Views, likes, replies ─────────────────────────────────────────────────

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
      final batch = ids.sublist(i, math.min(i + 10, ids.length));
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
        'username': u['display_name'] ?? u['username'] ?? 'Unknown',
        'avatar_url': u['avatar_url'],
        'viewed_at': d.data()['viewed_at'],
      };
    }).toList();
  }

  static Future<bool> replyToStatus(String statusId, String userId, String text) async {
    try {
      final statusSnap = await _db.collection(_statuses).doc(statusId).get();
      if (!statusSnap.exists) return false;
      final status = statusSnap.data()!;
      final owner = (status['user_id'] ?? status['uid'] ?? status['owner_id'] ?? '').toString();
      if (owner.isEmpty || owner == userId || owner == officialAccountId) return false;
      final chats = await _db.collection('chats').where('participants', arrayContains: userId).limit(300).get();
      String? chatId;
      for (final chat in chats.docs) {
        final data = chat.data();
        final participants = (data['participants'] as List?)?.map((e) => e.toString()).toList() ?? [];
        final kind = (data['type'] ?? 'direct').toString();
        if (kind != 'group' && kind != 'channel' && participants.length == 2 && participants.contains(owner)) { chatId = chat.id; break; }
      }
      final chatRef = chatId == null ? _db.collection('chats').doc() : _db.collection('chats').doc(chatId);
      final messageRef = chatRef.collection('messages').doc();
      final preview = (status['caption'] ?? (status['type'] == 'text' ? status['text'] : 'Status update')).toString();
      final batch = _db.batch();
      if (chatId == null) {
        batch.set(chatRef, {'participants': [userId, owner], 'type': 'direct', 'created_at': FieldValue.serverTimestamp(),
          'last_message': 'Replied to your status', 'last_message_at': FieldValue.serverTimestamp(), 'last_message_sender_id': userId});
      } else {
        batch.update(chatRef, {'last_message': 'Replied to your status: $preview',
          'last_message_at': FieldValue.serverTimestamp(), 'last_message_sender_id': userId});
      }
      batch.set(messageRef, {'id': messageRef.id, 'sender_id': userId, 'text': text, 'type': 'text', 'media_type': 'text',
        'status_reply_to': statusId, 'status_reply_owner_id': owner, 'status_reply_media_url': status['media_url'],
        'status_reply_media_type': status['type'], 'status_reply_caption': preview, 'reply_to_content': 'Status: $preview',
        'created_at': FieldValue.serverTimestamp(), 'timestamp': FieldValue.serverTimestamp(), 'is_read': false, 'read_by': [userId]});
      await batch.commit();
      return true;
    } catch (e) { debugPrint('[STATUS] reply failed: $e'); return false; }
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
          .set({
            'contact_user_id': contactUserId,
            'saved_at': Timestamp.now()
          }, SetOptions(merge: true));
      return true;
    } catch (e) {
      debugPrint('[STATUS] saveContact failed: $e');
      return false;
    }
  }

  // ── Cleanup ───────────────────────────────────────────────────────────────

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
        final musicId = data['music_public_id'] as String?;
        if (publicId != null && publicId.isNotEmpty) {
          await CloudinaryService.deleteByPublicId(publicId);
        } else if (mediaUrl != null && mediaUrl.isNotEmpty) {
          await CloudinaryService.deleteFile(mediaUrl);
        }
        if (musicId != null && musicId.isNotEmpty) {
          await CloudinaryService.deleteByPublicId(musicId);
        }
        await doc.reference.delete();
      }
    } catch (e) {
      debugPrint('[STATUS] cleanup failed: $e');
    }
  }
}
