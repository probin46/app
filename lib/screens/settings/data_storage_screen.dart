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
  int _downloadBytes = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _measureCache();
  }

  Future<void> _measureCache() async {
    try {
      final cacheDir = await getTemporaryDirectory();
      final docsDir = await getApplicationDocumentsDirectory();
      final downloadsDir = Directory('${docsDir.path}/luma_downloads');
      final cacheSize = await _directoryBytes(cacheDir);
      final downloadsSize = await _directoryBytes(downloadsDir);
      if (mounted) setState(() {
        _cacheBytes = cacheSize;
        _downloadBytes = downloadsSize;
        _error = null;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() {
        _error = 'Could not calculate storage usage. Please try again.';
        _loading = false;
      });
    }
  }

  Future<int> _directoryBytes(Directory dir) async {
    if (!await dir.exists()) return 0;
    var total = 0;
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        try { total += await entity.length(); } catch (_) {}
      }
    }
    return total;
  }

  String _sizeLabel(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  Future<bool> _confirm(String title, String message) async {
    return await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Continue')),
        ],
      ),
    ) ?? false;
  }

  Future<void> _clearCache() async {
    if (!await _confirm('Clear temporary cache?', 'Temporary files will be removed. Downloaded chat media and your chats will remain.')) return;
    setState(() => _loading = true);
    try {
      final dir = await getTemporaryDirectory();
      if (await dir.exists()) {
        await for (final entity in dir.list(followLinks: false)) {
          try { await entity.delete(recursive: true); } catch (_) {}
        }
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Some temporary files could not be removed.');
    } finally {
      await _measureCache();
    }
  }

  Future<void> _clearDownloads() async {
    if (!await _confirm('Delete downloaded media?', 'This removes locally downloaded chat photos, videos and documents. Messages in your chats will not be deleted.')) return;
    setState(() => _loading = true);
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}/luma_downloads');
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {
      if (mounted) setState(() => _error = 'Some downloaded files could not be removed.');
    } finally {
      await _measureCache();
    }
  }

  @override
  Widget build(BuildContext context) {

    return Scaffold(
      appBar: AppBar(title: const Text('Manage Storage')),
      body: ListView(
        children: [
          ListTile(
            leading: const Icon(Icons.cached_outlined),
            title: const Text('Temporary cache'),
            subtitle: Text(_loading ? 'Calculating…' : _sizeLabel(_cacheBytes)),
          ),
          ListTile(
            leading: const Icon(Icons.download_for_offline_outlined),
            title: const Text('Downloaded media'),
            subtitle: Text(_loading ? 'Calculating…' : _sizeLabel(_downloadBytes)),
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline),
            title: const Text('Clear cache'),
            subtitle: const Text('Removes temporary files only.'),
            enabled: !_loading && _cacheBytes > 0,
            onTap: _loading || _cacheBytes == 0 ? null : _clearCache,
          ),
          ListTile(
            leading: const Icon(Icons.delete_sweep_outlined),
            title: const Text('Delete downloaded media'),
            subtitle: const Text('Removes locally downloaded photos, videos and documents. Chats stay safe.'),
            enabled: !_loading && _downloadBytes > 0,
            onTap: _loading || _downloadBytes == 0 ? null : _clearDownloads,
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
        ],
      ),
    );
  }
}
