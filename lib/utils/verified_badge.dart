import 'package:flutter/material.dart';

const List<String> verifiedEmails = ['destinyjob2007@gmail.com'];

bool isVerified(String? email) {
  if (email == null || email.trim().isEmpty) return false;
  return verifiedEmails.contains(email.trim().toLowerCase());
}

const verifiedBadgeStyles = <String, String>{
  'blue': 'Classic Blue', 'shield': 'Blue Shield', 'gold': 'Gold Star',
  'purple': 'Purple Diamond', 'green': 'Green Check', 'dark': 'Dark Check',
  'rainbow': 'Rainbow',
};

class VerifiedBadge extends StatelessWidget {
  final double size;
  final bool showTooltip;
  final String? style;
  const VerifiedBadge({super.key, this.size = 14, this.showTooltip = true, this.style});
  @override
  Widget build(BuildContext context) {
    final key = verifiedBadgeStyles.containsKey(style) ? style! : 'blue';
    final Color color = switch (key) {
      'gold' => const Color(0xFFE5A92B), 'purple' => const Color(0xFF9B65E8),
      'green' => const Color(0xFF19A66A), 'dark' => const Color(0xFF30343B),
      _ => const Color(0xFF1D9BF0),
    };
    final shape = key == 'shield' ? Icons.verified_user_rounded
        : key == 'gold' ? Icons.workspace_premium_rounded
        : key == 'purple' ? Icons.diamond_rounded
        : key == 'rainbow' ? Icons.auto_awesome_rounded : Icons.check_rounded;
    Widget badge = Container(
      width: size, height: size,
      decoration: BoxDecoration(
        color: key == 'rainbow' ? null : color,
        gradient: key == 'rainbow' ? const LinearGradient(colors: [Color(0xFFEA4C89), Color(0xFF8B5CF6), Color(0xFF3390EC)]) : null,
        shape: key == 'shield' ? BoxShape.rectangle : BoxShape.circle,
        borderRadius: key == 'shield' ? BorderRadius.circular(size * .28) : null,
        boxShadow: key == 'gold' ? [BoxShadow(color: color.withOpacity(.35), blurRadius: 5)] : null,
      ),
      child: Icon(shape, size: size * .68, color: Colors.white),
    );
    if (showTooltip) badge = Tooltip(message: verifiedBadgeStyles[key] ?? 'Verified', child: badge);
    return badge;
  }
}


/// Gold verification mark used for active Luma Premium entitlements.
class PremiumVerifiedBadge extends StatelessWidget {
  final double size;
  const PremiumVerifiedBadge({super.key, this.size = 15});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Luma Premium verified',
      child: Container(
        width: size,
        height: size,
        decoration: const BoxDecoration(
          color: Color(0xFFD6AD50),
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: Icon(Icons.workspace_premium_rounded,
            size: size * .72, color: const Color(0xFF17120A)),
      ),
    );
  }
}

class VerifiedUsername extends StatelessWidget {
  final String username;
  final String? email;
  final bool verified;
  final String? badgeStyle;
  final TextStyle? style;
  final double badgeSize;
  final double spacing;
  final int? maxLines;
  final TextOverflow? overflow;
  const VerifiedUsername({
    super.key, required this.username, this.email, this.verified = false,
    this.badgeStyle, this.style, this.badgeSize = 14, this.spacing = 4,
    this.maxLines, this.overflow,
  });
  @override
  Widget build(BuildContext context) {
    final active = verified || isVerified(email);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Flexible(child: Text(username, style: style, maxLines: maxLines, overflow: overflow)),
      if (active) ...[SizedBox(width: spacing), VerifiedBadge(size: badgeSize, style: badgeStyle)],
    ]);
  }
}
