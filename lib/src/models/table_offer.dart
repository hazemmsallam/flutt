/// A whole table is one priced item, regardless of the number of guests,
/// physical seats or barcodes. Layout objects alone never imply availability.
class TableOffer {
  TableOffer.fromJson(Map<String, dynamic> json)
      : id = json['tableId'] as int,
        sectionId = json['sectionId'] as int,
        sectionName = json['sectionName'] as String? ?? '',
        label = json['label'] as String? ?? '',
        guests = json['guestCapacity'] as int,
        seatIds = List<int>.from(json['seatIds'] as List? ?? const []),
        ticketMode = json['ticketMode'] as String,
        price = double.tryParse('${json['price']}'),
        fee = double.tryParse('${json['serviceFee']}') ?? 0,
        available = json['status'] == 'AVAILABLE' &&
            json['ticketMissing'] != true &&
            json['sellingMode'] == 'WHOLE_TABLE';

  final int id, sectionId, guests;
  final String sectionName, label, ticketMode;
  final List<int> seatIds;
  final double? price;
  final double fee;
  final bool available;

  bool get selectable =>
      available &&
      price != null &&
      guests > 0 &&
      (ticketMode == 'PER_TABLE' || ticketMode == 'PER_SEAT');
  bool get perTable => ticketMode == 'PER_TABLE';
  String get name =>
      [if (sectionName.isNotEmpty) sectionName, 'Table $label'].join(' · ');
  String get passes => perTable ? '1 group ticket' : '1 ticket per seat';
  String get party => '$guests guest${guests == 1 ? '' : 's'}';
  double get total => (price ?? 0) + fee;

  static List<TableOffer> read(Map<String, dynamic> json) =>
      (json['tables'] as List? ?? const [])
          .map((row) => TableOffer.fromJson(row as Map<String, dynamic>))
          .toList(growable: false);
}

extension TableTotals on Iterable<TableOffer> {
  int get guests => fold(0, (sum, t) => sum + t.guests);
  double get cost => fold(0.0, (sum, t) => sum + t.total);
}
