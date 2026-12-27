import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';

/// Hall gallery playback is interactive. Projected stadium boards are display-only.
class YouTubePlayer extends StatefulWidget {
  const YouTubePlayer({
    super.key,
    required this.videoId,
    this.stadiumScreen = false,
  });

  final String videoId;
  final bool stadiumScreen;
  static const _channel = MethodChannel('ticketing/youtube');

  static Future<void> _copyLink(BuildContext context, String videoId) async {
    final url = Uri.https('www.youtube.com', '/watch', {'v': videoId});
    var message = 'Video link copied';
    try {
      await Clipboard.setData(ClipboardData(text: url.toString()));
    } on MissingPluginException {
      message = 'Could not copy the video link';
    } on PlatformException {
      message = 'Could not copy the video link';
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  static Future<void> openExternal(BuildContext context, String videoId) async {
    try {
      await _channel.invokeMethod<void>('openExternal', {'videoId': videoId});
    } on MissingPluginException {
      if (context.mounted) _offerCopy(context, videoId);
    } on PlatformException {
      if (context.mounted) _offerCopy(context, videoId);
    }
  }

  static void _offerCopy(BuildContext context, String videoId) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: const Text('Could not open YouTube'),
        action: SnackBarAction(
            label: 'Copy link', onPressed: () => _copyLink(context, videoId)),
      ));
  }

  @override
  State<YouTubePlayer> createState() => _YouTubePlayerState();
}

class _YouTubePlayerState extends State<YouTubePlayer> {
  late final Future<bool> _supported = _canEmbed();

  // Some host applications have not registered the Android view yet.
  Future<bool> _canEmbed() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      return await YouTubePlayer._channel
              .invokeMethod<bool>('isSupported')
              .timeout(const Duration(seconds: 3), onTimeout: () => false) ==
          true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Widget _player(BuildContext context, BoxConstraints space) {
    return FutureBuilder<bool>(
      future: _supported,
      builder: (_, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const CircularProgressIndicator(color: AppColors.orange);
        }
        if (snapshot.data != true) {
          return const Text('Open in YouTube to watch this video.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white));
        }
        // Keep the whole embedded viewport (including YouTube's own controls)
        // visible within the original tile, also on narrow phones.
        final width =
            math.max(360.0, math.min(space.maxWidth, space.maxHeight * 16 / 9));
        return FittedBox(
            fit: BoxFit.contain,
            child: SizedBox(
              width: width,
              height: width * 9 / 16,
              child: AndroidView(
                viewType: 'ticketing-youtube',
                creationParams: {
                  'videoId': widget.videoId,
                  if (widget.stadiumScreen) 'stadiumScreen': true,
                },
                creationParamsCodec: const StandardMessageCodec(),
              ),
            ));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final player = Center(child: LayoutBuilder(builder: _player));
    if (!widget.stadiumScreen) return player;
    // Keep gestures on the seating map, even when they start on the screen.
    return ExcludeFocus(
      child: ExcludeSemantics(child: IgnorePointer(child: player)),
    );
  }
}
