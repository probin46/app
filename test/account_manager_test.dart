import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:app/services/account_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('free account can save only one account', () async {
    expect(await AccountManager.upsert(
      const SavedAccount(uid: 'free-1', name: 'Free', email: 'free@example.com'),
    ), isTrue);
    expect(await AccountManager.upsert(
      const SavedAccount(uid: 'free-2', name: 'Second', email: 'second@example.com'),
    ), isFalse);
    expect((await AccountManager.load()).map((a) => a.uid), ['free-1']);
  });

  test('saved Premium account keeps five-account capacity after switching', () async {
    expect(await AccountManager.upsert(
      const SavedAccount(uid: 'premium-1', name: 'Premium', email: 'premium@example.com'),
      premium: true,
    ), isTrue);

    for (var i = 2; i <= 5; i++) {
      expect(await AccountManager.upsert(
        SavedAccount(uid: 'account-$i', name: 'Account $i', email: 'account$i@example.com'),
        premium: false,
      ), isTrue);
    }

    expect(await AccountManager.upsert(
      const SavedAccount(uid: 'account-6', name: 'Six', email: 'six@example.com'),
      premium: false,
    ), isFalse);

    final accounts = await AccountManager.load();
    expect(accounts, hasLength(5));
    expect(accounts.first.isPremium, isTrue);
    expect(accounts.skip(1).every((a) => !a.isPremium), isTrue);
  });

  test('updating a saved account without entitlement data preserves Premium', () async {
    await AccountManager.upsert(
      const SavedAccount(uid: 'premium-1', name: 'Premium', email: 'premium@example.com'),
      premium: true,
    );
    await AccountManager.upsert(
      const SavedAccount(uid: 'premium-1', name: 'Updated Premium', email: 'premium@example.com'),
    );

    final accounts = await AccountManager.load();
    expect(accounts.single.name, 'Updated Premium');
    expect(accounts.single.isPremium, isTrue);
  });

  test('saved profile fields survive account switch restoration', () async {
    await AccountManager.upsert(
      const SavedAccount(
        uid: 'profile-1',
        name: 'Luma User',
        email: 'user@example.com',
        phone: '+97400000000',
        username: 'lumauser',
        bio: 'Hello',
      ),
    );

    final saved = (await AccountManager.load()).single;
    expect(saved.phone, '+97400000000');
    expect(saved.username, 'lumauser');
    expect(saved.bio, 'Hello');
  });
}
