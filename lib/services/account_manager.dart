import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

class SavedAccount {
  final String uid;
  final String name;
  final String email;
  final String? photoUrl;
  final bool isPremium;

  const SavedAccount({
    required this.uid,
    required this.name,
    required this.email,
    this.photoUrl,
    this.isPremium = false,
  });

  Map<String, dynamic> toJson() => {
    'uid': uid, 'name': name, 'email': email, 'photoUrl': photoUrl,
    'isPremium': isPremium,
  };

  factory SavedAccount.fromJson(Map<String, dynamic> json) => SavedAccount(
    uid: json['uid'] as String,
    name: (json['name'] as String?) ?? 'Account',
    email: (json['email'] as String?) ?? '',
    photoUrl: json['photoUrl'] as String?,
    isPremium: json['isPremium'] == true,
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

  static Future<bool> upsert(SavedAccount account, {bool? premium}) async {
    final accounts = await load();
    final index = accounts.indexWhere((item) => item.uid == account.uid);
    if (index >= 0) {
      accounts[index] = SavedAccount(
        uid: account.uid,
        name: account.name,
        email: account.email,
        photoUrl: account.photoUrl,
        isPremium: premium ?? accounts[index].isPremium,
      );
    } else {
      // A Premium account on this device unlocks the five-account storage
      // capacity; the newly added account keeps its own entitlement status.
      final hasPremiumAccount = premium == true || accounts.any((item) => item.isPremium);
      final limit = hasPremiumAccount ? premiumAccountLimit : freeAccountLimit;
      if (accounts.length >= limit) return false;
      accounts.add(SavedAccount(
        uid: account.uid,
        name: account.name,
        email: account.email,
        photoUrl: account.photoUrl,
        isPremium: premium == true,
      ));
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
