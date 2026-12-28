import 'package:flutter/material.dart';

import '../config.dart';

class EventPoster extends StatelessWidget {
  const EventPoster({super.key, this.imageUrl, this.fit = BoxFit.cover});
  final BoxFit fit;
  final String? imageUrl;
  @override
  Widget build(BuildContext context) {
    if (imageUrl?.isNotEmpty == true) {
      return Image.network(
        resolveEventImage(imageUrl!),
        fit: fit,
        frameBuilder: fit == BoxFit.contain
            ? (context, child, frame, _) =>
                frame == null ? const AspectRatio(aspectRatio: 16 / 9) : child
            : null,
        errorBuilder: (_, __, ___) => const _PosterFallback(),
      );
    }
    return const _PosterFallback();
  }
}

/// Only local uploads need the phone's API origin. Keep CDN signatures intact.
String resolveEventImage(String stored) {
  final value = stored.trim();
  final src = Uri.tryParse(value);
  final base = Uri.parse(Config.baseUrl);
  if (src == null) return value;
  if (!src.hasAuthority) return base.resolveUri(src).toString();
  if (const {'localhost', '127.0.0.1', '::1', '10.0.2.2'}.contains(src.host) &&
      src.path.startsWith('/uploads/')) {
    return base
        .replace(path: src.path, query: src.hasQuery ? src.query : null)
        .toString();
  }
  return src.hasScheme ? value : base.resolveUri(src).toString();
}

class _PosterFallback extends StatelessWidget {
  const _PosterFallback();
  @override
  Widget build(BuildContext context) => Container(
        decoration: const BoxDecoration(
            gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF5B231A), Color(0xFFAA401A), Color(0xFF241D31)],
        )),
        child: const Center(
            child: Icon(Icons.theater_comedy_outlined,
                size: 80, color: Color(0x88FFFFFF))),
      );
}
