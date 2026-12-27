import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';

import '../api/api_client.dart';
import '../diagnostics/diagnostics_log.dart';
import '../models/event_summary.dart';
import '../models/seat_map.dart';
import '../models/booking.dart';
import '../models/table_offer.dart';
import '../widgets/table_options.dart';
import '../widgets/countdown.dart';
import '../widgets/event_end_timer.dart';
import '../widgets/dynamic_venue.dart';
import '../widgets/ticket_plan.dart';
import '../widgets/venue_3d_view.dart';
import '../widgets/section_map_view.dart' show sectionColor, SectionMapView;
import 'payment_confirmation_screen.dart';
import 'payment_methods_screen.dart';

class SeatMapScreen extends StatefulWidget {
  const SeatMapScreen({
    super.key,
    required this.event,
    required this.initialMap,
    required this.api,
    required this.quantities,
    this.initialTableIds = const [],
    this.eventEndAt,
    this.booking,
    this.resuming = false,
  });
  final EventSummary event;
  final DateTime? eventEndAt;
  final SeatMap initialMap;
  final ApiClient api;
  final Map<int, int> quantities;
  final List<int> initialTableIds;
  final Booking? booking;
  final bool resuming;
  @override
  State<SeatMapScreen> createState() => _SeatMapScreenState();
}

class _SeatMapScreenState extends State<SeatMapScreen> with EventEndTimer {
  late SeatMap _map = widget.initialMap;
  late Booking? _booking = widget.booking;
  late Set<int> _held = _ids(_booking);
  late final Set<int> _selected = Set.of(_held);
  late Map<int, TableOffer> _heldTables = {
    for (final t in _booking?.tables ?? const <TableOffer>[]) t.id: t
  };
  late final Set<int> _tableIds = _booking == null
      ? widget.initialTableIds.toSet()
      : _heldTables.keys.toSet();
  bool get _hasTables => _map.offers.isNotEmpty || _heldTables.isNotEmpty;
  // Kept items retain their actual hold price even if the catalog changes.
  TableOffer? _table(int id) => _heldTables[id] ?? _map.offersById[id];
  Iterable<TableOffer> get _selectedTables =>
      _tableIds.map(_table).whereType<TableOffer>();
  Timer? _poll;
  final _view = TransformationController();
  final _viewport = GlobalKey();
  final _remote = GlobalKey<DynamicVenueState>();
  bool _full = false;
  void _focusTable(Rect rect) {
    final size = _viewport.currentContext?.size;
    if (size == null || rect.isEmpty) return;
    final fit = math.min(
      size.width / (rect.width * 1.45),
      size.height / (rect.height * 3.35),
    );
    _zoom(
      math.max(1.0, fit / _view.value.getMaxScaleOnAxis()),
      target: rect.center,
    );
  }

  void _zoom(double factor, {Offset? target}) {
    if (target == null &&
        (_remote.currentState?.camera(factor > 1 ? 'zoomIn' : 'zoomOut') ??
            false)) {
      return;
    }
    final size = _viewport.currentContext?.size;
    if (size == null) return;
    final center = size.center(Offset.zero);
    final point = target ?? _view.toScene(center);
    final scale =
        (_view.value.getMaxScaleOnAxis() * factor).clamp(1.0, 32.0).toDouble();
    final offset = center - point * scale;
    _view.value = Matrix4.identity()
      ..setEntry(0, 0, scale)
      ..setEntry(1, 1, scale)
      ..setEntry(
        0,
        3,
        offset.dx.clamp(size.width * (1 - scale), 0.0).toDouble(),
      )
      ..setEntry(
        1,
        3,
        offset.dy.clamp(size.height * (1 - scale), 0.0).toDouble(),
      );
  }

  void _expand() {
    _view.value = Matrix4.identity();
    setState(() => _full = !_full);
  }

  bool _busy = false, _loading = false, _ended = false, _seatsFailed = false;

  Set<int> _ids(Booking? booking) =>
      booking?.seats.map((s) => s.seatId).whereType<int>().toSet() ?? <int>{};
  DateTime? get _endAt =>
      _booking?.eventEndAt ?? widget.eventEndAt ?? widget.event.endAt;
  bool get _expired =>
      _ended || eventHasEnded(_endAt) || _booking?.hasActiveHold == false;
  // The pricing screen's snapshot predates the hold. Only a later map
  // excludes our tickets from the server's available count.
  late bool _afterHold = widget.resuming;
  late Map<int, int> _heldGa =
      _booking == null ? {} : _bookingAdmission(_booking!, widget.quantities);
  late final Map<int, int> _ga =
      _booking == null ? _admissionOnly(widget.quantities) : Map.of(_heldGa);

  Map<int, int> _admissionOnly(Map<int, int> amounts) => {
        for (final section in _map.sections)
          if (section.isGeneralAdmission && (amounts[section.id] ?? 0) > 0)
            section.id: amounts[section.id]!,
      };

  Map<int, int> _bookingAdmission(Booking booking, Map<int, int> fallback) {
    final lines = <int, int>{};
    for (final line in booking.generalAdmission) {
      final id = line.sectionId;
      if (id != null) lines[id] = (lines[id] ?? 0) + line.quantity;
    }
    return _admissionOnly(lines.isEmpty ? fallback : lines);
  }

  void _acceptHold(Booking booking) {
    _booking = booking;
    _heldTables = {for (final t in booking.tables) t.id: t};
    _tableIds
      ..clear()
      ..addAll(_heldTables.keys);
    _held = _ids(booking);
    _selected
      ..clear()
      ..addAll(_held);
    _heldGa = _bookingAdmission(booking, _ga);
    _ga
      ..clear()
      ..addAll(_heldGa);
    _afterHold = false;
  }

  int _stock(VenueSection section) {
    final own = _heldGa[section.id] ?? 0;
    if (section.price == null) return own;
    final available = math.max(0, section.available);
    final stock = _afterHold ? available + own : math.max(available, own);
    return section.capacity > 0 ? math.min(stock, section.capacity) : stock;
  }

  Map<int, int> get _admissionStock => {
        for (final section in _map.sections)
          if (section.isGeneralAdmission) section.id: _stock(section)
      };

  bool get _hasGa => _map.sections.any((s) => s.isGeneralAdmission);

  bool _canSelectSeat(Seat seat, VenueSection? section) =>
      _held.contains(seat.id) ||
      (seat.selectable &&
          section != null &&
          !section.isGeneralAdmission &&
          section.price != null);

  Map<int, int> get _counts {
    final counts = Map.of(_ga);
    for (final seat in _map.seats) {
      final sectionId = seat.sectionId;
      if (sectionId != null && _selected.contains(seat.id)) {
        counts.update(sectionId, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    return counts;
  }

  int get _limit => _map.maxTicketsPerBooking ?? 0;
  int get _count =>
      _selected.length +
      _ga.values.fold<int>(0, (a, b) => a + b) +
      _selectedTables.guests;
  bool get _complete => !_expired && _count > 0 && _count <= _limit;
  bool get _changed =>
      _heldTables.length != _tableIds.length ||
      !_tableIds.containsAll(_heldTables.keys) ||
      !mapEquals(_heldGa, _ga) ||
      _held.length != _selected.length ||
      !_held.containsAll(_selected);

  bool _serverPlan(SeatMap map) =>
      map.viewerConfig != null &&
      DynamicVenue.supports(map) &&
      (map.hasIndividualSeats ||
          map.offers.isNotEmpty ||
          map.sections.any((s) => s.isGeneralAdmission && s.hasBoundary));

  // A terrace has geometry but no individual seat IDs.
  bool _liveTerraces(SeatMap map) {
    if (map.seats.isNotEmpty || !DynamicVenue.supports(map)) return false;
    for (final object in map.tables) {
      if (object.objectType != 'SEATING_TIERS') continue;
      final settings = object.viewerData?['sections'];
      if (settings is! Map) continue;
      for (final section in map.sections) {
        if (!section.isGeneralAdmission || !section.hasBoundary) continue;
        final tier = settings['section:${section.id}'];
        if (tier is Map && tier['mode'] == 'TERRACE') return true;
      }
    }
    return false;
  }

  String _presentation(SeatMap map) {
    if (!map.complete) return 'waiting for seats';
    if (_serverPlan(map)) return 'server ${map.viewerConfig!['defaultMode']}';
    if (map.seats.isEmpty && map.offers.isEmpty) {
      return _liveTerraces(map) ? 'live 3D terraces' : '2D sections';
    }
    if (!map.seatMap3d) return map.offers.isEmpty ? '2D seats' : '2D tables';
    if (map.viewerUrl == null && map.viewerVersion == null) return 'bundled 3D';
    return 'live 3D';
  }

  @override
  void initState() {
    super.initState();
    DiagnosticsLog.event(
      'Map loaded event=${_map.eventId} '
      'mode=${_presentation(_map)} seats=${_map.seats.length} '
      'held=${_held.length} tables=${_map.offers.length} '
      'heldTables=${_heldTables.length} limit=$_limit',
    );
    for (final admission in _ga.entries) {
      if (admission.value > 0) {
        DiagnosticsLog.event(
          'GA selected event=${_map.eventId} '
          'section=${admission.key} tickets=${admission.value}',
        );
      }
    }
    _poll = Timer.periodic(const Duration(seconds: 8), (_) => _refresh());
    _refresh();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _view.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_busy || _loading || _expired) return;
    _loading = true;
    if (_seatsFailed) setState(() => _seatsFailed = false);
    final booking = _booking;
    try {
      final next = await widget.api.seatMap(widget.event.id);
      if (!mounted || _busy || booking != _booking) return;
      if (_presentation(next) != _presentation(_map)) {
        DiagnosticsLog.event(
          'Map mode changed event=${next.eventId} '
          'mode=${_presentation(next)}',
        );
      }
      final before = _count;
      final available = {
        for (final s in next.seats)
          if (_selected.contains(s.id) &&
              !next.tableBySeat.containsKey(s.id) &&
              _canSelectSeat(s, next.sectionById(s.sectionId)))
            s.id,
      };
      setState(() {
        _map = next;
        _afterHold = true;
        _tableIds.removeWhere((id) =>
            !_heldTables.containsKey(id) &&
            _map.offersById[id]?.selectable != true);
        _selected.retainAll(available);
        for (final id in _ga.keys.toList()) {
          final section = next.sectionById(id);
          final stock = section != null && section.isGeneralAdmission
              ? _stock(section)
              : 0;
          if (stock == 0) {
            _ga.remove(id);
          } else if (_ga[id]! > stock) {
            _ga[id] = stock;
          }
        }
      });
      if (before != _count) {
        DiagnosticsLog.event(
          'Selection reduced by availability '
          'event=${next.eventId} before=$before after=$_count',
        );
        _snack('Availability changed. Check your selection.');
      }
    } catch (_) {
      // Retain the last successful snapshot until the next poll.
      if (mounted && !_map.complete) setState(() => _seatsFailed = true);
    } finally {
      _loading = false;
    }
  }

  Future<void> _continue() async {
    if (_busy || !_complete) return;
    setState(() => _busy = true);
    try {
      var booking = _booking;
      if (booking == null) {
        booking = await DiagnosticsLog.step<Booking>(
          'Reserve event=${widget.event.id} tickets=$_count',
          () => widget.api.createBooking(
            widget.event.id,
            _selected.toList(),
            tableIds: _tableIds.toList(),
            generalAdmission: Map.of(_ga),
          ),
        );
        if (!mounted) return;
        setState(() => _acceptHold(booking!));
      } else if (_changed) {
        final id = booking.id;
        booking = await DiagnosticsLog.step<Booking>(
          'Modify booking=$id tickets=$_count',
          () => widget.api.changeItems(id, _selected.toList(), Map.of(_ga),
              tableIds: _hasTables ? _tableIds.toList() : null),
        );
        if (!mounted) return;
        setState(() => _acceptHold(booking!));
      } else {
        DiagnosticsLog.event('Booking unchanged, reusing hold');
      }
      if (_expired) {
        DiagnosticsLog.event('Booking stopped, hold no longer active');
        _ended = true;
        return;
      }
      DiagnosticsLog.event(
        'Checkout booking=${booking.id} tickets=${booking.quantity}',
      );
      final pending = booking;
      final paid = await Navigator.push<Booking>(
        context,
        MaterialPageRoute(
          builder: (_) =>
              PaymentMethodsScreen(booking: pending, eventEndAt: _endAt),
        ),
      );
      if (!mounted) return;
      if (paid == null) {
        DiagnosticsLog.event('Returned to map from checkout');
        return;
      }
      _ended = true;
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => PaymentConfirmationScreen(booking: paid),
        ),
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) _snack(e.toString());
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _refresh();
      }
    }
  }

  void _snack(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(text), duration: const Duration(seconds: 2)),
      );
  }

  Future<void> _chooseAdmission(VenueSection section) async {
    if (_busy ||
        _expired ||
        !section.isGeneralAdmission ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final id = section.id;
    final label = _map.sectionLabel(section);
    var quantity = _ga[id] ?? 0;
    final result = await showModalBottomSheet<int>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: const Color(0xff202024),
      showDragHandle: true,
      builder: (sheet) => StatefulBuilder(
        builder: (context, update) {
          final current = _map.sectionById(id);
          final stock = current == null ? 0 : _stock(current);
          final limit = _limit - _count + (_ga[id] ?? 0);
          final price = (section.price ?? 0) + section.serviceFeePerTicket;
          return SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 21,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text('General admission · No assigned seat'),
                  const SizedBox(height: 6),
                  Text(
                    stock == 0
                        ? 'Unavailable'
                        : '${amount(price)} ${section.currency ?? widget.event.currency ?? "JOD"} per ticket · $stock available to you',
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton.filledTonal(
                        tooltip: 'Remove $label',
                        onPressed: quantity > 0
                            ? () => update(() => quantity--)
                            : null,
                        icon: const Icon(Icons.remove),
                      ),
                      SizedBox(
                        width: 86,
                        child: Text(
                          '$quantity',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 26,
                          ),
                        ),
                      ),
                      IconButton.filledTonal(
                        tooltip: 'Add $label',
                        onPressed: quantity < math.min(limit, stock)
                            ? () => update(() => quantity++)
                            : null,
                        icon: const Icon(Icons.add),
                      ),
                    ],
                  ),
                  if (quantity >= limit)
                    Text(
                        'Maximum $_limit ${_hasTables ? "guests" : "tickets"} per booking.'),
                  const SizedBox(height: 16),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(double.infinity, 48),
                      backgroundColor: ticketOrange,
                      foregroundColor: Colors.black,
                    ),
                    onPressed: () => Navigator.pop(sheet, quantity),
                    child: const Text('Apply quantity'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (!mounted || result == null || _busy || _expired) return;
    final current = _map.sectionById(id);
    if (current == null ||
        !current.isGeneralAdmission ||
        result > _stock(current) ||
        (result > (_ga[id] ?? 0) &&
            result + _count - (_ga[id] ?? 0) > _limit)) {
      _snack('Availability changed. Check your selection.');
      return;
    }
    setState(() {
      if (result == 0) {
        _ga.remove(id);
      } else {
        _ga[id] = result;
      }
    });
    DiagnosticsLog.event(
      'GA changed event=${_map.eventId} section=$id quantity=$result tickets=$_count',
    );
  }

  Future<void> _chooseTable() async {
    if (_busy || _expired) return;
    final id = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: planBackground,
      builder: (sheet) => FractionallySizedBox(
        heightFactor: .74,
        child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              Text('Choose a table · $_count/$_limit guests',
                  style: Theme.of(sheet).textTheme.titleLarge),
              const SizedBox(height: 12),
              TableOptions(
                tables: {..._map.offersById, ..._heldTables}.values.toList(),
                selected: _tableIds,
                held: _heldTables.keys.toSet(),
                remaining: math.max(0, _limit - _count),
                currency: widget.event.currency ?? 'JOD',
                onToggle: (id) => Navigator.pop(sheet, id),
              )
            ]),
      ),
    );
    if (mounted && id != null) _toggleTable(id);
  }

  void _toggleTable(int id) {
    if (_busy || _expired) return;
    if (_tableIds.contains(id)) {
      setState(() => _tableIds.remove(id));
      DiagnosticsLog.event(
          'Table removed event=${_map.eventId} table=$id guests=$_count');
      return;
    }
    final table = _table(id);
    if (table == null || !(table.selectable || _heldTables.containsKey(id))) {
      _snack('This table is unavailable.');
      return;
    }
    if (_count + table.guests > _limit) {
      _snack(
          'Maximum $_limit guests per booking. This table includes ${table.party}.');
      return;
    }
    setState(() => _tableIds.add(id));
    DiagnosticsLog.event(
        'Table selected event=${_map.eventId} table=$id guests=$_count');
  }

  Future<void> _chooseByNumber() async {
    if (_busy || _expired) return;
    var search = '';
    final id = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: planBackground,
      builder: (sheet) => StatefulBuilder(
        builder: (context, update) {
          final matches = _map.seats
              .where((seat) => !_map.tableBySeat.containsKey(seat.id))
              .where(
                (seat) => '${_map.seatSectionLabel(seat)} ${seat.label}'
                    .toLowerCase()
                    .contains(search),
              )
              .toList();
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: FractionallySizedBox(
              heightFactor: .8,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: TextField(
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: 'Section or seat number',
                      ),
                      onChanged: (text) =>
                          update(() => search = text.trim().toLowerCase()),
                    ),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: matches.length,
                      itemBuilder: (context, index) {
                        final seat = matches[index];
                        final section = _map.sectionById(seat.sectionId);
                        final chosen = _selected.contains(seat.id);
                        final available =
                            chosen || _canSelectSeat(seat, section);
                        return ListTile(
                          enabled: available,
                          leading: Icon(
                            chosen ? Icons.check_circle : Icons.event_seat,
                            color: chosen
                                ? ticketOrange
                                : available && section != null
                                    ? sectionColor(section)
                                    : Colors.grey,
                          ),
                          title: Text(seat.label),
                          subtitle: Text(_map.seatSectionLabel(seat)),
                          trailing: Text(
                            available && section != null
                                ? '${amount(section.price ?? seat.price)} ${section.currency ?? "JOD"}'
                                : 'Unavailable',
                          ),
                          onTap: () => Navigator.pop(sheet, seat.id),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (!mounted || id == null) return;
    for (final seat in _map.seats) {
      if (seat.id == id) {
        _toggle(seat);
        _remote.currentState?.camera('focusSeat', seatId: seat.id);
        return;
      }
    }
    _snack('Seat no longer available.');
  }

  void _logSeatChange(Seat seat, {required bool added}) {
    final action = added ? 'added' : 'removed';
    final section = seat.sectionId == null ? '' : ' section=${seat.sectionId}';
    DiagnosticsLog.event(
      'Seat $action event=${_map.eventId}$section '
      'seat=${seat.id} selected=${_selected.length} tickets=$_count',
    );
  }

  void _toggle(Seat s) {
    if (_busy || _expired) return;
    final table = _map.tableBySeat[s.id];
    if (table != null) {
      _toggleTable(table.id);
      return;
    }
    if (_selected.contains(s.id)) {
      setState(() => _selected.remove(s.id));
      _logSeatChange(s, added: false);
      return;
    }
    if (!_canSelectSeat(s, _map.sectionById(s.sectionId))) {
      DiagnosticsLog.event('Seat rejected, unavailable');
      _snack(s.selectable
          ? 'This section is unavailable.'
          : 'Seat ${_map.labels.seat(s.sectionId, s.label)} is unavailable.');
      return;
    }
    if (_count >= _limit) {
      DiagnosticsLog.event('Seat rejected, ticket limit=$_limit');
      _snack(
          'Maximum $_limit ${_hasTables ? "guests" : "tickets"} per booking.');
      return;
    }
    setState(() => _selected.add(s.id));
    _logSeatChange(s, added: true);
  }

  // Keep the map's constraints unchanged when the first chair is picked or
  // the last one is removed. Both painters project around the viewport centre.
  Widget _selectionRail(Map<int, int> counts) {
    return SizedBox(
      height: 48,
      child: counts.isEmpty && !_hasGa && !_hasTables
          ? const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Pinch to zoom, then tap a chair or search by number.',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            )
          : ListView(
              scrollDirection: Axis.horizontal,
              children: [
                if (_hasTables)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ActionChip(
                      avatar: const Icon(Icons.table_restaurant_outlined,
                          color: ticketOrange),
                      label: Text('Tables × ${_tableIds.length}'),
                      onPressed: _expired || _busy ? null : _chooseTable,
                    ),
                  ),
                for (final t in _selectedTables)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: InputChip(
                      label: Text('${t.name} · ${t.party}'),
                      onDeleted: () => _toggleTable(t.id),
                    ),
                  ),
                for (final section in [
                  ..._map.sections.where((s) => counts.containsKey(s.id)),
                  ..._map.sections.where(
                      (s) => s.isGeneralAdmission && !counts.containsKey(s.id))
                ])
                  if (section.isGeneralAdmission)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ActionChip(
                        avatar: Icon(
                          (counts[section.id] ?? 0) > 0
                              ? Icons.check_circle
                              : Icons.add_circle_outline,
                          color: sectionColor(section),
                        ),
                        label: Text(
                          '${_map.sectionLabel(section)} × ${counts[section.id] ?? 0}',
                        ),
                        onPressed: _expired || _busy
                            ? null
                            : () => _chooseAdmission(section),
                      ),
                    )
                  else
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: Text(
                          '${_map.sectionLabel(section)} × ${counts[section.id]}',
                          style: TextStyle(
                            color: sectionColor(section),
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                for (final s in _map.seats)
                  if (_selected.contains(s.id))
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InputChip(
                        label: Text(_map.labels.seat(s.sectionId, s.label)),
                        onDeleted: () => _toggle(s),
                      ),
                    ),
              ],
            ),
    );
  }

  Widget _previewFooter(Map<int, int> counts) {
    final empty = _count == 0;
    final onlyGa = !_map.hasIndividualSeats && !_hasTables;
    return Material(
      color: const Color(0xff262626),
      borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 76,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$_count / $_limit ${_hasTables ? "guests" : _hasGa ? "tickets" : "seats"}',
                          style: const TextStyle(fontSize: 12),
                        ),
                        Text(
                          empty
                              ? (_hasTables || onlyGa
                                  ? 'Select tickets'
                                  : 'Select seats')
                              : '${amount(totalDue(_map, counts) + _selectedTables.cost)} ${widget.event.currency ?? "JOD"}',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 20,
                            color: empty ? Colors.white : ticketOrange,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 46),
                      backgroundColor: ticketOrange,
                      foregroundColor: Colors.black,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: _busy || (empty && _waiting)
                        ? null
                        : empty
                            ? _hasTables
                                ? _chooseTable
                                : onlyGa
                                    ? () => _chooseAdmission(
                                          _map.sections.firstWhere(
                                            (s) =>
                                                s.isGeneralAdmission &&
                                                _stock(s) > 0,
                                            orElse: () =>
                                                _map.sections.firstWhere(
                                              (s) => s.isGeneralAdmission,
                                            ),
                                          ),
                                        )
                                    : _chooseByNumber
                            : _complete
                                ? _continue
                                : null,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        _busy
                            ? 'Please wait…'
                            : empty
                                ? (_hasTables
                                    ? 'Find a table'
                                    : onlyGa
                                        ? 'Choose tickets'
                                        : 'Find a seat')
                                : 'Continue',
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Prices are here, the chairs are not. The 3D viewer starts meanwhile.
  bool get _waiting =>
      !_map.complete &&
      (_map.hasIndividualSeats ||
          _hasTables ||
          _map.seatMap3d ||
          _serverPlan(_map));

  Widget _waitingForSeats() => Center(
        child: _seatsFailed
            ? TextButton(
                onPressed: _refresh,
                child: const Text('Unable to load the seats. Retry'),
              )
            : const CircularProgressIndicator(),
      );

  Widget _sectionPlan() => SectionMapView(
        map: _map,
        onSectionTap: _chooseAdmission,
        gaQuantities: Map.of(_ga),
        admissionStock: _admissionStock,
      );

  Widget _seatPlan() {
    if (_waiting && (_seatsFailed || !DynamicVenue.supports(_map))) {
      return _waitingForSeats();
    }
    final selected = Set<int>.of(_selected);
    final plan = _waiting
        ? _waitingForSeats()
        : _map.seats.isEmpty && !_hasTables
            ? InteractiveViewer(
                transformationController: _view,
                maxScale: 32,
                child: _sectionPlan(),
              )
            : HallPlan(
                controller: _view,
                map: _map,
                held: _held,
                selected: selected,
                selectedTables: Set.of(_tableIds),
                heldTables: _heldTables.keys.toSet(),
                onTableTap: _toggleTable,
                onSectionTap: _chooseAdmission,
                gaQuantities: Map.of(_ga),
                admissionStock: _admissionStock,
                onSeat: _toggle,
              );
    if (!_map.seatMap3d && !_serverPlan(_map)) return plan;

    // Older servers supply a 3D layout without a dynamic viewer protocol.
    if (_map.viewerUrl == null && _map.viewerVersion == null) {
      if (_hasTables) return plan;
      return InteractiveViewer(
        transformationController: _view,
        maxScale: 32,
        child: RepaintBoundary(
          child: Venue3DView(
            map: _map,
            heldIds: _held,
            selectedIds: selected,
            onToggle: _toggle,
            onFocusTable: _focusTable,
            controller: _view,
          ),
        ),
      );
    }
    return DynamicVenue(
      key: _remote,
      map: _map,
      selected: selected,
      held: Set.of(_held),
      onToggle: _toggle,
      selectedTables: Set.of(_tableIds),
      heldTables: _heldTables.keys.toSet(),
      onTableTap: _toggleTable,
      onSectionTap: _chooseAdmission,
      gaQuantities: Map.of(_ga),
      admissionStock: _admissionStock,
      fallback: plan,
    );
  }

  @override
  Widget build(BuildContext context) {
    watchEventEnd(_endAt);
    if (eventHasEnded(_endAt)) {
      return EndedEventScreen(eventName: widget.event.name);
    }
    final preview = _booking == null;
    final counts = _counts;
    final hasSeats = _map.hasIndividualSeats;
    final zoomable = _waiting ||
        _hasTables ||
        hasSeats ||
        _liveTerraces(_map) ||
        _serverPlan(_map);
    return PopScope(
      // Navigation leaves a pending hold intact until explicit cancellation or expiry.
      canPop: !_full && !_busy,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _full && !_busy) _expand();
      },
      child: Scaffold(
        backgroundColor: planBackground,
        body: SafeArea(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: _full ? 0 : 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    BackButton(
                      color: Colors.white,
                      onPressed: () => Navigator.maybePop(context),
                    ),
                    if (zoomable)
                      Flexible(
                        flex: 8,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Zoom out',
                                icon: const Icon(Icons.remove),
                                onPressed: () => _zoom(.5),
                              ),
                              IconButton(
                                tooltip: 'Zoom in',
                                icon: const Icon(Icons.add),
                                onPressed: () => _zoom(2),
                              ),
                              IconButton(
                                tooltip: 'Fit hall',
                                icon: const Icon(Icons.fit_screen_outlined),
                                onPressed: () {
                                  if (!(_remote.currentState?.camera('fit') ??
                                      false)) {
                                    _view.value = Matrix4.identity();
                                  }
                                },
                              ),
                              IconButton(
                                tooltip:
                                    _full ? 'Exit full screen' : 'Full screen',
                                icon: Icon(
                                  _full
                                      ? Icons.fullscreen_exit
                                      : Icons.fullscreen,
                                ),
                                onPressed: _expand,
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (hasSeats)
                      IconButton(
                        tooltip: 'Choose by seat number',
                        icon: const Icon(Icons.manage_search),
                        onPressed: _busy || _expired || _waiting
                            ? null
                            : _chooseByNumber,
                      ),
                    const Spacer(),
                    if (!preview && _booking!.expiresAt != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFE5FF),
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.timer_outlined,
                              color: Colors.black,
                              size: 17,
                            ),
                            const SizedBox(width: 5),
                            Countdown(
                              expiresAt: _booking!.expiresAt!,
                              onExpired: () {
                                if (mounted) {
                                  if (!_ended && !_busy) {
                                    DiagnosticsLog.event('Hold expired on map');
                                  }
                                  setState(() => _ended = true);
                                }
                              },
                              style: const TextStyle(
                                color: Colors.black,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
                if (!_full) ...[
                  const Text(
                    'Seating Plan Layout',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 23),
                  ),
                  const SizedBox(height: 10),
                  if (!preview || _hasGa || _hasTables)
                    Text(
                      _expired
                          ? 'Your hold expired. Go back to choose tickets again.'
                          : _hasTables
                              ? 'Tap a whole table or choose from the list. ($_count/$_limit guests)'
                              : _hasGa
                                  ? hasSeats
                                      ? 'Tap a seat or a general admission area. ($_count/$_limit)'
                                      : 'Tap a section to choose tickets. No assigned seats. ($_count/$_limit)'
                                  : 'Tap seats to add or remove them. Continue to save changes. ($_count/$_limit)',
                      style: const TextStyle(fontSize: 14, height: 1.45),
                    ),
                ],
                if (_hasTables || _hasGa || (!_full && hasSeats))
                  _selectionRail(counts),
                Expanded(
                  child: zoomable
                      ? SizedBox.expand(key: _viewport, child: _seatPlan())
                      : _sectionPlan(),
                ),
                if (!_full && hasSeats) ...[
                  const SizedBox(height: 6),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(context).height * .15,
                    ),
                    child: SingleChildScrollView(child: PlanLegend(map: _map)),
                  ),
                  const SizedBox(height: 6),
                ],
              ],
            ),
          ),
        ),
        floatingActionButton: _full && _count > 0
            ? FloatingActionButton.extended(
                backgroundColor: ticketOrange,
                foregroundColor: Colors.black,
                onPressed: _busy || !_complete ? null : _continue,
                label: Text('Continue · $_count'),
                icon: const Icon(Icons.arrow_forward),
              )
            : null,
        bottomNavigationBar: _full
            ? null
            : preview
                ? (hasSeats || _hasGa || _hasTables
                    ? _previewFooter(counts)
                    : null)
                : TicketTotal(
                    total: _changed
                        ? totalDue(_map, counts) + _selectedTables.cost
                        : _booking!.totalAmount,
                    currency: widget.event.currency ?? 'JOD',
                    busy: _busy,
                    onContinue: _complete ? _continue : null,
                  ),
      ),
    );
  }
}
