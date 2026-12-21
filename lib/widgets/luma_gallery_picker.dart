import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

/// Shared Luma gallery picker. Returns the selected device asset without
/// copying it into app storage; callers can read [AssetEntity.originFile].
Future<AssetEntity?> showLumaGalleryPicker(
  BuildContext context, {
  String title = 'Choose photo',
  bool allowVideos = false,
}) {
  return Navigator.of(context).push<AssetEntity>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => _LumaGalleryPickerScreen(
        title: title,
        allowVideos: allowVideos,
      ),
    ),
  );
}

class _LumaGalleryPickerScreen extends StatefulWidget {
  final String title;
  final bool allowVideos;

  const _LumaGalleryPickerScreen({
    required this.title,
    required this.allowVideos,
  });

  @override
  State<_LumaGalleryPickerScreen> createState() => _LumaGalleryPickerScreenState();
}

class _LumaGalleryPickerScreenState extends State<_LumaGalleryPickerScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs =
      TabController(length: widget.allowVideos ? 2 : 1, vsync: this);
  bool? _hasAccess;

  @override
  void initState() {
    super.initState();
    _requestPermission();
  }

  Future<void> _requestPermission() async {
    final permission = await PhotoManager.requestPermissionExtend();
    if (mounted) setState(() => _hasAccess = permission.hasAccess);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tabs = widget.allowVideos
        ? const [Tab(text: 'Photos'), Tab(text: 'Videos')]
        : null;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        bottom: tabs == null ? null : TabBar(controller: _tabs, tabs: tabs),
      ),
      body: _hasAccess == null
          ? const Center(child: CircularProgressIndicator())
          : _hasAccess == false
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.photo_library_outlined, size: 44),
                        const SizedBox(height: 12),
                        const Text(
                          'Allow Luma Chat to access your photos to continue.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: PhotoManager.openSetting,
                          child: const Text('Open settings'),
                        ),
                        TextButton(
                          onPressed: _requestPermission,
                          child: const Text('Try again'),
                        ),
                      ],
                    ),
                  ),
                )
              : widget.allowVideos
                  ? TabBarView(
                      controller: _tabs,
                      children: const [
                        _LumaGalleryGrid(type: RequestType.image),
                        _LumaGalleryGrid(type: RequestType.video),
                      ],
                    )
                  : const _LumaGalleryGrid(type: RequestType.image),
    );
  }
}

class _LumaGalleryGrid extends StatefulWidget {
  final RequestType type;
  const _LumaGalleryGrid({required this.type});

  @override
  State<_LumaGalleryGrid> createState() => _LumaGalleryGridState();
}

class _LumaGalleryGridState extends State<_LumaGalleryGrid> {
  static const int _pageSize = 72;
  final ScrollController _scroll = ScrollController();
  final List<AssetEntity> _assets = [];
  AssetPathEntity? _album;
  int _page = 0;
  bool _loading = false;
  bool _hasMore = true;
  bool _ready = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _loadInitial();
  }

  void _onScroll() {
    if (_scroll.hasClients &&
        _scroll.position.pixels >= _scroll.position.maxScrollExtent - 420) {
      _loadMore();
    }
  }

  Future<void> _loadInitial() async {
    try {
      final albums = await PhotoManager.getAssetPathList(
        onlyAll: true,
        type: widget.type,
      );
      if (albums.isEmpty) {
        if (mounted) setState(() => _ready = true);
        return;
      }
      _album = albums.first;
      await _loadMore();
      if (mounted) setState(() => _ready = true);
    } catch (error) {
      if (mounted) setState(() {
        _error = error;
        _ready = true;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || !_hasMore || _album == null) return;
    _loading = true;
    try {
      final next = await _album!.getAssetListPaged(
        page: _page,
        size: _pageSize,
      );
      if (next.length < _pageSize) _hasMore = false;
      _page++;
      if (mounted) setState(() => _assets.addAll(next));
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      _loading = false;
      if (mounted && !_ready) setState(() => _ready = true);
    }
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _previewAsset(AssetEntity asset) async {
    final useAsset = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _LumaGalleryPreview(asset: asset),
      ),
    );
    if (useAsset == true && mounted) {
      Navigator.of(context).pop(asset);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Could not load your gallery.'),
            TextButton(
              onPressed: () => setState(() {
                _error = null;
                _ready = false;
                _assets.clear();
                _album = null;
                _page = 0;
                _hasMore = true;
                _loadInitial();
              }),
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }
    if (_assets.isEmpty) {
      return Center(
        child: Text(widget.type == RequestType.video
            ? 'No videos found'
            : 'No photos found'),
      );
    }
    return GridView.builder(
      controller: _scroll,
      padding: const EdgeInsets.all(3),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 3,
        mainAxisSpacing: 3,
      ),
      itemCount: _assets.length + (_hasMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == _assets.length) {
          return const Center(
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          );
        }
        final asset = _assets[index];
        return _LumaGalleryTile(
          key: ValueKey(asset.id),
          asset: asset,
          onTap: () => _previewAsset(asset),
        );
      },
    );
  }
}

class _LumaGalleryTile extends StatefulWidget {
  final AssetEntity asset;
  final VoidCallback onTap;

  const _LumaGalleryTile({
    super.key,
    required this.asset,
    required this.onTap,
  });

  @override
  State<_LumaGalleryTile> createState() => _LumaGalleryTileState();
}

class _LumaGalleryTileState extends State<_LumaGalleryTile> {
  late final Future<Uint8List?> _thumbnail =
      widget.asset.thumbnailDataWithSize(const ThumbnailSize.square(300));

  @override
  Widget build(BuildContext context) {
    final isVideo = widget.asset.type == AssetType.video;
    return GestureDetector(
      onTap: widget.onTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          FutureBuilder<Uint8List?>(
            future: _thumbnail,
            builder: (context, snapshot) => snapshot.data == null
                ? Container(color: Theme.of(context).colorScheme.surfaceContainerHighest)
                : Image.memory(snapshot.data!, fit: BoxFit.cover),
          ),
          if (isVideo)
            const Positioned(
              right: 7,
              bottom: 7,
              child: Icon(Icons.play_circle_fill, color: Colors.white, size: 24),
            ),
        ],
      ),
    );
  }
}

class _LumaGalleryPreview extends StatelessWidget {
  final AssetEntity asset;

  const _LumaGalleryPreview({required this.asset});

  @override
  Widget build(BuildContext context) {
    final isVideo = asset.type == AssetType.video;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(isVideo ? 'Preview video' : 'Preview photo'),
      ),
      body: Center(
        child: FutureBuilder<File?>(
          future: asset.originFile,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const CircularProgressIndicator();
            }
            final file = snapshot.data;
            if (file == null) {
              return const Icon(Icons.broken_image_outlined,
                  color: Colors.white70, size: 56);
            }
            return InteractiveViewer(
              child: Image.file(file, fit: BoxFit.contain),
            );
          },
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white54),
                  ),
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Cancel'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(isVideo ? 'Use video' : 'Use photo'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
