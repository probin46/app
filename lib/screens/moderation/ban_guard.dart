import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../../services/ai_moderation_service.dart';

/// Screen shown when user is banned
class BannedScreen extends StatefulWidget {
  final Map<String, dynamic> banStatus;

  const BannedScreen({super.key, required this.banStatus});

  @override
  State<BannedScreen> createState() => _BannedScreenState();
}

class _BannedScreenState extends State<BannedScreen> {
  late Duration _timeRemaining;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _updateTimeRemaining();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) _updateTimeRemaining();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _updateTimeRemaining() {
    final bannedUntil = widget.banStatus['banned_until'] as DateTime?;
    if (bannedUntil == null) {
      setState(() => _timeRemaining = Duration.zero);
      return;
    }
    final remaining = bannedUntil.difference(DateTime.now());
    setState(() => _timeRemaining = remaining.isNegative ? Duration.zero : remaining);
  }

  String _formatDuration(Duration duration) {
    if (duration == Duration.zero) return 'Permanent';
    final days = duration.inDays;
    final hours = duration.inHours % 24;
    final minutes = duration.inMinutes % 60;
    final seconds = duration.inSeconds % 60;

    if (days > 0) return '${days}d ${hours}h ${minutes}m';
    if (hours > 0) return '${hours}h ${minutes}m ${seconds}s';
    return '${minutes}m ${seconds}s';
  }

  String _getBanMessage(String? level) {
    switch (level) {
      case '24h':
        return 'Your account has been temporarily banned for 24 hours due to a violation of our community guidelines.';
      case '30d':
        return 'Your account has been banned for 30 days due to repeated violations of our community guidelines.';
      case 'permanent':
        return 'Your account has been permanently banned due to severe or repeated violations of our community guidelines.';
      default:
        return 'Your account has been temporarily banned due to a violation of our community guidelines.';
    }
  }

  @override
  Widget build(BuildContext context) {
    final isPermanent = widget.banStatus['ban_level'] == 'permanent';
    final banReason = widget.banStatus['ban_reason'] ?? 'Violation of community guidelines';
    return WillPopScope(
      onWillPop: () async => false,
      child: Scaffold(
        backgroundColor: const Color(0xFF080D19),
        body: SafeArea(
          child: Stack(
            children: [
              Positioned(
                top: 4, right: 8,
                child: PopupMenuButton<String>(
                  tooltip: 'Account options',
                  color: const Color(0xFF182235),
                  icon: const Icon(Icons.more_vert, color: Colors.white, size: 28),
                  onSelected: (value) async {
                    try {
                      await FirebaseAuth.instance.signOut();
                      if (!context.mounted) return;
                      Navigator.of(context).pushNamedAndRemoveUntil(
                        value == 'create' ? '/phone_entry' : '/',
                        (route) => false,
                      );
                    } catch (_) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Could not switch account. Please try again.')),
                        );
                      }
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'switch', child: ListTile(dense: true, leading: Icon(Icons.switch_account), title: Text('Switch account'))),
                    PopupMenuItem(value: 'create', child: ListTile(dense: true, leading: Icon(Icons.person_add_alt_1), title: Text('Create new account'))),
                  ],
                ),
              ),
              LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 56, 24, 24),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: constraints.maxHeight - 80),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 440),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(20),
                              decoration: BoxDecoration(
                                color: Colors.redAccent.withOpacity(0.10),
                                shape: BoxShape.circle,
                                border: Border.all(color: Colors.redAccent.withOpacity(0.35), width: 1.5),
                              ),
                              child: const Icon(Icons.gpp_bad_rounded, size: 58, color: Colors.redAccent),
                            ),
                            const SizedBox(height: 24),
                            const Text('Account disabled', textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.white, fontSize: 27, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
                            const SizedBox(height: 14),
                            Text(
                              isPermanent ? 'Your account has been permanently disabled by Luma moderation.' : _getBanMessage(widget.banStatus['ban_level']),
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Color(0xFFB8C1D1), fontSize: 15.5, height: 1.55),
                            ),
                            const SizedBox(height: 20),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: const Color(0xFF121B2B),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: const Color(0xFF27354B)),
                              ),
                              child: Column(
                                children: [
                                  const Text('MODERATION REASON', style: TextStyle(color: Color(0xFF8794A8), fontSize: 11, letterSpacing: 1.2, fontWeight: FontWeight.w700)),
                                  const SizedBox(height: 8),
                                  Text(banReason.toString(), textAlign: TextAlign.center,
                                    style: const TextStyle(color: Color(0xFFFF7777), fontSize: 14, fontWeight: FontWeight.w600, height: 1.4)),
                                ],
                              ),
                            ),
                            if (!isPermanent) ...[
                              const SizedBox(height: 22),
                              Text('Time remaining: ${_formatDuration(_timeRemaining)}',
                                style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
                            ],
                            const SizedBox(height: 26),
                            SizedBox(
                              width: double.infinity,
                              height: 54,
                              child: ElevatedButton.icon(
                                onPressed: isPermanent ? () => _showAppealDialog(context) : null,
                                icon: const Icon(Icons.gavel_rounded, size: 20),
                                label: const Text('Submit an appeal', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF347FE5),
                                  foregroundColor: Colors.white,
                                  disabledBackgroundColor: const Color(0xFF263449),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            const Text('Use the ⋮ menu above to switch accounts or create a new one.',
                              textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF8794A8), fontSize: 12.5, height: 1.4)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showAppealDialog(BuildContext context) {
    final controller = TextEditingController();
    var submitting = false;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF142033),
          title: const Text('Submit an appeal', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
          content: TextField(
            controller: controller,
            autofocus: true,
            minLines: 4,
            maxLines: 7,
            maxLength: 2000,
            style: const TextStyle(color: Colors.white, fontSize: 15),
            decoration: InputDecoration(
              hintText: 'Explain why you believe this moderation decision should be reviewed…',
              hintStyle: const TextStyle(color: Color(0xFF8290A5)),
              filled: true,
              fillColor: const Color(0xFF0B1422),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFF30415A))),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFF347FE5), width: 1.5)),
            ),
          ),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: submitting ? null : () async {
                final message = controller.text.trim();
                if (message.length < 10) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please explain your appeal in at least 10 characters.')));
                  return;
                }
                final userId = FirebaseAuth.instance.currentUser?.uid;
                if (userId == null) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Sign in to submit an appeal.')));
                  return;
                }
                setDialogState(() => submitting = true);
                try {
                  await FirebaseFirestore.instance.collection('appeals').add({
                    'user_id': userId,
                    'ban_report_id': widget.banStatus['ban_report_id'],
                    'message': message,
                    'status': 'pending',
                    'created_at': FieldValue.serverTimestamp(),
                  });
                  if (dialogContext.mounted) Navigator.pop(dialogContext);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Your appeal was submitted for review.')));
                  }
                } catch (_) {
                  if (dialogContext.mounted) setDialogState(() => submitting = false);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Appeal could not be submitted. Please try again.')));
                  }
                } finally {
                  controller.dispose();
                }
              },
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF347FE5), foregroundColor: Colors.white),
              child: submitting
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('Send appeal'),
            ),
          ],
        ),
      ),
    ).whenComplete(controller.dispose);
  }
}

/// Screen shown when user is unbanned
class UnbannedScreen extends StatelessWidget {
  const UnbannedScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0F),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: Colors.green.withOpacity(0.1),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.green.withOpacity(0.3)),
                ),
                child: const Icon(Icons.check_circle, size: 64, color: Colors.green),
              ),
              const SizedBox(height: 32),
              const Text(
                'Welcome Back!',
                style: TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 16),
              Text(
                'Your account has been unbanned. Please follow our community guidelines to avoid future bans.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white.withOpacity(0.7), fontSize: 16, height: 1.5),
              ),
              const SizedBox(height: 48),
              ElevatedButton(
                onPressed: () => Navigator.pushReplacementNamed(context, '/home'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF8B5CF6),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 16),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: const Text('Continue to App'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// BAN GUARD - Check ban status before allowing app access
class BanGuard extends StatelessWidget {
  final Widget child;

  const BanGuard({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final userId = FirebaseAuth.instance.currentUser?.uid;

    if (userId == null) return child;

    return FutureBuilder<Map<String, dynamic>?>(
      future: AIModerationService.checkBanStatus(userId),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            backgroundColor: Color(0xFF0A0A0F),
            body: Center(child: CircularProgressIndicator(color: Color(0xFF8B5CF6))),
          );
        }

        final banStatus = snapshot.data;
        if (banStatus != null && banStatus['is_banned'] == true) {
          return BannedScreen(banStatus: banStatus);
        }

        return child;
      },
    );
  }
}
