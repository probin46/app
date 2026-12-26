// ignore_for_file: deprecated_member_use
// rich_composer.dart — put next to chat_screen.dart
import 'package:flutter/material.dart';

/// Message box controller: formatting markers are hidden and the text is styled
/// the way it will look once sent. The raw text (with markers) is what gets sent.
class FormattedInputController extends TextEditingController {
  static final Map<String, String> customEmojiUrls = <String, String>{};
  static void registerCustomEmoji(String token, String url) => customEmojiUrls[token] = url;
  static final RegExp _token = RegExp(r'\[\[lumaemoji:[^\]]+\]\]');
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
    final spans = <InlineSpan>[];
    final onlyCustomEmoji = RegExp(r'^\s*\[\[lumaemoji:[^\]]+\]\]\s*$').hasMatch(src.trim());
    var last = 0;
    for (final m in _re.allMatches(src)) {
      if (m.start > last) addPlain(src.substring(last, m.start));
      for (var k = 0; k < 6; k++) {
        final open = m.group(1 + k * 3);
        if (open == null) continue;
        spans.add(TextSpan(text: open, style: hidden));
        addPlain(m.group(2 + k * 3)!, _styleFor(open, base));
        spans.add(TextSpan(text: m.group(3 + k * 3)!, style: hidden));
        break;
      }
      last = m.end;
    }
    if (last < src.length) addPlain(src.substring(last));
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
).hasMatch(src.trim());
    final emojiSize = onlyCustomEmoji ? 54.0 : 30.0;
    void addPlain(String value, [TextStyle? plainStyle]) {
      final paint = plainStyle ?? base;
      var p = 0;
      for (final t in _token.allMatches(value)) {
        if (t.start > p) spans.add(TextSpan(text: value.substring(p, t.start), style: paint));
        final url = customEmojiUrls[t.group(0)];
        if (url == null) {
          spans.add(TextSpan(text: t.group(0), style: paint));
        } else {
          spans.add(WidgetSpan(alignment: PlaceholderAlignment.middle, child: Image.network(
            url, width: emojiSize, height: emojiSize, fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => SizedBox(width: emojiSize, height: emojiSize),
          )));
        }
        p = t.end;
      }
      if (p < value.length) spans.add(TextSpan(text: value.substring(p), style: paint));
    }
    var last = 0;
    for (final m in _re.allMatches(src)) {
      if (m.start > last) addPlain(src.substring(last, m.start));
      for (var k = 0; k < 6; k++) {
        final open = m.group(1 + k * 3);
        if (open == null) continue;
        spans.add(TextSpan(text: open, style: hidden));
        addPlain(m.group(2 + k * 3)!, _styleFor(open, base));
        spans.add(TextSpan(text: m.group(3 + k * 3)!, style: hidden));
        break;
      }
      last = m.end;
    }
    if (last < src.length) addPlain(src.substring(last));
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
