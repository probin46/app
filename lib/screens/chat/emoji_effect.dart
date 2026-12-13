// emoji_effect.dart — single-emoji messages: the emoji pops in once and stays
// visible. Tap it to play the pop-in again.
import 'package:flutter/material.dart';

/// True when the whole message is just one to a few emoji.
bool isSingleEmoji(String t) {
  final s = t.trim();
  if (s.isEmpty || s.runes.length > 8) return false;
  final re = RegExp(
    r'^(?:\p{Extended_Pictographic}|\p{Emoji_Component}|\p{Regional_Indicator})+$',
    unicode: true,
  );
  return re.hasMatch(s);
}

class EmojiEffect extends StatefulWidget {
  final String emoji;
  final double size;
  const EmojiEffect({super.key, required this.emoji, this.size = 60});

  @override
  State<EmojiEffect> createState() => _EmojiEffectState();
}

class _EmojiEffectState extends State<EmojiEffect> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 450),
  )..forward();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontSize: widget.size, height: 1.1);
    return GestureDetector(
      onTap: () => _c.forward(from: 0),
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, __) {
          // Grows from 0.6 to 1.0 with a small overshoot, then stays at 1.0.
          final t = Curves.easeOutBack.transform(_c.value.clamp(0.0, 1.0).toDouble());
          final scale = 0.6 + 0.4 * t;
          return Opacity(
            opacity: _c.value.clamp(0.0, 1.0).toDouble(),
            child: Transform.scale(
              scale: scale,
              alignment: Alignment.centerLeft,
              child: Text(widget.emoji, style: style),
            ),
          );
        },
      ),
    );
  }
}
