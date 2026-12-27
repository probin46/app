import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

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
    'uid': uid, 'name': name, 'email': email, 'photoUrl': photoUrl,
  };

  factory SavedAccount.fromJson(Map<String, dynamic> json) => SavedAccount(
    uid: json['uid'] as String,
    name: (json['name'] as String?) ?? 'Account',
    email: (json['email'] as String?) ?? '',
    photoUrl: json['photoUrl'] as String?,
  );
}

class AccountManager {
  AccountManager._();
  static const int premiumAccountLimit = 5;
  static const int maxAccounts = premiumAccountLimit;
  static const int freeAccountLimit = 1;
  static const String _key = 'saved_accounts';

  static Future<List<SavedAccount>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return [];
    try {
      final values = jsonDecode(raw) as List;
      return values.map((value) =>
        SavedAccount.fromJson(Map<String, dynamic>.from(value))).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<bool> upsert(SavedAccount account, {bool premium = false}) async {
    final accounts = await load();
    final index = accounts.indexWhere((item) => item.uid == account.uid);
    if (index >= 0) {
      accounts[index] = account;
    } else {
      final limit = premium ? premiumAccountLimit : freeAccountLimit;
      if (accounts.length >= limit) return false;
      accounts.add(account);
    }
    final prefs = await SharedPreferences.getInstance();
    return prefs.setString(_key, jsonEncode(accounts.map((item) => item.toJson()).toList()));
  }

  static Future<void> remove(String uid) async {
    final accounts = await load();
    accounts.removeWhere((item) => item.uid == uid);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(accounts.map((item) => item.toJson()).toList()));
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }
}
