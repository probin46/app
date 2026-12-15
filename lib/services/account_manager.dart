import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

/// Put this file at lib/services/account_manager.dart

class SavedAccount {
  final String uid;
  final String name;
  final String email;
  final String? photoUrl;

  const SavedAccount({
    required this.uid,
    required this.name,
    required this.email,
    this.photoUrl,
  });

  Map<String, dynamic> toJson() => {
        'uid': uid,
        'name': name,
        'email': email,
        'photoUrl': photoUrl,
      };

  factory SavedAccount.fromJson(Map<String, dynamic> j) => SavedAccount(
        uid: j['uid'] as String,
        name: (j['name'] as String?) ?? 'Account',
        email: (j['email'] as String?) ?? '',
        photoUrl: j['photoUrl'] as String?,
      );
}

class AccountManager {
  static const int maxAccounts = 2;
  static const String _key = 'saved_accounts';

  static Future<List<SavedAccount>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .map((e) => SavedAccount.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Adds or updates an account. Returns false if it would exceed the limit.
  static Future<bool> upsert(SavedAccount acc) async {
    final list = await load();
    final i = list.indexWhere((a) => a.uid == acc.uid);
    if (i >= 0) {
      list[i] = acc;
    } else {
      if (list.length >= maxAccounts) return false;
      list.add(acc);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _key, jsonEncode(list.map((a) => a.toJson()).toList()));
    return true;
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }
}
