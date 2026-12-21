import 'package:flutter/material.dart';

import '../models/event_detail.dart';
import '../theme/app_theme.dart';
import 'venue_video.dart';
import 'youtube_video.dart';

/// A compact preview. Opening the player or the photo viewer leaves the
/// ticket selection and scroll position on the event page intact.
class HallGallery extends StatefulWidget {
  const HallGallery({
    super.key,
    required this.hallName,
    required this.imageUrls,
    this.video,
  });

  final String hallName;
  final List<String> imageUrls;
  final HallVideo? video;

  @override
  State<HallGallery> createState() => _HallGalleryState();
}

class _HallGalleryState extends State<HallGallery> {
  bool _playing = false;
  final _inline = GlobalKey<_InlinePlayerState>();
  void _close() => setState(() => _playing = false);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Opening the seat map or another route must not leave a hidden player running.
    if (ModalRoute.isCurrentOf(context) == false) _playing = false;
  }

  @override
  void didUpdateWidget(HallGallery oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.video != widget.video) _playing = false;
  }

  @override
  Widget build(BuildContext context) {
    final video = widget.video;
    final imageUrls = widget.imageUrls;
    final hallName = widget.hallName;
    final total = imageUrls.length;
    if (total == 0 && video == null) return const SizedBox.shrink();
    final visible = total.clamp(0, video == null ? 4 : 2);
    void photos(int index) =>
        Navigator.of(context).push(MaterialPageRoute<void>(
            fullscreenDialog: true,
            builder: (_) => _PhotoViewer(
                hallName: hallName, imageUrls: imageUrls, initialPage: index)));

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Divider(height: 1, color: Colors.white12),
      SizedBox(
          height: 48,
          child: Row(children: [
            if (_playing && video != null) ...[
              Expanded(
                  child: video is YouTubeVideo
                      ? Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton(
                            onPressed: () => YouTubePlayer.openExternal(
                                context, video.videoId),
                            style: TextButton.styleFrom(
                                foregroundColor: AppColors.orange),
                            child: const FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text('Open in YouTube')),
                          ))
                      : const Text('Venue video',
                          maxLines: 1, overflow: TextOverflow.ellipsis)),
              if (total > 0)
                IconButton(
                    tooltip: 'All photos',
                    onPressed: () => photos(0),
                    icon: const Icon(Icons.photo_library_outlined)),
              IconButton(
                  tooltip: 'Full screen',
                  onPressed: () => _inline.currentState?._toggle(),
                  icon: const Icon(Icons.fullscreen, color: AppColors.orange)),
              IconButton(
                  tooltip: 'Close video',
                  onPressed: _close,
                  icon: const Icon(Icons.close)),
            ] else ...[
              const Expanded(
                  child: Text('Inside the venue',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 16))),
              if (total > 1)
                TextButton(
                    onPressed: () => photos(0),
                    style: TextButton.styleFrom(
                        padding: const EdgeInsetsDirectional.only(start: 8),
                        foregroundColor: AppColors.orange),
                    child: const Row(mainAxisSize: MainAxisSize.min, children: [
                      Text('All photos'),
                      SizedBox(width: 3),
                      Icon(Icons.north_east, size: 15),
                    ])),
            ],
          ])),
      LayoutBuilder(
          builder: (_, constraints) => SizedBox(
                height: (constraints.maxWidth * .27).clamp(80.0, 114.0),
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (video != null)
                        Expanded(
                          flex: visible == 1 ? 3 : 4,
                          child: _playing
                              ? _InlinePlayer(
                                  key: _inline,
                                  video: video,
                                  hallName: hallName,
                                  onClose: _close)
                              : _PreviewTile(
                                  url: switch (video) {
                                    YouTubeVideo(:final videoId) =>
                                      'https://i.ytimg.com/vi/$videoId/hqdefault.jpg',
                                    ServiceVideo() => imageUrls.lastOrNull,
                                  },
                                  label: 'Play venue video',
                                  videoLabel: video is YouTubeVideo
                                      ? 'YouTube'
                                      : 'Video',
                                  onTap: () => setState(() => _playing = true),
                                ),
                        ),
                      for (var i = 0; i < visible; i++) ...[
                        if (i != 0 || video != null) const SizedBox(width: 6),
                        Expanded(
                          flex: 2,
                          child: _PreviewTile(
                            url: imageUrls[i],
                            label: 'Open photo ${i + 1} of $total',
                            remaining: i == visible - 1 && total > visible
                                ? total - i
                                : 0,
                            onTap: () => photos(i),
                          ),
                        ),
                      ],
                    ]),
              )),
    ]);
  }
}

/// Keep one decoder/WebView alive when moving between the page and its overlay.
class _InlinePlayer extends StatefulWidget {
  const _InlinePlayer(
      {super.key,
      required this.video,
      required this.hallName,
      required this.onClose});
  final HallVideo video;
  final String hallName;
  final VoidCallback onClose;

  @override
  State<_InlinePlayer> createState() => _InlinePlayerState();
}

class _InlinePlayerState extends State<_InlinePlayer> {
  final _portal = OverlayPortalController();
  final _playerKey = GlobalKey();
  bool _full = false;
  ScrollPosition? _scroll;

  Size? _viewport;
  Size? _sizeBeforeFullScreen;
  bool _repositioning = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final viewport = MediaQuery.sizeOf(context);
    if (_viewport != viewport) {
      if (_viewport != null && !_full) _reveal();
      _viewport = viewport;
    }
    final position = Scrollable.maybeOf(context)?.position;
    if (_scroll != position) {
      _scroll?.removeListener(_checkVisibility);
      _scroll = position;
      _scroll?.addListener(_checkVisibility);
    }
  }

  @override
  void dispose() {
    _scroll?.removeListener(_checkVisibility);
    super.dispose();
  }

  void _checkVisibility() {
    if (_full || _repositioning) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _full || _repositioning) return;
      final box = context.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize || !box.attached) return;
      final top = box.localToGlobal(Offset.zero).dy;
      if (top + box.size.height <= 0 ||
          top >= MediaQuery.sizeOf(context).height) {
        widget.onClose();
      }
    });
  }

  void _reveal() {
    _repositioning = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (mounted && !_full) {
        await Scrollable.ensureVisible(context,
            alignment: .35,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut);
      }
      _repositioning = false;
    });
  }

  void _toggle() {
    setState(() => _full = !_full);
    if (_full) {
      _sizeBeforeFullScreen = _viewport;
      _portal.show();
    } else {
      _portal.hide();
      if (_viewport != _sizeBeforeFullScreen) _reveal();
    }
  }

  Widget _surface() => KeyedSubtree(
      key: _playerKey,
      child: switch (widget.video) {
        ServiceVideo(:final path) => VenueVideo(path: path),
        YouTubeVideo(:final videoId) => YouTubePlayer(videoId: videoId),
      });

  Widget _player() {
    final video = widget.video;
    return ColoredBox(
      color: Colors.black,
      child: Column(children: [
        Row(children: [
          Expanded(
              child: video is YouTubeVideo
                  ? Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton(
                        onPressed: () =>
                            YouTubePlayer.openExternal(context, video.videoId),
                        style: TextButton.styleFrom(
                            foregroundColor: AppColors.orange),
                        child: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child:
                                Row(mainAxisSize: MainAxisSize.min, children: [
                              Text('Open in YouTube'),
                              SizedBox(width: 5),
                              Icon(Icons.open_in_new, size: 16),
                            ])),
                      ))
                  : Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Text(
                          widget.hallName.isEmpty
                              ? 'Venue video'
                              : widget.hallName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              color: Colors.white)))),
          IconButton(
              tooltip: 'Exit full screen',
              onPressed: _toggle,
              icon: const Icon(Icons.fullscreen_exit, color: Colors.white)),
          IconButton(
              tooltip: 'Close video',
              onPressed: widget.onClose,
              icon: const Icon(Icons.close, color: Colors.white)),
        ]),
        Expanded(child: _surface()),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_full,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _full) _toggle();
      },
      child: OverlayPortal(
        controller: _portal,
        overlayChildBuilder: (_) => Positioned.fill(
            child: Material(
                color: Colors.black, child: SafeArea(child: _player()))),
        child: _full
            ? const SizedBox.expand()
            : ColoredBox(
                key: const ValueKey('venue-video-slot'),
                color: Colors.black,
                child: _surface()),
      ),
    );
  }
}

class _PreviewTile extends StatelessWidget {
  const _PreviewTile(
      {required this.url,
      required this.label,
      required this.onTap,
      this.videoLabel,
      this.remaining = 0});
  final String? url;
  final String label;
  final String? videoLabel;
  final int remaining;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final video = videoLabel != null;
    return Semantics(
      container: true,
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: AppColors.raised,
        clipBehavior: Clip.antiAlias,
        borderRadius: BorderRadius.circular(13),
        child: Stack(fit: StackFit.expand, children: [
          if (url != null)
            Image.network(url!,
                fit: BoxFit.cover,
                cacheWidth: video ? 640 : 360,
                errorBuilder: (_, __, ___) => video || remaining > 0
                    ? const SizedBox.shrink()
                    : const Center(
                        child: Icon(Icons.broken_image_outlined,
                            color: AppColors.muted))),
          if (video) ...[
            const DecoratedBox(
                decoration: BoxDecoration(
                    gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.black12, Colors.black54]))),
            const Center(
                child: CircleAvatar(
                    radius: 18,
                    backgroundColor: Colors.white,
                    child: Icon(Icons.play_arrow_rounded,
                        size: 28, color: Colors.black))),
            PositionedDirectional(
                bottom: 6,
                end: 7,
                child: Text(videoLabel!,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w700))),
          ] else if (remaining > 0)
            ColoredBox(
                color: Colors.black45,
                child: Center(
                    child: Text('+$remaining',
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w700)))),
          Material(color: Colors.transparent, child: InkWell(onTap: onTap)),
        ]),
      ),
    );
  }
}

class _PhotoViewer extends StatefulWidget {
  const _PhotoViewer(
      {required this.hallName,
      required this.imageUrls,
      required this.initialPage});
  final String hallName;
  final List<String> imageUrls;
  final int initialPage;

  @override
  State<_PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<_PhotoViewer> {
  late int _page = widget.initialPage;
  late final _pages = PageController(initialPage: _page);
  final _zoom = TransformationController();
  bool _zoomed = false;

  @override
  void dispose() {
    _pages.dispose();
    _zoom.dispose();
    super.dispose();
  }

  void _checkZoom() {
    final zoomed = _zoom.value.getMaxScaleOnAxis() > 1.01;
    if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
  }

  void _toggleZoom(Size size) {
    _zoom.value = _zoomed
        ? Matrix4.identity()
        : (Matrix4.identity()
          ..setEntry(0, 0, 2)
          ..setEntry(1, 1, 2)
          ..setEntry(0, 3, -size.width / 2)
          ..setEntry(1, 3, -size.height / 2));
    _checkZoom();
  }

  Widget _photos(BoxFit fit) => PageView.builder(
        controller: _pages,
        physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
        itemCount: widget.imageUrls.length,
        onPageChanged: (page) {
          setState(() => _page = page);
        },
        itemBuilder: (_, index) => Image.network(widget.imageUrls[index],
            fit: fit,
            semanticLabel:
                'Venue photo ${index + 1} of ${widget.imageUrls.length}',
            frameBuilder: (_, child, frame, synchronous) => synchronous
                ? child
                : AnimatedOpacity(
                    opacity: frame == null ? 0 : 1,
                    duration: const Duration(milliseconds: 180),
                    child: child),
            errorBuilder: (_, __, ___) => const Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.broken_image_outlined, color: AppColors.muted),
                    SizedBox(height: 6),
                    Text('Photo unavailable',
                        style: TextStyle(color: AppColors.muted)),
                  ]),
                )),
      );

  @override
  Widget build(BuildContext context) {
    final total = widget.imageUrls.length;
    if (total == 0) return const SizedBox.shrink();
    final counter = '${_page + 1} / $total';

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(children: [
          Row(children: [
            IconButton(
                tooltip: 'Close photos',
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context)),
            Expanded(
                child: Text(
                    widget.hallName.isEmpty ? 'Venue photos' : widget.hallName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w700))),
            Text(counter),
            const SizedBox(width: 16),
          ]),
          Expanded(child: LayoutBuilder(builder: (_, bounds) {
            void toggle() => _toggleZoom(bounds.biggest);
            return Stack(fit: StackFit.expand, children: [
              GestureDetector(
                onDoubleTap: toggle,
                child: InteractiveViewer(
                  transformationController: _zoom,
                  panEnabled: _zoomed,
                  maxScale: 5,
                  onInteractionUpdate: (_) => _checkZoom(),
                  child: _photos(BoxFit.contain),
                ),
              ),
              Positioned(
                bottom: 16,
                right: 16,
                child: IconButton.filledTonal(
                  tooltip: _zoomed ? 'Reset zoom' : 'Zoom in',
                  icon: Icon(_zoomed ? Icons.zoom_out_map : Icons.zoom_in),
                  onPressed: toggle,
                ),
              )
            ]);
          })),
        ]),
      ),
    );
  }
}
