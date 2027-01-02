import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:in_app_purchase/in_app_purchase.dart';

class PremiumBillingService {
  PremiumBillingService._();

  static const monthlyProductId = 'luma_premium_monthly';
  static const yearlyProductId = 'luma_premium_yearly';
  static const _verifyEndpoint =
      'https://luma-chat-web-git-main-telex5.vercel.app/api/premium/verify';

  static final InAppPurchase _store = InAppPurchase.instance;

  static Stream<List<PurchaseDetails>> get purchaseStream => _store.purchaseStream;

  static Future<List<ProductDetails>> loadProducts() async {
    final readiness = await http.get(Uri.parse(_verifyEndpoint))
        .timeout(const Duration(seconds: 10));
    final readinessBody = jsonDecode(readiness.body);
    if (readiness.statusCode != 200 || readinessBody is! Map ||
        readinessBody['ready'] != true) {
      throw const PremiumBillingException(
        'Premium purchases are temporarily unavailable until Google Play verification is configured.',
      );
    }
    if (!await _store.isAvailable()) {
      throw const PremiumBillingException('Google Play Billing is not available on this device.');
    }
    final response = await _store.queryProductDetails({
      monthlyProductId,
      yearlyProductId,
    });
    if (response.error != null) {
      throw PremiumBillingException(response.error!.message);
    }
    if (response.productDetails.isEmpty) {
      throw const PremiumBillingException(
        'Premium products are not configured in Google Play Console yet.',
      );
    }
    return response.productDetails;
  }

  static Future<void> buy(ProductDetails product) async {
    final started = await _store.buyNonConsumable(
      purchaseParam: PurchaseParam(productDetails: product),
    );
    if (!started) {
      throw const PremiumBillingException('Google Play could not start this purchase.');
    }
  }

  static Future<void> restore() => _store.restorePurchases();

  static Future<bool> verify(PurchaseDetails purchase, {String? expectedUid}) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || (expectedUid != null && user.uid != expectedUid)) {
      throw const PremiumBillingException('Sign in to this account before verifying Premium.');
    }
    final purchaseToken = purchase.verificationData.serverVerificationData;
    if (purchaseToken.isEmpty) {
      throw const PremiumBillingException('Google Play did not provide a purchase token.');
    }
    final idToken = await user.getIdToken();
    if (idToken == null || idToken.isEmpty) {
      throw const PremiumBillingException('Your Luma session has expired. Sign in again.');
    }
    final response = await http.post(
      Uri.parse(_verifyEndpoint),
      headers: {
        'Authorization': 'Bearer $idToken',
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'productId': purchase.productID,
        'purchaseToken': purchaseToken,
      }),
    ).timeout(const Duration(seconds: 20));

    final decoded = jsonDecode(response.body);
    final payload = decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
    if (response.statusCode < 200 || response.statusCode >= 300 ||
        payload['verified'] != true) {
      throw PremiumBillingException(
        (payload['error'] ?? 'Google Play could not verify your subscription.').toString(),
      );
    }
    await user.getIdToken(true);
    return true;
  }

  static Future<void> complete(PurchaseDetails purchase) async {
    if (purchase.pendingCompletePurchase) {
      await _store.completePurchase(purchase);
    }
  }
}

class PremiumBillingException implements Exception {
  final String message;
  const PremiumBillingException(this.message);
  @override
  String toString() => message;
}
