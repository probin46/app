import 'package:flutter/material.dart';
import '../screens/chat/luma_animated_emoji.dart';

/// Built-in Luma custom emoji packs. These are emoji characters (not stickers)
/// and are available to every user without a Premium entitlement.
const Map<String, List<String>> kLumaCustomEmojiPacks = {
  'Viral Reactions': <String>['😭', '💀', '🗿', '🥹', '😂', '🤣', '🫠', '😩', '🤡', '😮‍💨', '🤭', '👀', '🫣', '🫡', '💅', '🫶', '🔥', '💯', '✨', '🥲', '😵‍💫', '🤯', '😳', '😤', '🙄', '🫨', '🧢', '🗣️', '🤝', '🫵'],
  'Meme Reactions': <String>['🗿', '💀', '🤡', '👽', '🤖', '👻', '👹', '👺', '🥸', '🤠', '🫥', '🫨', '🫠', '😵', '🤯', '😱', '😳', '🥴', '🤢', '🤮', '😈', '👿', '💩', '🙈', '🙉', '🙊', '🐸', '🦍', '🐒', '🐔'],
  'Funny Faces': <String>['😀', '😃', '😄', '😁', '😆', '😅', '😂', '🤣', '🥲', '🥹', '☺️', '😊', '😇', '🙂', '🙃', '😉', '😌', '😍', '🥰', '😘', '😗', '😙', '😚', '😋', '😛', '😜', '🤪', '😝', '🤗', '🤭'],
  'Love & Crush': <String>['❤️', '🩷', '🧡', '💛', '💚', '💙', '💜', '🤎', '🖤', '🤍', '💘', '💝', '💖', '💗', '💓', '💞', '💕', '💟', '❣️', '😍', '🥰', '😘', '😚', '😻', '💋', '💌', '🫶', '🫰', '💐', '🌹'],
  'Savage Mode': <String>['😎', '🥶', '🤑', '😏', '🙄', '😤', '😈', '👿', '💅', '🗣️', '🔥', '💯', '👑', '🫡', '🦾', '🥷', '🐐', '⚡', '🚬', '🕶️', '💸', '💎', '🏆', '🥇', '🖕', '🤫', '🤐', '😮‍💨', '🫵', '🧊'],
  'Crying Hours': <String>['😭', '😢', '🥺', '🥹', '🥲', '😿', '💔', '😞', '😔', '😟', '🙁', '☹️', '😣', '😖', '😫', '😩', '🥱', '😪', '😥', '😓', '😰', '😨', '😧', '😦', '😭', '🌧️', '☔', '🫂', '🧎', '🕊️'],
  'Gaming Pack': <String>['🎮', '🕹️', '👾', '🤖', '💀', '🏆', '🥇', '🥈', '🥉', '🎯', '🔫', '💣', '🧨', '⚔️', '🛡️', '🗡️', '🧙', '🧝', '🧛', '🧟', '🐉', '🐲', '👑', '💎', '🔥', '⚡', '🚀', '🫡', '😎', '🥷'],
  'Animals & Chaos': <String>['🐸', '🐵', '🙈', '🙉', '🙊', '🐒', '🦍', '🐈', '🐈‍⬛', '🐕', '🐶', '🐱', '🐼', '🐻', '🦊', '🐔', '🐧', '🦆', '🦉', '🦇', '🐍', '🦎', '🐢', '🐙', '🦑', '🦀', '🦞', '🦖', '🦕', '🦄'],
  'Aesthetic': <String>['✨', '🌟', '⭐', '💫', '🌙', '☀️', '🌈', '🦋', '🌸', '🌺', '🌷', '🌹', '🪷', '🍄', '🧚', '🪽', '🕊️', '🪐', '🌊', '🫧', '💎', '🪩', '🎀', '🩷', '🤍', '🩵', '💜', '🪻', '🪞', '🕯️'],
  'Mood Swings': <String>['🙂', '🙃', '😐', '😑', '😶', '😶‍🌫️', '🫠', '🫥', '🫨', '😬', '😮‍💨', '😴', '🥱', '🤔', '🧐', '🤨', '😒', '🙄', '😤', '😡', '🤬', '😇', '🥳', '🤩', '🥹', '😵‍💫', '🤯', '😳', '🫣', '🤫'],
  'Internet Culture': <String>['👀', '🗣️', '🔥', '💯', '🧢', '🫡', '🤝', '🫶', '🫵', '🧍', '🧎', '🧏', '🫠', '💀', '🗿', '🤡', '🐸', '🍿', '📸', '🎬', '📱', '💻', '🚩', '🟢', '🔴', '⚠️', '✅', '❌', '📈', '📉'],
  'Food & Random': <String>['🍕', '🍟', '🍔', '🌮', '🍩', '🍪', '🍫', '🍓', '🍒', '🍉', '🥑', '🍌', '🥐', '🧋', '☕', '🧃', '🍿', '🧀', '🌶️', '🥵', '🧊', '🥤', '🍭', '🍬', '🎂', '🧁', '🍰', '🍜', '🍣', '🥨'],
};

class CustomEmojiPicker extends StatefulWidget {
  final Function(String) onEmojiSelected;
  final VoidCallback onClose;

  const CustomEmojiPicker({
    super.key,
    required this.onEmojiSelected,
    required this.onClose,
  });

  @override
  State<CustomEmojiPicker> createState() => _CustomEmojiPickerState();
}

class _CustomEmojiPickerState extends State<CustomEmojiPicker> {
  final TextEditingController _searchController = TextEditingController();
  String _selectedCategory = 'All';
  String _selectedCustomPack = 'TikTok Vibes';
  String _activeTab = 'emoji';

  final List<String> _recentEmojis = [
    '😂', '❤️', '🔥', '👍', '😭', '🥰', '😎', '🤔', '👏', '🙏', '💯', '✨'
  ];

  final Map<String, List<String>> _emojiCategories = {
    'Recent': ['😂', '❤️', '🔥', '👍', '😭', '🥰', '😎', '🤔', '👏', '🙏', '💯', '✨'],
    'All': [],
    'Smileys': ['😀', '😃', '😄', '😁', '😆', '😅', '🤣', '😂', '🙂', '🙃', '😉', '😊', '😇', '🥰', '😍', '🤩', '😘', '😗', '😚', '😙', '😋', '😛', '😜', '🤪', '😝', '🤑', '🤗', '🤭', '🤫', '🤔', '🤐', '🤨', '😐', '😑', '😶', '😏', '😒', '🙄', '😬', '🤥', '😌', '😔', '😪', '🤤', '😴', '😷', '🤒', '🤕', '🤢', '🤮', '🤧', '🥵', '🥶', '🥴', '😵', '🤯', '🤠', '🥳', '😎', '🤓', '🧐', '😕', '😟', '🙁', '☹️', '😮', '😯', '😲', '😳', '🥺', '😦', '😧', '😨', '😰', '😥', '😢', '😭', '😱', '😖', '😣', '😞', '😓', '😩', '😫', '🥱', '😤', '😡', '😠', '🤬', '😈', '👿', '💀', '☠️', '💩', '🤡', '👹', '👺', '👻', '👽', '👾', '🤖', '😺', '😸', '😹', '😻', '😼', '😽', '🙀', '😿', '😾'],
    'Animals': ['🐶', '🐱', '🐭', '🐹', '🐰', '🦊', '🐻', '🐼', '🐨', '🐯', '🦁', '🐮', '🐷', '🐽', '🐸', '🐵', '🙈', '🙉', '🙊', '🐒', '🐔', '🐧', '🐦', '🐤', '🐣', '🐥', '🦆', '🦅', '🦉', '🦇', '🐺', '🐗', '🐴', '🦄', '🐝', '🐛', '🦋', '🐌', '🐞', '🐜', '🦟', '🦗', '🕷', '🕸', '🦂', '🐢', '🐍', '🦎', '🦖', '🦕', '🐙', '🦑', '🦐', '🦞', '🦀', '🐡', '🐠', '🐟', '🐬', '🐳', '🦈', '🐊', '🐅', '🐆', '🦓', '🦍', '🦧', '🐘', '🦛', '🦏', '🐪', '🐫', '🦒', '🦘', '🐃', '🐂', '🐄', '🐎', '🐖', '🐏', '🐑', '🦙', '🐐', '🦌', '🐕', '🐩', '🦮', '🐕‍🦺', '🐈', '🐈‍⬛', '🐓', '🦃', '🦚', '🦜', '🦢', '🦩', '🕊', '🐇', '🦝', '🦨', '🦡', '🦦', '🦥', '🐁', '🐀', '🐿', '🦔'],
    'Food': ['🍏', '🍎', '🍐', '🍊', '🍋', '🍌', '🍉', '🍇', '🍓', '🍈', '🍒', '🍑', '🍍', '🥝', '🥑', '🍅', '🍆', '🥒', '🥕', '🌽', '🌶', '🥔', '🍠', '🥐', '🥯', '🍞', '🥖', '🥨', '🧀', '🥚', '🍳', '🥞', '🥓', '🍔', '🍟', '🍕', '🌭', '🥪', '🌮', '🌯', '🥙', '🧆', '🥗', '🥘', '🥫', '🍝', '🍜', '🍲', '🍛', '🍣', '🍱', '🥟', '🍤', '🍙', '🍚', '🍘', '🍥', '🥠', '🍢', '🍡', '🍧', '🍨', '🍦', '🥧', '🧁', '🍰', '🎂', '🍮', '🍭', '🍬', '🍫', '🍿', '🍩', '🍪', '🌰', '🥜', '🍯', '🥛', '🍼', '☕', '🍵', '🧃', '🥤', '🍶', '🍺', '🍻', '🥂', '🍷', '🥃', '🍸', '🍹', '🧉', '🍾', '🧊', '🥄', '🍴', '🍽', '🥣', '🥡', '🥢', '🧂'],
    'Activities': ['⚽', '🏀', '🏈', '⚾', '🥎', '🎾', '🏐', '🏉', '🥏', '🎱', '🪀', '🏓', '🏸', '🏒', '🏑', '🥍', '🏏', '🥅', '⛳', '🪁', '🏹', '🎣', '🤿', '🥊', '🥋', '🎽', '🛹', '🛷', '⛸', '🥌', '🎿', '⛷', '🏂', '🪂', '🏋️', '🤼', '🤽', '🤾', '🌊', '🏄', '🏊', '🚣', '🧗', '🚵', '🚴', '🏇', '🥇', '🥈', '🥉', '🏆', '🏅', '🎖', '🏵', '🎗', '🎫', '🎟', '🎪', '🤹', '🎭', '🩰', '🎨', '🎬', '🎤', '🎧', '🎼', '🎹', '🥁', '🎷', '🎺', '🎸', '🪕', '🎻', '🎲', '♟', '🎯', '🎳', '🎮', '🎰', '🧩'],
    'Travel': ['🚗', '🚕', '🚙', '🚌', '🚎', '🏎', '🚓', '🚑', '🚒', '🚐', '🚚', '🚛', '🚜', '🦯', '🦽', '🦼', '🛴', '🚲', '🛵', '🏍', '🛺', '🚨', '🚔', '🚍', '🚘', '🚖', '🚡', '🚠', '🚟', '🚃', '🚋', '🚞', '🚝', '🚄', '🚅', '🚈', '🚂', '🚆', '🚇', '🚊', '🚉', '✈️', '🛫', '🛬', '🛩', '💺', '🛰', '🚀', '🛸', '🚁', '🛶', '⛵', '🚤', '🛥', '🛳', '⛴', '🚢', '⚓', '⛽', '🚧', '🚦', '🚥', '🚏', '🗺', '🗿', '🗽', '🗼', '🏰', '🏯', '🏟', '🎡', '🎢', '🎠', '⛲', '⛱', '🏖', '🏝', '🏜', '🌋', '⛰', '🏔', '🗻', '🏕', '⛺', '🏠', '🏡', '🏘', '🏚', '🏗', '🏭', '🏢', '🏬', '🏣', '🏤', '🏥', '🏦', '🏨', '🏪', '🏫', '🏩', '💒', '🏛', '⛪', '🕌', '🕍', '🛕', '🕋', '⛩', '🛤', '🛣', '🗾', '🎑', '🏞', '🌅', '🌄', '🌠', '🎇', '🎆', '🌇', '🌆', '🏙', '🌃', '🌌', '🌉', '🌁'],
    'Objects': ['⌚', '📱', '📲', '💻', '⌨', '🖥', '🖨', '🖱', '🖲', '🕹', '🗜', '💽', '💾', '💿', '📀', '📼', '📷', '📸', '📹', '🎥', '📽', '🎞', '📞', '☎️', '📟', '📠', '📺', '📻', '🎙', '🎚', '🎛', '🧭', '⏱', '⏲', '⏰', '🕰', '⌛', '⏳', '📡', '🔋', '🔌', '💡', '🔦', '🕯', '🪔', '🧯', '🛢', '💸', '💵', '💴', '💶', '💷', '💰', '💳', '💎', '⚖', '🧰', '🔧', '🔨', '⚒', '🛠', '⛏', '🔩', '⚙', '🧱', '⛓', '🧲', '🔫', '💣', '🧨', '🪓', '🔪', '🗡', '⚔', '🛡', '🚬', '⚰', '⚱', '🏺', '🔮', '📿', '🧿', '💎', '🔔', '🔕', '📢', '📣', '🥁', '📯', '🔔', '🔕', '🎵', '🎶', '🎙', '🎚', '🎛', '🎤', '🎧', '📻', '🎷', '🎸', '🎹', '🎺', '🎻', '🪕', '🥁'],
    'Symbols': ['❤️', '🧡', '💛', '💚', '💙', '💜', '🖤', '🤍', '🤎', '💔', '❣', '💕', '💞', '💓', '💗', '💖', '💘', '💝', '💟', '☮', '✝', '☪', '🕉', '☸', '✡', '🔯', '🕎', '☯', '☦', '🛐', '⛎', '♈', '♉', '♊', '♋', '♌', '♍', '♎', '♏', '♐', '♑', '♒', '♓', '🆔', '⚛', '🉑', '☢', '☣', '📴', '📳', '🈶', '🈚', '🈸', '🈺', '🈷', '✴', '🆚', '💮', '🉐', '㊙', '㊗', '🈴', '🈵', '🈹', '🈲', '🅰', '🅱', '🆎', '🆑', '🅾', '🆘', '❌', '⭕', '🛑', '⛔', '📛', '🚫', '💯', '💢', '♨', '🚷', '🚯', '🚳', '🚱', '🔞', '📵', '🚭', '❗', '❕', '❓', '❔', '‼', '⁉', '🔅', '🔆', '〽', '⚠', '🚸', '🔱', '⚜', '🔰', '♻', '✅', '🈯', '💹', '❇', '✳', '❎', '🌐', '💠', 'Ⓜ', '🌀', '💤', '🏧', '🚾', '♿', '🅿', '🈳', '🈂', '🛂', '🛃', '🛄', '🛅', '🛗', '🧳', '⚧', '♂', '♀'],
  };

  // For custom meme images, replace these with your asset paths
  final List<String> _memeEmojis = [
    '🐸', '🗿', '🤡', '💀', '👽', '🤖', '👻', '👹', '👺', '🤠',
    '🥸', '🤥', '🤢', '🤮', '🤧', '🥵', '🥶', '🥴', '😵', '🤯',
    '🤠', '🥳', '😎', '🤓', '🧐', '😕', '😟', '🙁', '☹️', '😮',
    '😯', '😲', '😳', '🥺', '😦', '😧', '😨', '😰', '😥', '😢',
    '😭', '😱', '😖', '😣', '😞', '😓', '😩', '😫', '🥱', '😤',
    '😡', '😠', '🤬', '😈', '👿', '💩', '🤡', '👹', '👺', '👻',
  ];

  void _onEmojiTap(String emoji) {
    widget.onEmojiSelected(emoji);

    // Add to recent
    if (!_recentEmojis.contains(emoji)) {
      setState(() {
        _recentEmojis.insert(0, emoji);
        if (_recentEmojis.length > 12) _recentEmojis.removeLast();
      });
    }
  }

  List<String> _getFilteredEmojis() {
    final query = _searchController.text.toLowerCase();
    if (query.isEmpty) {
      if (_selectedCategory == 'All') {
        return _emojiCategories.entries
            .where((entry) => entry.key != 'Recent')
            .expand((entry) => entry.value)
            .toSet()
            .toList();
      }
      return _emojiCategories[_selectedCategory] ?? [];
    }
    return _emojiCategories.entries
        .where((entry) => entry.key != 'Recent')
        .expand((entry) => entry.value)
        .where((e) => e.contains(query))
        .toSet()
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 380,
      decoration: const BoxDecoration(
        color: Color(0xFF1a103c),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
          // Drag handle
          Container(
            margin: const EdgeInsets.only(top: 12, bottom: 8),
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.2),
              borderRadius: BorderRadius.circular(2),
            ),
          ),

          // Header with search and close
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.3),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: TextField(
                      controller: _searchController,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: InputDecoration(
                        hintText: 'Search emoji...',
                        hintStyle: TextStyle(color: Colors.white.withOpacity(0.3)),
                        prefixIcon: const Icon(Icons.search, color: Colors.white54, size: 18),
                        border: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: widget.onClose,
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: const Color(0xFF8B5CF6).withOpacity(0.2),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.close, color: Color(0xFF8B5CF6), size: 16),
                  ),
                ),
              ],
            ),
          ),

          // Recent emojis
          if (_searchController.text.isEmpty && _activeTab == 'emoji') ...[
            Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: _recentEmojis.length,
                itemBuilder: (context, index) {
                  return GestureDetector(
                    onTap: () => _onEmojiTap(_recentEmojis[index]),
                    child: Container(
                      width: 40,
                      height: 40,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.03),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      alignment: Alignment.center,
                      child: Text(_recentEmojis[index], style: const TextStyle(fontSize: 22)),
                    ),
                  );
                },
              ),
            ),
            Divider(color: Colors.white.withOpacity(0.05), height: 1),
          ],

          // Category tabs (only for emoji tab)
          if (_activeTab == 'emoji') ...[
            Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: _emojiCategories.keys.length,
                itemBuilder: (context, index) {
                  final cat = _emojiCategories.keys.elementAt(index);
                  final isSelected = _selectedCategory == cat;
                  return GestureDetector(
                    onTap: () => setState(() => _selectedCategory = cat),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
                      decoration: BoxDecoration(
                        color: isSelected ? const Color(0xFF8B5CF6).withOpacity(0.25) : Colors.transparent,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        cat,
                        style: TextStyle(
                          color: isSelected ? const Color(0xFF8B5CF6) : Colors.white.withOpacity(0.4),
                          fontSize: 12,
                          fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],

          // Emoji grid
          Expanded(
            child: _activeTab == 'meme'
                ? _buildMemeGrid()
                : _activeTab == 'emoji'
                    ? _buildEmojiGrid()
                    : _activeTab == 'custom'
                        ? _buildCustomEmojiGrid()
                        : _buildPlaceholder('Coming soon...'),
          ),

          // Bottom tabs
          Container(
            padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: Colors.white.withOpacity(0.06))),
              color: Colors.black.withOpacity(0.2),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _buildBottomTab('emoji', Icons.emoji_emotions_outlined),
                _buildBottomTab('custom', Icons.auto_awesome),
                _buildBottomTab('sticker', Icons.sticky_note_2_outlined),
                _buildBottomTab('gif', Icons.gif_box_outlined),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmojiGrid() {
    final emojis = _getFilteredEmojis();
    return GridView.builder(
      padding: const EdgeInsets.all(8),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 8,
        childAspectRatio: 1.0,
      ),
      itemCount: emojis.length,
      itemBuilder: (context, index) {
        return GestureDetector(
          onTap: () => _onEmojiTap(emojis[index]),
          child: Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(emojis[index], style: const TextStyle(fontSize: 26)),
          ),
        );
      },
    );
  }

  Widget _buildCustomEmojiGrid() {
    final packNames = kLumaCustomEmojiPacks.keys.toList();
    final emojis = kLumaCustomEmojiPacks[_selectedCustomPack] ?? const <String>[];
    return Column(
      children: [
        SizedBox(
          height: 42,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            scrollDirection: Axis.horizontal,
            itemCount: packNames.length,
            separatorBuilder: (_, __) => const SizedBox(width: 6),
            itemBuilder: (context, index) {
              final name = packNames[index];
              final active = name == _selectedCustomPack;
              return GestureDetector(
                onTap: () => setState(() => _selectedCustomPack = name),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    color: active ? const Color(0xFF8B5CF6).withOpacity(0.25) : Colors.white.withOpacity(0.04),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Center(
                    child: Text(name, style: TextStyle(
                      color: active ? const Color(0xFFB99AFF) : Colors.white70,
                      fontSize: 11, fontWeight: active ? FontWeight.w700 : FontWeight.w400,
                    )),
                  ),
                ),
              );
            },
          ),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.all(8),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 6, childAspectRatio: 1,
            ),
            itemCount: emojis.length,
            itemBuilder: (context, index) => GestureDetector(
              onTap: () => widget.onEmojiSelected(lumaEmojiToken(emojis[index])),
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.03),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: LumaAnimatedEmoji(id: lumaEmojiId(emojis[index]), size: 38),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 5),
          child: Text('${packNames.length} Luma packs · ${emojis.length} emojis in this pack · Free for everyone',
            style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 10)),
        ),
      ],
    );
  }

  Widget _buildMemeGrid() {
    return GridView.builder(
      padding: const EdgeInsets.all(8),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 6,
        childAspectRatio: 1.0,
      ),
      itemCount: _memeEmojis.length,
      itemBuilder: (context, index) {
        return GestureDetector(
          onTap: () => _onEmojiTap(_memeEmojis[index]),
          child: Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.03),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(_memeEmojis[index], style: const TextStyle(fontSize: 32)),
          ),
        );
      },
    );
  }

  Widget _buildPlaceholder(String text) {
    return Center(
      child: Text(
        text,
        style: TextStyle(color: Colors.white.withOpacity(0.3), fontSize: 14),
      ),
    );
  }

  Widget _buildBottomTab(String tab, IconData icon) {
    final isActive = _activeTab == tab;
    return GestureDetector(
      onTap: () => setState(() => _activeTab = tab),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: isActive ? Colors.white.withOpacity(0.05) : Colors.transparent,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 20, color: isActive ? const Color(0xFF8B5CF6) : Colors.white.withOpacity(0.4)),
          ],
        ),
      ),
    );
  }
}
