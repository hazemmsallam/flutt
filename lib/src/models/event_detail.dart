import 'table_offer.dart';

sealed class HallVideo {
  const HallVideo();

  static final _mp4 = RegExp(r'^/uploads/[a-fA-F0-9]{32}\.mp4$');
  static final _youtubeId = RegExp(r'^[a-zA-Z0-9_-]{11}$');

  static HallVideo? fromHall(Object? hall) {
    if (hall is! Map) return null;
    // An explicit null clears the video, even if an old URL is still present.
    final video = hall.containsKey('video')
        ? hall['video']
        : {'type': 'SERVICE', 'url': hall['videoUrl']};
    return switch (video) {
      {'type': 'SERVICE', 'url': final String path} when _mp4.hasMatch(path) =>
        ServiceVideo._(path),
      {'type': 'YOUTUBE', 'videoId': final String id}
          when _youtubeId.hasMatch(id) =>
        YouTubeVideo._(id),
      _ => null,
    };
  }
}

final class ServiceVideo extends HallVideo {
  const ServiceVideo._(this.path);
  final String path;
}

final class YouTubeVideo extends HallVideo {
  const YouTubeVideo._(this.videoId);
  final String videoId;
}

class EventDetail {
  EventDetail({
    required this.description,
    required this.pricing,
    this.endAt,
    this.imageUrl,
    this.hallImageUrls = const [],
    this.hallVideo,
    this.tables = const [],
  });

  final String description;
  final DateTime? endAt;
  // An omitted field keeps the list poster. An explicit null removes it.
  final String? imageUrl;
  final List<EventPrice> pricing;
  final List<String> hallImageUrls;
  final HallVideo? hallVideo;
  final List<TableOffer> tables;

  // Only accept the hall's public upload paths. Older responses omit them.
  static final _upload =
      RegExp(r'^/uploads/[a-fA-F0-9]{32}\.(?:jpg|png|webp|gif)$');

  static List<String> _hallImages(Object? hall) {
    final raw = hall is Map ? hall['imageUrls'] : null;
    if (raw is! List) return const [];
    return List.unmodifiable(
        raw.whereType<String>().where(_upload.hasMatch).toSet());
  }

  factory EventDetail.fromJson(Map<String, dynamic> json) => EventDetail(
        description: (json['description'] ?? '') as String,
        endAt: DateTime.tryParse(json['endAt']?.toString() ?? '')?.toLocal(),
        imageUrl: json.containsKey('imageUrl')
            ? (json['imageUrl'] as String?)?.trim() ?? ''
            : null,
        hallImageUrls: _hallImages(json['hall']),
        hallVideo: HallVideo.fromHall(json['hall']),
        tables: TableOffer.read(json),
        pricing: (json['pricing'] as List? ?? const [])
            .map((e) => EventPrice.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

/// A section the audience can book, as returned by the event-detail endpoint.
/// Includes the presentation hints (colour, booking mode) and the sectionId
/// the client uses to deep-link straight into that section's seat picker.
class EventPrice {
  EventPrice({
    required this.sectionId,
    required this.sectionName,
    required this.price,
    this.currency,
    this.color,
    this.bookingMode,
    this.capacity,
  });
  final int? sectionId;
  final String sectionName;
  final double price;
  final String? currency;
  final String? color;
  final String? bookingMode; // "SEATED" or "GENERAL_ADMISSION"
  final int? capacity;

  bool get isGeneralAdmission => bookingMode == 'GENERAL_ADMISSION';

  factory EventPrice.fromJson(Map<String, dynamic> json) => EventPrice(
        sectionId: (json['sectionId'] as num?)?.toInt(),
        sectionName: (json['sectionName'] ?? '') as String,
        price: (json['price'] as num?)?.toDouble() ?? 0,
        currency: json['currency'] as String?,
        color: json['color'] as String?,
        bookingMode: json['bookingMode'] as String?,
        capacity: (json['capacity'] as num?)?.toInt(),
      );
}
