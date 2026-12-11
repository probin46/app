// ignore_for_file: deprecated_member_use
// rich_composer.dart — put next to chat_screen.dart
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Message box controller: formatting markers are hidden and the text is styled
/// the way it will look once sent. The raw text (with markers) is what gets sent.
class FormattedInputController extends TextEditingController {
  static final RegExp _re = RegExp(
    r'(\*\*)(.+?)(\*\*)|(__)(.+?)(__)|(~~)(.+?)(~~)|(\+\+)(.+?)(\+\+)|(`)(.+?)(`)|(\|\|)(.+?)(\|\|)',
    dotAll: true,
  );

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final base = style ?? const TextStyle();
    final hidden = base.copyWith(
      color: Colors.transparent,
      fontSize: 0.01,
      letterSpacing: 0,
      backgroundColor: Colors.transparent,
    );
    final src = text;
    final spans = <TextSpan>[];
    var last = 0;
    for (final m in _re.allMatches(src)) {
      if (m.start > last) spans.add(TextSpan(text: src.substring(last, m.start), style: base));
      for (var k = 0; k < 6; k++) {
        final open = m.group(1 + k * 3);
        if (open == null) continue;
        spans.add(TextSpan(text: open, style: hidden));
        spans.add(TextSpan(text: m.group(2 + k * 3)!, style: _styleFor(open, base)));
        spans.add(TextSpan(text: m.group(3 + k * 3)!, style: hidden));
        break;
      }
      last = m.end;
    }
    if (last < src.length) spans.add(TextSpan(text: src.substring(last), style: base));
    return TextSpan(style: base, children: spans);
  }

  static TextStyle _styleFor(String open, TextStyle base) {
    switch (open) {
      case '**':
        return base.copyWith(fontWeight: FontWeight.w700);
      case '__':
        return base.copyWith(fontStyle: FontStyle.italic);
      case '~~':
        return base.copyWith(decoration: TextDecoration.lineThrough);
      case '++':
        return base.copyWith(decoration: TextDecoration.underline);
      case '`':
        return base.copyWith(fontFamily: 'monospace', backgroundColor: Colors.grey.withOpacity(0.25));
      case '||':
        return base.copyWith(color: Colors.transparent, backgroundColor: Colors.grey.withOpacity(0.6));
    }
    return base;
  }
}

/// Our own selection menu, replacing the phone's native Cut/Copy/Paste bar.
class LumaSelectionToolbar extends StatelessWidget {
  final EditableTextState state;
  final void Function(String open) onFormat;
  const LumaSelectionToolbar({super.key, required this.state, required this.onFormat});

  @override
  Widget build(BuildContext context) {
    final anchors = state.contextMenuAnchors;
    final above = anchors.primaryAnchor;
    final below = anchors.secondaryAnchor ?? anchors.primaryAnchor;
    final maxW = MediaQuery.of(context).size.width - 16;

    void format(String open) {
      state.hideToolbar();
      onFormat(open);
    }

    return Positioned.fill(
      child: CustomSingleChildLayout(
        delegate: _ToolbarLayout(above, below),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxW),
          child: Material(
            color: const Color(0xFF2B2B2E),
            elevation: 6,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: Wrap(
                alignment: WrapAlignment.center,
                children: [
                  _btn('B', () => format('**'), weight: FontWeight.w900),
                  _btn('I', () => format('__'), italic: true),
                  _btn('U', () => format('++'), underline: true),
                  _btn('S', () => format('~~'), strike: true),
                  _btn('Mono', () => format('`'), mono: true),
                  _btn('Spoiler', () => format('||')),
                  _btn('Copy', () {
                    state.copySelection(SelectionChangedCause.toolbar);
                    state.hideToolbar();
                  }),
                  _btn('Cut', () {
                    state.cutSelection(SelectionChangedCause.toolbar);
                    state.hideToolbar();
                  }),
                  _btn('Paste', () {
                    state.pasteText(SelectionChangedCause.toolbar);
                    state.hideToolbar();
                  }),
                  _btn('Select all', () => state.selectAll(SelectionChangedCause.toolbar)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _btn(
    String label,
    VoidCallback onTap, {
    FontWeight? weight,
    bool italic = false,
    bool underline = false,
    bool strike = false,
    bool mono = false,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        child: Text(
          label,
          style: TextStyle(
            color: Colors.white,
            fontSize: 14,
            fontWeight: weight ?? FontWeight.w500,
            fontStyle: italic ? FontStyle.italic : FontStyle.normal,
            fontFamily: mono ? 'monospace' : null,
            decoration: underline
                ? TextDecoration.underline
                : strike
                    ? TextDecoration.lineThrough
                    : TextDecoration.none,
          ),
        ),
      ),
    );
  }
}

/// Places the toolbar above the selection, or below it if there is no room.
class _ToolbarLayout extends SingleChildLayoutDelegate {
  final Offset above;
  final Offset below;
  _ToolbarLayout(this.above, this.below);

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => BoxConstraints.loose(constraints.biggest);

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    var x = above.dx - childSize.width / 2;
    x = x.clamp(8.0, math.max(8.0, size.width - childSize.width - 8.0)).toDouble();
    var y = above.dy - childSize.height - 10;
    if (y < 8) y = below.dy + 10;
    y = y.clamp(8.0, math.max(8.0, size.height - childSize.height - 8.0)).toDouble();
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_ToolbarLayout old) => old.above != above || old.below != below;
}
