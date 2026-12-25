import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/settings_provider.dart';

const List<String> _wallpaperPresets = [
  'color:FFDCE8C8', 'color:FFC9E4F5', 'color:FFF3E1D3', 'color:FFE6DAF2',
  'color:FF0E1621', 'color:FF1B2B24', 'color:FF2A2438', 'color:FF101010',
  'grad:FF74EBD5,FF9FACE6', 'grad:FFFF9A9E,FFFAD0C4',
  'grad:FF141E30,FF243B55', 'grad:FF0F2027,FF2C5364',
];

class AppearanceScreen extends StatelessWidget {
  const AppearanceScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settingsProvider = Provider.of<SettingsProvider>(context);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        title: const Text('Appearance'),
        backgroundColor: theme.scaffoldBackgroundColor,
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          _sectionTitle(theme, 'THEME'),

          _ThemeOption(
            title: 'Light',
            subtitle: 'Clean and bright',
            icon: Icons.wb_sunny_outlined,
            isSelected: settingsProvider.themeMode == ThemeMode.light,
            onTap: () => settingsProvider.setThemeMode(ThemeMode.light),
          ),
          _ThemeOption(
            title: 'Dark',
            subtitle: 'Easy on the eyes',
            icon: Icons.nights_stay_outlined,
            isSelected: settingsProvider.themeMode == ThemeMode.dark,
            onTap: () => settingsProvider.setThemeMode(ThemeMode.dark),
          ),
          _ThemeOption(
            title: 'System Default',
            subtitle: 'Follows your device settings',
            icon: Icons.settings_suggest_outlined,
            isSelected: settingsProvider.themeMode == ThemeMode.system,
            onTap: () => settingsProvider.setThemeMode(ThemeMode.system),
          ),

          Divider(height: 0.5, color: theme.dividerColor),

          _sectionTitle(theme, 'PREVIEW'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: theme.colorScheme.onSurface.withOpacity(0.03),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 24,
                    backgroundColor:
                        theme.colorScheme.primary.withOpacity(0.15),
                    child: Icon(
                      Icons.person,
                      color: theme.colorScheme.primary,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'John Doe',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Hey, how are you?',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurface
                                .withOpacity(0.55),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    '2:30 PM',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color:
                          theme.colorScheme.onSurface.withOpacity(0.4),
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          ),


          Divider(height: 0.5, color: theme.dividerColor),
          _sectionTitle(theme, 'DEFAULT CHAT WALLPAPER'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Text(
              'Applied to every chat that does not have its own custom wallpaper.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface.withOpacity(0.6),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: _wallpaperPresets.map((value) {
                final selected = settingsProvider.defaultWallpaper == value;
                final colors = value.startsWith('color:')
                    ? [Color(int.parse(value.substring(6), radix: 16))]
                    : value.substring(5).split(',').map((v) => Color(int.parse(v, radix: 16))).toList();
                return InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => settingsProvider.setDefaultWallpaper(value),
                  child: Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: colors.length == 1 ? colors.first : null,
                      gradient: colors.length > 1 ? LinearGradient(colors: colors) : null,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: selected ? theme.colorScheme.primary : theme.dividerColor,
                        width: selected ? 3 : 1,
                      ),
                    ),
                    child: selected
                        ? Icon(Icons.check, color: colors.length == 1 && colors.first.computeLuminance() > 0.55 ? Colors.black : Colors.white)
                        : null,
                  ),
                );
              }).toList(),
            ),
          ),
          if (settingsProvider.defaultWallpaper != null)
            ListTile(
              leading: const Icon(Icons.wallpaper_outlined),
              title: const Text('Remove default wallpaper'),
              subtitle: const Text('Custom wallpapers on individual chats will stay unchanged.'),
              onTap: () => settingsProvider.setDefaultWallpaper(null),
            ),

          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Widget _sectionTitle(ThemeData theme, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: theme.colorScheme.onSurface.withOpacity(0.55),
          letterSpacing: 0.6,
        ),
      ),
    );
  }
}

class _ThemeOption extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final bool isSelected;
  final VoidCallback onTap;

  const _ThemeOption({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return ListTile(
      leading: Icon(
        icon,
        color: isSelected
            ? theme.colorScheme.primary
            : theme.colorScheme.onSurface.withOpacity(0.6),
      ),
      title: Text(
        title,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(
          fontSize: 13,
          color: theme.colorScheme.onSurface.withOpacity(0.55),
        ),
      ),
      trailing: isSelected
          ? Icon(Icons.check_circle, color: theme.colorScheme.primary)
          : Icon(
              Icons.radio_button_unchecked,
              color: theme.colorScheme.onSurface.withOpacity(0.3),
            ),
      onTap: onTap,
    );
  }
}
