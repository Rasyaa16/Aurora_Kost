import 'package:flutter/material.dart';
import '../core/api_client.dart';

/// Full-screen uncropped photo gallery with zoom-in, zoom-out, pan, and photo navigation.
class RoomPhotoViewerDialog extends StatefulWidget {
  final List<dynamic>? images;
  final int? roomId;
  final String? fallbackImageUrl;
  final bool isAdmin;
  final int initialIndex;
  final String title;

  const RoomPhotoViewerDialog({
    super.key,
    this.images,
    this.roomId,
    this.fallbackImageUrl,
    this.isAdmin = false,
    this.initialIndex = 0,
    this.title = 'Foto Kamar',
  });

  static Future<void> show(
    BuildContext context, {
    required List<dynamic> images,
    int initialIndex = 0,
    String title = 'Foto Kamar',
  }) {
    return showDialog(
      context: context,
      useSafeArea: false,
      barrierColor: Colors.black,
      builder: (_) => RoomPhotoViewerDialog(
        images: images,
        initialIndex: initialIndex,
        title: title,
      ),
    );
  }

  /// Opens full-frame photo viewer for a room card, immediately showing [fallbackImageUrl]
  /// while fetching the room's full image gallery (e.g., Depan & Isi Kamar) in the background.
  static Future<void> showForRoom(
    BuildContext context, {
    required int roomId,
    String title = 'Foto Kamar',
    String? fallbackImageUrl,
    bool isAdmin = false,
  }) {
    return showDialog(
      context: context,
      useSafeArea: false,
      barrierColor: Colors.black,
      builder: (_) => RoomPhotoViewerDialog(
        roomId: roomId,
        fallbackImageUrl: fallbackImageUrl,
        isAdmin: isAdmin,
        title: title,
      ),
    );
  }

  @override
  State<RoomPhotoViewerDialog> createState() => _RoomPhotoViewerDialogState();
}

class _RoomPhotoViewerDialogState extends State<RoomPhotoViewerDialog> {
  static const double _minScale = 0.5;
  static const double _maxScale = 5.0;

  late final PageController _pageCtrl;
  late final TransformationController _transformCtrl;
  late List<dynamic> _images;
  late int _index;
  double _currentScale = 1.0;

  @override
  void initState() {
    super.initState();
    if (widget.images != null && widget.images!.isNotEmpty) {
      _images = List<dynamic>.from(widget.images!);
    } else if (widget.fallbackImageUrl != null && widget.fallbackImageUrl!.isNotEmpty) {
      _images = [
        {'url': widget.fallbackImageUrl, 'alt_text': 'Depan'},
      ];
    } else {
      _images = [];
    }
    _index = _images.isEmpty ? 0 : widget.initialIndex.clamp(0, _images.length - 1);
    _pageCtrl = PageController(initialPage: _index);
    _transformCtrl = TransformationController()
      ..addListener(() {
        final s = _transformCtrl.value.getMaxScaleOnAxis();
        if ((s - _currentScale).abs() > 0.01 && mounted) {
          setState(() => _currentScale = s);
        }
      });

    if (widget.images == null && widget.roomId != null) {
      _loadRoomImages();
    }
  }

  Future<void> _loadRoomImages() async {
    try {
      final path = widget.isAdmin ? '/admin/rooms/${widget.roomId}' : '/public/rooms/${widget.roomId}';
      final resp = await ApiClient.instance.get(path);
      final fetched = (resp['data']?['images'] as List<dynamic>?) ?? [];
      if (mounted && fetched.isNotEmpty) {
        setState(() {
          _images = fetched;
          if (_index >= _images.length) _index = 0;
        });
      }
    } catch (_) {
      // Keep fallback cover image if detail fetch fails
    }
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    _transformCtrl.dispose();
    super.dispose();
  }

  void _setScale(double targetScale) {
    final clamped = targetScale.clamp(_minScale, _maxScale);
    final size = MediaQuery.of(context).size;
    final focalX = size.width / 2;
    final focalY = size.height / 2;
    final matrix = Matrix4.identity()
      ..translateByDouble(focalX, focalY, 0, 1)
      ..scaleByDouble(clamped, clamped, 1, 1)
      ..translateByDouble(-focalX, -focalY, 0, 1);
    setState(() {
      _transformCtrl.value = clamped == 1.0 ? Matrix4.identity() : matrix;
      _currentScale = clamped;
    });
  }

  void _resetZoom() => _setScale(1.0);

  void _zoomIn() => _setScale(_currentScale + 0.5);

  void _zoomOut() => _setScale(_currentScale - 0.5);

  void _toggleTapZoom() {
    if (_currentScale > 1.15) {
      _resetZoom();
    } else {
      _setScale(2.2);
    }
  }

  void _goToPage(int nextIndex) {
    _resetZoom();
    _pageCtrl.animateToPage(
      nextIndex,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final total = _images.length;
    final current = total > 0 ? _images[_index] as Map<String, dynamic> : null;
    final label = ((current?['alt_text'] as String?) ?? '').trim();

    return Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: SafeArea(
        child: Stack(
          children: [
            // Full uncropped image canvas (tap photo or use buttons to zoom)
            Positioned.fill(
              child: total == 0
                  ? const Center(
                      child: Text('Foto kamar belum tersedia.', style: TextStyle(color: Colors.white70)),
                    )
                  : PageView.builder(
                      controller: _pageCtrl,
                      physics: _currentScale > 1.05
                          ? const NeverScrollableScrollPhysics()
                          : const PageScrollPhysics(),
                      itemCount: total,
                      onPageChanged: (i) {
                        _resetZoom();
                        setState(() => _index = i);
                      },
                      itemBuilder: (_, i) {
                        final img = _images[i] as Map<String, dynamic>;
                        return MouseRegion(
                          cursor: _currentScale > 1.15 ? SystemMouseCursors.zoomOut : SystemMouseCursors.zoomIn,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _toggleTapZoom,
                            child: InteractiveViewer(
                              transformationController: i == _index ? _transformCtrl : null,
                              minScale: _minScale,
                              maxScale: _maxScale,
                              boundaryMargin: const EdgeInsets.all(140),
                              child: SizedBox.expand(
                                child: Image.network(
                                  ApiClient.instance.resolveUrl(img['url']?.toString()),
                                  key: ValueKey(img['url']),
                                  fit: BoxFit.contain,
                                  errorBuilder: (_, _, _) => const Center(
                                    child: Icon(Icons.broken_image_outlined, color: Colors.white54, size: 48),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),

            // Top bar with label, counter, and close button
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.black.withValues(alpha: 0.78), Colors.transparent],
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.title,
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15),
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (total > 0)
                            Text(
                              label.isNotEmpty ? '$label • ${_index + 1}/$total (Klik foto untuk zoom)' : 'Foto ${_index + 1}/$total (Klik foto untuk zoom)',
                              style: const TextStyle(color: Colors.white70, fontSize: 12),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close, color: Colors.white),
                      tooltip: 'Tutup',
                    ),
                  ],
                ),
              ),
            ),

            // Left/Right arrows for multi-photo switching
            if (total > 1) ...[
              Positioned(
                left: 10,
                top: 0,
                bottom: 0,
                child: Center(
                  child: CircleAvatar(
                    radius: 20,
                    backgroundColor: Colors.black54,
                    child: IconButton(
                      color: Colors.white,
                      icon: const Icon(Icons.chevron_left),
                      onPressed: _index > 0 ? () => _goToPage(_index - 1) : null,
                    ),
                  ),
                ),
              ),
              Positioned(
                right: 10,
                top: 0,
                bottom: 0,
                child: Center(
                  child: CircleAvatar(
                    radius: 20,
                    backgroundColor: Colors.black54,
                    child: IconButton(
                      color: Colors.white,
                      icon: const Icon(Icons.chevron_right),
                      onPressed: _index < total - 1 ? () => _goToPage(_index + 1) : null,
                    ),
                  ),
                ),
              ),
            ],

            // Bottom zoom controls (works on both mobile touch & desktop mouse)
            if (total > 0)
              Positioned(
                bottom: 16,
                left: 0,
                right: 0,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(color: Colors.white24),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          onPressed: _currentScale > _minScale + 0.05 ? _zoomOut : null,
                          icon: const Icon(Icons.zoom_out, color: Colors.white),
                          tooltip: 'Zoom Out',
                        ),
                        TextButton(
                          onPressed: _resetZoom,
                          child: Text(
                            '${(_currentScale * 100).round()}%',
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                          ),
                        ),
                        IconButton(
                          onPressed: _currentScale < _maxScale - 0.05 ? _zoomIn : null,
                          icon: const Icon(Icons.zoom_in, color: Colors.white),
                          tooltip: 'Zoom In',
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
