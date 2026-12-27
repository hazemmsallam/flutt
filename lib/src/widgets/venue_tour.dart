import 'dart:convert';
import 'dart:ui' show Offset;
import '../models/seat_map.dart';

String venueTourJson(SeatMap map) {
  // WebView limits each message to 4 Mi characters. Preserve fractional coordinates.
  num compact(double value) =>
      value == value.truncate() ? value.toInt() : value;
  List<Map<String, double>> points(List<Offset> values) => [
        for (final p in values) {'x': p.dx, 'y': p.dy}
      ];
  return jsonEncode({
    if (map.viewerConfig != null) 'viewerConfig': map.viewerConfig,
    if (map.tables.any((t) => t.viewerData?['stadiumMedia'] != null)) ...{
      'supportsStadiumVideo': true,
      'supportsInlineScreen': true,
      'screenAutoplay': true
    },
    if (map.isStadium) 'hallType': 'STADIUM',
    'venueStyle': map.venueStyle,
    'layoutWidth': map.layoutWidth,
    'layoutHeight': map.layoutHeight,
    'stagePoints': points(map.stagePoints),
    'sections': [
      for (final s in map.sections)
        {
          'clientKey': 'section:${s.id}',
          'name': map.sectionLabel(s),
          'color': s.color ?? '#507bb8',
          'points': points(s.points),
        }
    ],
    'seats': [
      for (final s in map.seats)
        {
          'seatId': s.id,
          'label': s.label,
          'rowLabel': s.rowLabel ?? s.label.replaceFirst(RegExp(r'-\d+$'), ''),
          // The viewer selects by seatId and displays label, never seatNumber.
          'sectionName': s.sectionName,
          'sectionKey': s.sectionId == null ? null : 'section:${s.sectionId}',
          'layoutX': compact(s.x),
          'layoutY': compact(s.y),
          'layoutWidth': compact(s.w),
          'layoutHeight': compact(s.h),
          'rotationDegrees': compact(s.rotation),
        }
    ],
    if (map.offers.isNotEmpty)
      'tables': [
        for (final t in map.offers)
          {
            'tableId': t.id,
            'sectionId': t.sectionId,
            'label': t.label,
            'guestCapacity': t.guests,
            'seatIds': t.seatIds,
          }
      ],
    'layoutObjects': [
      for (final t in map.tables)
        {
          if (t.id != null) 'id': t.id,
          'objectType': t.objectType,
          'shape': t.viewerShape ?? t.shape.name.toUpperCase(),
          if (t.viewerData != null) 'viewerData': t.viewerData,
          'label': t.label,
          'layoutX': t.x,
          'layoutY': t.y,
          'layoutZ': t.z,
          'layoutWidth': t.w,
          'layoutDepth': t.d,
          'objectHeight': t.height,
          'rotationDegrees': t.rotation,
        }
    ],
  });
}
