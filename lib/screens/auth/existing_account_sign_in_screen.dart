import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ExistingAccountSignInScreen extends StatelessWidget {
  const ExistingAccountSignInScreen({super.key});

  Future<void> _password(BuildContext context) async {
    if (!context.mounted) return;
    Navigator.pushReplacementNamed(context, '/signin_passcode');
  }

  Future<void> _otp(BuildContext context) async {
    // The OTP backend is intentionally not simulated. The server-side
    // challenge/message/verification endpoints must be configured first.
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('In-app OTP sign-in'),
        content: const Text(
          'In-app OTP sign-in is not connected yet. Your Luma Chat app must receive a verified message from LUMA CHAT before this method can be enabled. You can sign in with your password for now.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(title: const Text('Choose sign-in method')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 36),
                  Icon(Icons.lock_person_rounded,
                      size: 64, color: theme.colorScheme.primary),
                  const SizedBox(height: 24),
                  Text('Welcome back',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      )),
                  const SizedBox(height: 8),
                  Text(
                    'Choose how you want to sign in to your account.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: theme.colorScheme.onSurface.withOpacity(.65),
                    ),
                  ),
                  const SizedBox(height: 36),
                  _MethodTile(
                    icon: Icons.password_rounded,
                    title: 'Continue with password',
                    subtitle: 'Sign in using your existing account password',
                    onTap: () => _password(context),
                  ),
                  const SizedBox(height: 14),
                  _MethodTile(
                    icon: Icons.sms_outlined,
                    title: 'Continue with in-app OTP',
                    subtitle: 'Receive a verified one-time code in Luma Chat',
                    onTap: () => _otp(context),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MethodTile extends StatelessWidget {
  const _MethodTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.cardColor,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: theme.dividerColor.withOpacity(.6)),
          ),
          child: Row(
            children: [
              Icon(icon, size: 30, color: theme.colorScheme.primary),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        )),
                    const SizedBox(height: 4),
                    Text(subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurface.withOpacity(.65),
                        )),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded),
            ],
          ),
        ),
      ),
    );
  }
}
