import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../../providers/auth_provider.dart' show LumaAuthProvider;
import '../../services/premium_access.dart';
import 'premium_features_screen.dart';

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

  @override
  void initState() {
    super.initState();
    _checkPremiumStatus();
  }

  void _checkPremiumStatus() {
    final uid = Provider.of<LumaAuthProvider>(context, listen: false).user?.uid;
    if (uid == null || uid.isEmpty) {
      setState(() => _isLoading = false);
      return;
    }
    _premiumSubscription = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .snapshots()
        .listen((doc) async {
      final data = doc.data();
      final verified = await hasVerifiedPremiumForCurrentUser(data, forceRefresh: true);
      final expiry = verified ? await getPremiumExpiryForCurrentUser(data) : null;
      if (!mounted) return;
      setState(() {
        _isPremium = verified;
        _premiumExpiry = expiry;
        _isLoading = false;
      });
    }, onError: (_) {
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
          OutlinedButton.icon(
            onPressed: _manageSubscription,
            icon: const Icon(Icons.settings_outlined),
            label: const Text('Manage subscription'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _premiumSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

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
                            price: '\$2.00',
                            subtitle: 'per month',
                            isSelected: _selectedPlanIndex == 0,
                            onTap: () => setState(() => _selectedPlanIndex = 0),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _buildPlanCard(
                            title: 'Yearly',
                            price: '\$20.00',
                            subtitle: 'Save 33%',
                            isSelected: _selectedPlanIndex == 1,
                            onTap: () => setState(() => _selectedPlanIndex = 1),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    ElevatedButton(
                      onPressed: () => _handleSubscribe(),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFD4A73A), // Gold Button
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      child: Text(
                        _selectedPlanIndex == 0 ? 'Subscribe for \$4.99/month' : 'Subscribe for \$39.99/year',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                    ),
                    const SizedBox(height: 12),
                  if (_isPremium) _premiumExpiryCard(theme),
                    TextButton(
                      onPressed: () {},
                      child: const Text('Restore Purchases', style: TextStyle(color: Colors.grey)),
                    ),
                  ] else ...[
                    ElevatedButton(
                      onPressed: () {},
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.transparent,
                        foregroundColor: Colors.red,
                        side: const BorderSide(color: Colors.red),
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      child: const Text('Cancel Subscription'),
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

  void _handleSubscribe() {
    // TODO: When you have your Google Play Developer Account, you will replace this
    // with the actual in_app_purchase plugin logic.
    
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Google Play Billing will open here once your developer account is active.'),
      ),
    );
  }
}
