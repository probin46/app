import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../services/premium_access.dart';
import 'premium_features_screen.dart';
import '../../services/premium_billing_service.dart';
import '../../services/account_manager.dart';
import '../../providers/auth_provider.dart' show LumaAuthProvider;

class LumaPremiumScreen extends StatefulWidget {
  const LumaPremiumScreen({super.key});

  @override
  State<LumaPremiumScreen> createState() => _LumaPremiumScreenState();
}

class _LumaPremiumScreenState extends State<LumaPremiumScreen> {
  bool _isPremium = false;
  DateTime? _premiumExpiry;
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
    final uid = auth.currentUserId;
    if (uid == null || uid.isEmpty) {
      _isLoading = false;
      return;
    }
    _premiumSubscription = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .snapshots()
        .listen((doc) async {
      final data = doc.data();
      final claimsBelongToThisUser = FirebaseAuth.instance.currentUser?.uid == uid;
      final entitlementInDocument = data?.containsKey('is_premium') == true ||
          data?.containsKey('admin_premium_grant_source') == true;
      final cachedAccounts = await AccountManager.load();
      final cachedMatches = cachedAccounts.where((account) => account.uid == uid);
      final cachedPremium = cachedMatches.isNotEmpty && cachedMatches.first.isPremium;
      final verified = claimsBelongToThisUser || entitlementInDocument
          ? await hasVerifiedPremiumForCurrentUser(data, forceRefresh: true, expectedUid: uid)
          : cachedPremium;
      final expiry = verified && (claimsBelongToThisUser || entitlementInDocument)
          ? await getPremiumExpiryForCurrentUser(data, expectedUid: uid)
          : null;
      if (!mounted) return;
      setState(() {
        _isPremium = verified;
        _premiumExpiry = expiry;
        _isLoading = false;
      });
    }, onError: (error) {
      debugPrint('Premium status load failed: $error');
      if (mounted) setState(() => _isLoading = false);
    });
  }

  String _formatPremiumDate(DateTime date) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final local = date.toLocal();
    return '${local.day} ${months[local.month - 1]} ${local.year}';
  }

  Widget _premiumExpiryCard(ThemeData theme) {
    final expiry = _premiumExpiry;
    final remaining = expiry?.difference(DateTime.now());
    final remainingText = remaining == null
        ? 'Expiry date is being synced'
        : remaining.isNegative
            ? 'Premium has expired'
            : remaining.inDays > 0
                ? '${remaining.inDays} days remaining'
                : remaining.inHours > 0
                    ? '${remaining.inHours} hours remaining'
                    : '${remaining.inMinutes.clamp(0, 59)} minutes remaining';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFFD4A73A).withOpacity(0.10),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFD4A73A).withOpacity(0.65)),
      ),
      child: Column(
        children: [
          const Icon(Icons.workspace_premium, color: Color(0xFFD4A73A), size: 30),
          const SizedBox(height: 8),
          const Text('YOUR PREMIUM MEMBERSHIP', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.1)),
          const SizedBox(height: 10),
          Text(expiry == null ? 'Expiry date unavailable' : 'Expires on ${_formatPremiumDate(expiry)}',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
          const SizedBox(height: 5),
          Text(remainingText, style: const TextStyle(color: Color(0xFFD4A73A), fontSize: 14, fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _premiumSubscription?.cancel();
    _purchaseSubscription?.cancel();
    super.dispose();
  }

  bool _billingIdentityMatches() {
    final activeUid = context.read<LumaAuthProvider>().currentUserId;
    return activeUid != null && FirebaseAuth.instance.currentUser?.uid == activeUid;
  }

  Future<void> _loadBillingProducts() async {
    if (!_billingIdentityMatches()) {
      if (mounted) setState(() {
        _billingLoading = false;
        _billingError = 'Sign in to this account to purchase or restore Premium.';
      });
      return;
    }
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
          await PremiumBillingService.verify(
            purchase,
            expectedUid: context.read<LumaAuthProvider>().currentUserId,
          );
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
    if (!_billingIdentityMatches()) {
      if (mounted) setState(() => _billingError = 'Sign in to this account to restore Premium.');
      return;
    }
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

                  OutlinedButton.icon(
                    onPressed: () => Navigator.push(context,
                      MaterialPageRoute(builder: (_) => const PremiumFeaturesScreen())),
                    icon: const Icon(Icons.grid_view_rounded),
                    label: const Text('Open Premium features'),
                  ),
                  const SizedBox(height: 12),

                  // PREMIUM ROADMAP BENEFITS
                  _buildCategoryTitle(theme, 'AI features'),
                  _buildBenefitRow(Icons.auto_awesome, 'AI Assistant', 'Get help and answers inside Luma Chat.'),
                  _buildBenefitRow(Icons.mic, 'Voice transcription', 'Turn voice messages into readable text.'),
                  _buildBenefitRow(Icons.translate, 'Message translation', 'Translate messages into your preferred language.'),
                  _buildBenefitRow(Icons.summarize, 'AI chat summaries', 'Catch up on long conversations.'),
                  _buildBenefitRow(Icons.reply, 'Smart replies', 'Get context-aware reply suggestions.'),
                  _buildBenefitRow(Icons.wallpaper, 'AI wallpaper creator', 'Create personalised chat wallpapers.'),
                  _buildCategoryTitle(theme, 'Social & personalisation'),
                  _buildBenefitRow(Icons.animation, 'Animated profiles', 'Bring your profile to life.'),
                  _buildBenefitRow(Icons.palette, 'Exclusive themes', 'Unlock premium visual styles.'),
                  _buildBenefitRow(Icons.analytics, 'Profile analytics', 'Understand profile engagement.'),
                  _buildBenefitRow(Icons.badge, 'Luma Identity', 'Create a richer personal profile.'),
                  _buildBenefitRow(Icons.celebration, 'Exclusive reactions', 'Use premium reaction effects.'),
                  _buildBenefitRow(Icons.auto_awesome_motion, 'Premium Stories', 'Unlock extended story tools.'),
                  _buildCategoryTitle(theme, 'Power features'),
                  _buildBenefitRow(Icons.cloud_upload, 'Larger file limits', 'Share larger files where storage allows.'),
                  _buildBenefitRow(Icons.devices, 'Multiple accounts', 'Manage more than one Luma account.'),
                  _buildBenefitRow(Icons.shield, 'Advanced privacy', 'Get additional privacy controls.'),
                  _buildBenefitRow(Icons.photo_library, 'Luma Memories', 'Keep and revisit meaningful moments.'),
                  _buildBenefitRow(Icons.search, 'Advanced search', 'Find messages and media faster.'),
                  _buildBenefitRow(Icons.support_agent, 'Priority support', 'Get priority help from Luma support.'),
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
                    _premiumExpiryCard(theme),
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
    if (!_billingIdentityMatches()) {
      setState(() => _billingError = 'Sign in to this account to purchase Premium.');
      return;
    }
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
