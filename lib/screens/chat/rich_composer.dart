// ignore_for_file: deprecated_member_use
// rich_composer.dart — put next to chat_screen.dart
import 'package:flutter/material.dart';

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

/// Selection menu for the message box.
///
/// Uses Flutter's own selection toolbar (the same one every text field uses), so it
/// positions itself correctly and never covers the screen. The formatting buttons
/// are added in front of the normal Copy / Cut / Paste / Select all buttons.
class LumaSelectionToolbar extends StatelessWidget {
  final EditableTextState state;
  final void Function(String open) onFormat;
  const LumaSelectionToolbar({super.key, required this.state, required this.onFormat});

  @override
  Widget build(BuildContext context) {
    void fmt(String open) {
      state.hideToolbar();
      onFormat(open);
    }

    final items = <ContextMenuButtonItem>[
      ContextMenuButtonItem(label: 'Bold', onPressed: () => fmt('**')),
      ContextMenuButtonItem(label: 'Italic', onPressed: () => fmt('__')),
      ContextMenuButtonItem(label: 'Underline', onPressed: () => fmt('++')),
      ContextMenuButtonItem(label: 'Strike', onPressed: () => fmt('~~')),
      ContextMenuButtonItem(label: 'Mono', onPressed: () => fmt('`')),
      ContextMenuButtonItem(label: 'Spoiler', onPressed: () => fmt('||')),
      ...state.contextMenuButtonItems,
    ];

    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: state.contextMenuAnchors,
      buttonItems: items,
    );
  }
}
