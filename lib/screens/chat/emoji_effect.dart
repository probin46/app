// emoji_effect.dart — big animated emoji for single-emoji messages (tap to replay)
import 'dart:math' as math;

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

class _Particle {
  final double dx, dy, spin, scale;
  const _Particle(this.dx, this.dy, this.spin, this.scale);
}

class _EmojiEffectState extends State<EmojiEffect> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );
  late final List<_Particle> _particles;

  @override
  void initState() {
    super.initState();
    final r = math.Random();
    _particles = List.generate(12, (i) {
      final a = (i / 12) * 2 * math.pi + r.nextDouble() * 0.5;
      final d = 64 + r.nextDouble() * 56;
      return _Particle(
        math.cos(a) * d,
        math.sin(a) * d,
        (r.nextDouble() * 2 - 1) * 2.2,
        0.35 + r.nextDouble() * 0.25,
      );
    });
    _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return GestureDetector(
      onTap: () => _c.forward(from: 0),
      child: SizedBox(
        width: s,
        height: s,
        child: AnimatedBuilder(
          animation: _c,
          builder: (_, __) {
            final t = _c.value;
            // Main emoji: elastic pop-in, small wobble, then fades out at the end.
            final popT = (t / 0.4).clamp(0.0, 1.0).toDouble();
            final pop = Curves.elasticOut.transform(popT);
            final wobble = t > 0.4 ? math.sin((t - 0.4) * 18) * 0.06 * (1 - t) : 0.0;
            final mainScale = (0.2 + 0.8 * pop) * (1 + wobble);
            final mainOpacity = t > 0.82 ? (1 - (t - 0.82) / 0.18).clamp(0.0, 1.0).toDouble() : 1.0;

            // Particles: burst outward after the pop, spin, shrink and fade.
            final burstT = ((t - 0.3) / 0.7).clamp(0.0, 1.0).toDouble();
            final ease = Curves.easeOutCubic.transform(burstT);
            final partOpacity = (1 - burstT).clamp(0.0, 1.0).toDouble();

            return Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                if (burstT > 0)
                  for (final p in _particles)
                    Transform.translate(
                      offset: Offset(p.dx * ease, p.dy * ease),
                      child: Opacity(
                        opacity: partOpacity,
                        child: Transform.rotate(
                          angle: p.spin * burstT,
                          child: Transform.scale(
                            scale: p.scale * (0.6 + 0.4 * burstT),
                            child: Text(widget.emoji, style: TextStyle(fontSize: s)),
                          ),
                        ),
                      ),
                    ),
                Opacity(
                  opacity: mainOpacity,
                  child: Transform.scale(
                    scale: mainScale,
                    child: Text(widget.emoji, style: TextStyle(fontSize: s)),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
