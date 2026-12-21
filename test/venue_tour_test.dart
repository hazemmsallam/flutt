import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:ticketing_mobile/src/models/seat_map.dart';
import 'package:ticketing_mobile/src/widgets/venue_tour.dart';

void main() {
  test('tour keeps section IDs in keys only and shows the original names', () {
    final map = SeatMap.fromJson({
      'eventId': 6,
      'sections': [
        {'id': 19, 'name': 'VIP'},
        {'id': 7, 'name': 'VIP'},
        {'id': 5, 'name': 'Class A'},
      ],
      'seats': [
        for (final id in [7, 19])
          {
            'seatId': id + 11,
            'sectionId': id,
            'sectionName': 'VIP',
            'rowLabel': '1',
            'label': '1-1'
          },
        {'seatId': 99, 'sectionName': 'VIP', 'rowLabel': '1', 'label': '1-1'}
      ]
    });
    final layout = jsonDecode(venueTourJson(map));
    expect(layout['sections'].map((s) => s['name']), ['VIP', 'VIP', 'Class A']);
    expect(layout['sections'].map((s) => s['clientKey']),
        ['section:19', 'section:7', 'section:5']);
    expect(layout['seats'].map((s) => s['sectionKey']),
        ['section:7', 'section:19', null]);
    expect(layout['seats'].map((s) => s['rowLabel']), everyElement('1'));
    expect(layout['seats'].map((s) => s['sectionName']), everyElement('VIP'));
    expect(map.sections[0].name, 'VIP');
    expect(map.labels.seat(19, '1-1'), 'VIP · 1-1');
    expect(map.labels.seat(5, '1-1'), '1-1');
  });

  test('Tour preserves seat grouping and omits booking data', () {
    final map = SeatMap.fromJson({
      'eventId': 1,
      'seats': [
        {
          'seatId': 4,
          'label': 'A-2',
          'rowLabel': 'Table 5',
          'sectionId': 3,
          'price': 22
        },
        {'seatId': 5, 'label': 'B-12'}
      ]
    });
    final seats = jsonDecode(venueTourJson(map))['seats'];
    expect(seats[0]['rowLabel'], 'Table 5');
    expect(seats[0]['sectionKey'], 'section:3');
    expect(seats[0].containsKey('price'), isFalse);
    expect(seats[1]['rowLabel'], 'B');
  });
}
