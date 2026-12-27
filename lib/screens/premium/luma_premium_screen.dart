import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../services/premium_access.dart';
import '../../services/premium_billing_service.dart';
import '../../providers/auth_provider.dart' show LumaAuthProvider;

class LumaPremiumScreen extends StatefulWidget {
  const LumaPremiumScreen({super.key});

  @override
  State<LumaPremiumScreen> createState() => _LumaPremiumScreenState();
}

class _LumaPremiumScreenState extends State<LumaPremiumScreen> {
  bool _isPremium = false;
  bool _isLoading = true;
  int _selectedPlanIndex = 0; // 0 = Monthly, 1 = Yearly
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _premiumSubscription;
  StreamSubscription<List<PurchaseDetails>>? _purchaseSubscription;
  List<ProductDetails> _products = [];
  String? _billingError;
  bool _billingLoading = true;

  @override
  void initState() {
    super.initState();
    _checkPremiumStatus();
    _purchaseSubscription = PremiumBillingService.purchaseStream.listen(
      _handlePurchaseUpdates,
      onError: (Object error) {
        if (mounted) setState(() => _billingError = error.toString());
      },
    );
    _loadBillingProducts();
  }

  void _checkPremiumStatus() {
    final auth = Provider.of<LumaAuthProvider>(context, listen: false);
    final uid = auth.user?.uid;
    if (uid == null || uid.isEmpty) {
      _isLoading = false;
      return;
    }
    _premiumSubscription = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .snapshots()
        .listen((doc) {
      if (!mounted) return;
      _refreshPremiumStatus(doc.data());
    }, onError: (error) {
      debugPrint('Premium status load failed: $error');
      if (mounted) setState(() => _isLoading = false);
    });
  }

  Future<void> _refreshPremiumStatus(Map<String, dynamic>? data) async {
    // Never trust a client-editable Firestore flag or a mock account for Premium.
    // The entitlement must also be present in a server-issued Firebase claim.
    final verified = await hasVerifiedPremiumForCurrentUser(data);
    if (!mounted) return;
    setState(() {
      _isPremium = verified;
      _isLoading = false;
    });
  }

  @override
  void dispose() {
    _premiumSubscription?.cancel();
    _purchaseSubscription?.cancel();
    super.dispose();
  }

  Future<void> _loadBillingProducts() async {
    try {
      final products = await PremiumBillingService.loadProducts();
      if (!mounted) return;
      setState(() {
        _products = products;
        _billingLoading = false;
        _billingError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _billingLoading = false;
        _billingError = error.toString();
      });
    }
  }

  Future<void> _handlePurchaseUpdates(List<PurchaseDetails> purchases) async {
    for (final purchase in purchases) {
      if (purchase.status == PurchaseStatus.purchased ||
          purchase.status == PurchaseStatus.restored) {
        try {
          await PremiumBillingService.verify(purchase);
          await PremiumBillingService.complete(purchase);
          if (mounted) {
            setState(() {
              _isPremium = true;
              _billingError = null;
            });
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Luma Premium verified and activated.')),
            );
          }
        } catch (error) {
          if (mounted) setState(() => _billingError = error.toString());
        }
      } else if (purchase.status == PurchaseStatus.error) {
        await PremiumBillingService.complete(purchase);
        if (mounted) setState(() => _billingError = purchase.error?.message ?? 'Purchase failed.');
      } else if (purchase.status == PurchaseStatus.canceled) {
        await PremiumBillingService.complete(purchase);
      }
    }
  }

  String _productPrice(String productId, String fallback) {
    for (final product in _products) {
      if (product.id == productId) return product.price;
    }
    return fallback;
  }

  Future<void> _restorePurchases() async {
    try {
      await PremiumBillingService.restore();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Checking your Google Play purchases…')),
        );
      }
    } catch (error) {
      if (mounted) setState(() => _billingError = error.toString());
    }
  }

  Future<void> _manageSubscription() async {
    final uri = Uri.parse(
      'https://play.google.com/store/account/subscriptions?package=com.lumachat.app',
    );
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final monthlyPrice = _productPrice(PremiumBillingService.monthlyProductId, '\$2.00');
    final yearlyPrice = _productPrice(PremiumBillingService.yearlyProductId, '\$20.00');

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        title: const Text('Luma Premium'),
        backgroundColor: theme.scaffoldBackgroundColor,
        elevation: 0,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 🌟 PREMIUM HEADER
                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: isDark 
                            ? [const Color(0xFF2B2B2B), const Color(0xFF1A1A1A)]
                            : [const Color(0xFFF7F7F7), const Color(0xFFEAEAEA)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: const Color(0xFFD4A73A), width: 2), // Gold border
                    ),
                    child: Column(
                      children: [
                        const Icon(Icons.stars, color: Color(0xFFD4A73A), size: 64),
                        const SizedBox(height: 16),
                        Text(
                          _isPremium ? 'You are Premium!' : 'Unlock Luma Premium',
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          _isPremium
                              ? 'Thank you for supporting Luma Chat.'
                              : 'Get exclusive features, AI tools, and higher limits.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: theme.colorScheme.onSurface.withOpacity(0.6),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 32),

                  // 🚀 BENEFITS LIST (GROUPED)
                  _buildCategoryTitle(theme, 'Customization & Identity'),
                  _buildBenefitRow(Icons.badge, 'Golden Premium Badge', 'Stand out in chats with a golden star.'),
                  _buildBenefitRow(Icons.phonelink_setup, 'Custom App Icons', 'Change the Luma Chat logo on your home screen.'),
                  _buildBenefitRow(Icons.gif_box, 'Animated Profile Picture', 'Make your avatar a GIF instead of a static image.'),
                  _buildBenefitRow(Icons.palette, 'Premium Themes', 'Exclusive chat backgrounds, bubble colors, and fonts.'),

                  _buildCategoryTitle(theme, 'Speed & Limits'),
                  _buildBenefitRow(Icons.cloud_upload, '2GB File Uploads', 'The app allows up to 2GB; the storage provider account must also support files of this size.'),
                  _buildBenefitRow(Icons.speed, 'Faster Downloads (coming soon)', 'Download acceleration is not active yet; actual speed also depends on your network and storage provider.'),
                  _buildBenefitRow(Icons.video_settings, '4K Video Quality', 'Original video quality is preserved when the source and storage provider support 4K.'),

                  _buildCategoryTitle(theme, 'AI & Smart Tools'),
                  _buildBenefitRow(Icons.auto_awesome, 'AI Message Summarizer', 'Tap a long message to get an instant AI summary.'),
                  _buildBenefitRow(Icons.record_voice_over, 'Voice Auto-Reply', 'Reads messages aloud and records your reply.'),
                  _buildBenefitRow(Icons.translate, 'AI Translation', 'Instantly translate any message into your language.'),
                  _buildBenefitRow(Icons.mic, 'Voice-to-Text', 'Convert incoming voice notes to text instantly.'),

                  _buildCategoryTitle(theme, 'Chat & Reactions'),
                  _buildBenefitRow(Icons.emoji_emotions, 'Unlimited Reactions', 'Access to 100+ custom emojis and reactions.'),
                  _buildBenefitRow(Icons.folder_special, 'Premium Chat Folders', 'Create up to 20 custom chat folders.'),
                  _buildBenefitRow(Icons.schedule, 'Schedule Messages', 'Channel scheduling exists; direct and group scheduled delivery is not active yet.'),
                  _buildBenefitRow(Icons.push_pin, 'Pin up to 10 Chats', 'Pin more chats to the top of your list.'),

                  const SizedBox(height: 32),

                  // 💳 SUBSCRIPTION PLANS
                  if (!_isPremium) ...[
                    Text(
                      'Choose your plan',
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: _buildPlanCard(
                            title: 'Monthly',
                            price: monthlyPrice,
                            subtitle: 'per month',
                            isSelected: _selectedPlanIndex == 0,
                            onTap: () => setState(() => _selectedPlanIndex = 0),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _buildPlanCard(
                            title: 'Yearly',
                            price: yearlyPrice,
                            subtitle: 'Save 17%',
                            isSelected: _selectedPlanIndex == 1,
                            onTap: () => setState(() => _selectedPlanIndex = 1),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    ElevatedButton(
                      onPressed: _products.isEmpty || _billingLoading ? null : () => _handleSubscribe(),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFD4A73A), // Gold Button
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      child: Text(
                        _selectedPlanIndex == 0
                            ? 'Subscribe for $monthlyPrice/month'
                            : 'Subscribe for $yearlyPrice/year',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: _restorePurchases,
                      child: const Text('Restore purchases'),
                    ),
                    if (_billingLoading) const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                    if (_billingError != null) Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(_billingError!, textAlign: TextAlign.center,
                        style: TextStyle(color: theme.colorScheme.error, fontSize: 12)),
                    ),
                  ] else ...[
                    ElevatedButton(
                      onPressed: _manageSubscription,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.transparent,
                        foregroundColor: Colors.red,
                        side: const BorderSide(color: Colors.red),
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      child: const Text('Manage subscription in Google Play'),
                    ),
                  ],
                  const SizedBox(height: 48),
                ],
              ),
            ),
    );
  }

  Widget _buildCategoryTitle(ThemeData theme, String title) {
    return Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 16),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.bold,
          color: const Color(0xFFD4A73A),
          letterSpacing: 1.2,
        ),
      ),
    );
  }

  Widget _buildBenefitRow(IconData icon, String title, String subtitle) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFD4A73A).withOpacity(0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: const Color(0xFFD4A73A), size: 24),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                const SizedBox(height: 4),
                Text(subtitle, style: TextStyle(color: theme.colorScheme.onSurface.withOpacity(0.6), fontSize: 13)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlanCard({
    required String title,
    required String price,
    required String subtitle,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: isSelected 
              ? const Color(0xFFD4A73A).withOpacity(0.1) 
              : (isDark ? const Color(0xFF1A1A1A) : Colors.white),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected ? const Color(0xFFD4A73A) : Colors.grey.withOpacity(0.3),
            width: isSelected ? 2 : 1,
          ),
        ),
        child: Column(
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            Text(price, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 24, color: Color(0xFFD4A73A))),
            const SizedBox(height: 4),
            Text(subtitle, style: TextStyle(color: theme.colorScheme.onSurface.withOpacity(0.6), fontSize: 12)),
          ],
        ),
      ),
    );
  }

  Future<void> _handleSubscribe() async {
    final productId = _selectedPlanIndex == 0
        ? PremiumBillingService.monthlyProductId
        : PremiumBillingService.yearlyProductId;
    ProductDetails? selected;
    for (final product in _products) {
      if (product.id == productId) {
        selected = product;
        break;
      }
    }
    if (selected == null) {
      setState(() => _billingError =
          'The selected plan is not configured in Google Play Console.');
      return;
    }
    try {
      setState(() => _billingError = null);
      await PremiumBillingService.buy(selected);
    } catch (error) {
      if (mounted) setState(() => _billingError = error.toString());
    }
  }
}
