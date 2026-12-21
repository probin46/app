import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import '../../providers/settings_provider.dart';

class DataStorageScreen extends StatelessWidget {
  const DataStorageScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settingsProvider = Provider.of<SettingsProvider>(context);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        title: const Text('Storage and Data'),
        backgroundColor: theme.scaffoldBackgroundColor,
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          _sectionTitle(theme, 'MEDIA AUTO-DOWNLOAD'),
          _switchTile(
            theme,
            title: 'Photos',
            subtitle: 'Auto-download photos',
            value: settingsProvider.autoDownloadMedia,
            onChanged: (v) =>
                settingsProvider.setAutoDownloadMedia(v),
          ),
          _switchTile(
            theme,
            title: 'Documents',
            subtitle: 'Auto-download documents',
            value: settingsProvider.autoDownloadDocuments,
            onChanged: (v) =>
                settingsProvider.setAutoDownloadDocuments(v),
          ),

          Divider(height: 0.5, color: theme.dividerColor),

          _sectionTitle(theme, 'STORAGE USAGE'),
          _listTile(
            theme,
            icon: Icons.folder_outlined,
            title: 'Manage Storage',
            subtitle: 'View and free up space',
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const _ManageStorageScreen()),
            ),
          ),

          Divider(height: 0.5, color: theme.dividerColor),

          _sectionTitle(theme, 'GALLERY'),
          _switchTile(
            theme,
            title: 'Save to Gallery',
            subtitle: 'Save media to device gallery',
            value: settingsProvider.saveToGallery,
            onChanged: (v) => settingsProvider.setSaveToGallery(v),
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

  Widget _switchTile(
    ThemeData theme, {
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SwitchListTile(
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
      value: value,
      onChanged: onChanged,
      activeColor: theme.colorScheme.primary,
    );
  }

  Widget _listTile(
    ThemeData theme, {
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return ListTile(
      leading: Icon(
        icon,
        color: theme.colorScheme.onSurface.withOpacity(0.75),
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
      trailing: Icon(
        Icons.chevron_right,
        color: theme.colorScheme.onSurface.withOpacity(0.35),
        size: 20,
      ),
      onTap: onTap,
    );
  }
}

class _ManageStorageScreen extends StatefulWidget {
  const _ManageStorageScreen();

  @override
  State<_ManageStorageScreen> createState() => _ManageStorageScreenState();
}

class _ManageStorageScreenState extends State<_ManageStorageScreen> {
  bool _loading = true;
  int _cacheBytes = 0;

  @override
  void initState() {
    super.initState();
    _measureCache();
  }

  Future<void> _measureCache() async {
    try {
      final dir = await getTemporaryDirectory();
      var total = 0;
      if (await dir.exists()) {
        await for (final entity in dir.list(recursive: true, followLinks: false)) {
          if (entity is File) {
            try { total += await entity.length(); } catch (_) {}
          }
        }
      }
      if (mounted) setState(() { _cacheBytes = total; _loading = false; });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _clearCache() async {
    setState(() => _loading = true);
    try {
      final dir = await getTemporaryDirectory();
      if (await dir.exists()) {
        await for (final entity in dir.list(followLinks: false)) {
          try { await entity.delete(recursive: true); } catch (_) {}
        }
      }
    } finally {
      await _measureCache();
    }
  }

  @override
  Widget build(BuildContext context) {
    final mb = (_cacheBytes / (1024 * 1024)).toStringAsFixed(1);
    return Scaffold(
      appBar: AppBar(title: const Text('Manage Storage')),
      body: ListView(
        children: [
          ListTile(
            leading: const Icon(Icons.cached_outlined),
            title: const Text('Temporary cache'),
            subtitle: Text(_loading ? 'Calculating…' : '$mb MB'),
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline),
            title: const Text('Clear cache'),
            subtitle: const Text('Removes temporary files. Your chats and account are kept.'),
            enabled: !_loading,
            onTap: _loading ? null : _clearCache,
          ),
        ],
      ),
    );
  }
}
