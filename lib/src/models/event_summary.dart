/// One bookable event from GET /api/events/available.
class EventSummary {
  EventSummary({
    required this.id,
    required this.name,
    required this.category,
    required this.startAt,
    this.endAt,
    required this.status,
    required this.hallName,
    required this.seated,
    this.imageUrl,
    this.tagline,
    this.hallAddress,
    this.googleMapsUrl,
    this.featured = false,
    this.tags = const [],
    this.startingPrice,
    this.currency,
  });

  final int id;
  final String name;
  final String? category;
  final DateTime? startAt;
  final DateTime? endAt;
  final String status;
  final String hallName;
  final bool seated;
  final String? imageUrl;
  final String? tagline;
  final String? hallAddress;
  final String? googleMapsUrl;

  String get locationLabel {
    final address = hallAddress?.trim() ?? '';
    if (address.isNotEmpty && !address.toLowerCase().startsWith('http')) {
      return address;
    }
    return mapsUri == null ? 'Location not provided' : 'View on Google Maps';
  }

  Uri? get mapsUri {
    final address = hallAddress?.trim() ?? '';
    final link = googleMapsUrl?.trim() ?? '';
    final uri = Uri.tryParse(link.isEmpty ? address : link);
    if (uri != null && _googleLocation(uri)) return uri;
    if (address.isEmpty || address.toLowerCase().startsWith('http')) {
      return null;
    }
    return Uri.https(
        'www.google.com', '/maps/search/', {'api': '1', 'query': address});
  }

  String shareText(String date) => [
        name,
        date,
        if (hallName.trim().isNotEmpty) hallName.trim(),
        if (mapsUri != null && locationLabel != hallName.trim()) locationLabel,
        if (mapsUri != null) mapsUri.toString(),
      ].join('\n');
  final bool featured;
  final List<String> tags;
  final double? startingPrice;
  final String? currency;

  factory EventSummary.fromJson(Map<String, dynamic> j) => EventSummary(
        id: j['id'] as int,
        name: (j['name'] ?? '') as String,
        category: j['category'] as String?,
        startAt: _date(j['startAt']),
        endAt: _date(j['endAt']),
        status: (j['status'] ?? '') as String,
        hallName: (j['hallName'] ?? '') as String,
        seated: (j['seated'] ?? false) as bool,
        imageUrl: j['imageUrl'] as String?,
        tagline: j['tagline'] as String?,
        hallAddress: j['hallAddress'] as String?,
        googleMapsUrl: j['googleMapsUrl'] as String?,
        featured: j['featured'] == true,
        tags:
            (j['tags'] as List? ?? const []).map((e) => e.toString()).toList(),
        startingPrice: (j['startingPrice'] as num?)?.toDouble(),
        currency: j['currency'] as String?,
      );
}

DateTime? _date(dynamic v) =>
    v == null ? null : DateTime.tryParse(v.toString())?.toLocal();

bool eventHasEnded(DateTime? endAt, [DateTime? now]) =>
    endAt != null && !endAt.isAfter(now ?? DateTime.now());

bool _googleLocation(Uri uri) {
  if (uri.scheme != 'https' || uri.userInfo.isNotEmpty || uri.hasPort) {
    return false;
  }
  final path = uri.path;
  if (uri.host == 'maps.app.goo.gl') {
    return RegExp(r'^/[\w-]+/?$').hasMatch(path);
  }
  if (uri.host == 'goo.gl') return RegExp(r'^/maps/[\w-]+/?$').hasMatch(path);
  if (!RegExp(r'^(www\.|maps\.)?google\.(com|jo)$').hasMatch(uri.host)) {
    return false;
  }
  return path.startsWith('/maps/') && path.length > 6 ||
      uri.query.isNotEmpty &&
          (path == '/maps' ||
              path == '/maps/' ||
              uri.host.startsWith('maps.') && (path.isEmpty || path == '/'));
}
