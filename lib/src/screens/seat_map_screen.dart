import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../api/api_client.dart';
import '../diagnostics/diagnostics_log.dart';
import '../models/event_summary.dart';
import '../models/seat_map.dart';
import '../models/booking.dart';
import '../widgets/countdown.dart';
import '../widgets/dynamic_venue.dart';
import '../widgets/ticket_plan.dart';
import '../widgets/venue_3d_view.dart';
import '../widgets/section_map_view.dart' show sectionColor, SectionMapView;
import 'payment_confirmation_screen.dart';
import 'payment_methods_screen.dart';

class SeatMapScreen extends StatefulWidget {
  const SeatMapScreen(
      {super.key,
      required this.event,
      required this.initialMap,
      required this.api,
      required this.quantities,
      this.booking});
  final EventSummary event;
  final SeatMap initialMap;
  final ApiClient api;
  final Map<int, int> quantities;
  final Booking? booking;
  @override
  State<SeatMapScreen> createState() => _SeatMapScreenState();
}

class _SeatMapScreenState extends State<SeatMapScreen> {
  late SeatMap _map = widget.initialMap;
  late Booking? _booking = widget.booking;
  late Set<int> _held = _ids(_booking);
  late final Set<int> _selected = Set.of(_held);
  Timer? _poll;
  final _view = TransformationController();
  final _viewport = GlobalKey();
  final _remote = GlobalKey<DynamicVenueState>();
  bool _full = false;
  void _focusTable(Rect rect) {
    final size = _viewport.currentContext?.size;
    if (size == null || rect.isEmpty) return;
    final fit = math.min(
        size.width / (rect.width * 1.45), size.height / (rect.height * 3.35));
    _zoom(math.max(1.0, fit / _view.value.getMaxScaleOnAxis()),
        target: rect.center);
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
          0, 3, offset.dx.clamp(size.width * (1 - scale), 0.0).toDouble())
      ..setEntry(
          1, 3, offset.dy.clamp(size.height * (1 - scale), 0.0).toDouble());
  }

  void _expand() {
    _view.value = Matrix4.identity();
    setState(() => _full = !_full);
  }

  bool _busy = false, _loading = false, _ended = false;

  Set<int> _ids(Booking? booking) =>
      booking?.seats.map((s) => s.seatId).whereType<int>().toSet() ?? <int>{};
  bool get _expired =>
      _ended || (_booking?.expiresAt?.isAfter(DateTime.now()) == false);
  Map<int, int> get _ga => {
        for (final section in _map.sections)
          if (section.isGeneralAdmission &&
              widget.quantities.containsKey(section.id))
            section.id: widget.quantities[section.id]!
      };
  Map<int, int> get _counts {
    final counts = _ga;
    for (final seat in _map.seats) {
      final sectionId = seat.sectionId;
      if (sectionId != null && _selected.contains(seat.id)) {
        counts.update(sectionId, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    return counts;
  }

  int get _limit => _map.maxTicketsPerBooking ?? 0;
  int get _count => _selected.length + _ga.values.fold<int>(0, (a, b) => a + b);
  bool get _complete => !_expired && _count > 0 && _count <= _limit;
  bool get _changed =>
      _held.length != _selected.length || !_held.containsAll(_selected);

  String _presentation(SeatMap map) {
    if (map.seats.isEmpty) return '2D sections';
    if (!map.seatMap3d) return '2D seats';
    if (map.viewerUrl == null && map.viewerVersion == null) return 'bundled 3D';
    return 'live 3D';
  }

  @override
  void initState() {
    super.initState();
    DiagnosticsLog.event('Map loaded event=${_map.eventId} '
        'mode=${_presentation(_map)} seats=${_map.seats.length} '
        'held=${_held.length} limit=$_limit');
    for (final admission in _ga.entries) {
      if (admission.value > 0) {
        DiagnosticsLog.event('GA selected event=${_map.eventId} '
            'section=${admission.key} tickets=${admission.value}');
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
    final booking = _booking;
    try {
      final next = await widget.api.seatMap(widget.event.id);
      if (!mounted || _busy || booking != _booking) return;
      if (_presentation(next) != _presentation(_map)) {
        DiagnosticsLog.event('Map mode changed event=${next.eventId} '
            'mode=${_presentation(next)}');
      }
      final before = _selected.length;
      final available = {
        for (final s in next.seats)
          if (s.selectable || _held.contains(s.id)) s.id
      };
      setState(() {
        _map = next;
        _selected.retainAll(available);
      });
      if (before != _selected.length) {
        DiagnosticsLog.event('Selection reduced by availability '
            'event=${next.eventId} before=$before after=${_selected.length}');
        _snack(
            'Some replacements are no longer available. Choose another seat.');
      }
    } catch (_) {
      // Retain the last successful snapshot until the next poll.
    } finally {
      _loading = false;
    }
  }

  Future<void> _leave() async {
    if (_busy) return;
    final booking = _booking;
    if (booking == null || _expired) {
      Navigator.pop(context, false);
      return;
    }
    setState(() => _busy = true);
    try {
      await DiagnosticsLog.step('Release hold booking=${booking.id}',
          () => widget.api.cancel(booking.id));
      if (mounted) Navigator.pop(context, false);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _snack('Could not release the hold. Please retry.');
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
            () => widget.api.createBooking(widget.event.id, _selected.toList(),
                generalAdmission: _ga));
        if (!mounted) {
          await widget.api.cancel(booking.id);
          return;
        }
        _booking = booking;
        _held = _ids(booking);
        setState(() {});
      } else if (_changed) {
        final id = booking.id;
        booking = await DiagnosticsLog.step<Booking>(
            'Modify booking=$id tickets=$_count',
            () => widget.api.changeItems(id, _selected.toList(), _ga));
        if (!mounted) return;
        _booking = booking;
        _held = _ids(booking);
      } else {
        DiagnosticsLog.event('Booking unchanged, reusing hold');
      }
      if (!booking.isPending || _expired) {
        DiagnosticsLog.event('Booking stopped, hold no longer active');
        _ended = true;
        return;
      }
      DiagnosticsLog.event(
          'Checkout booking=${booking.id} tickets=${booking.quantity}');
      final pending = booking;
      final paid = await Navigator.push<Booking>(
          context,
          MaterialPageRoute(
              builder: (_) => PaymentMethodsScreen(booking: pending)));
      if (!mounted) return;
      if (paid == null) {
        DiagnosticsLog.event('Returned to map from checkout');
        return;
      }
      _ended = true;
      await Navigator.push<void>(
          context,
          MaterialPageRoute(
              builder: (_) => PaymentConfirmationScreen(booking: paid)));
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
          SnackBar(content: Text(text), duration: const Duration(seconds: 2)));
  }

  Future<void> _chooseByNumber() async {
    if (_busy || _expired) return;
    var search = '';
    final id = await showModalBottomSheet<int>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: planBackground,
        builder: (sheet) => StatefulBuilder(builder: (context, update) {
              final matches = _map.seats
                  .where((seat) =>
                      '${_map.seatSectionLabel(seat)} ${seat.label}'
                          .toLowerCase()
                          .contains(search))
                  .toList();
              return Padding(
                  padding: EdgeInsets.only(
                      bottom: MediaQuery.viewInsetsOf(context).bottom),
                  child: FractionallySizedBox(
                      heightFactor: .8,
                      child: Column(children: [
                        Padding(
                            padding: const EdgeInsets.all(16),
                            child: TextField(
                                decoration: const InputDecoration(
                                    prefixIcon: Icon(Icons.search),
                                    hintText: 'Section or seat number'),
                                onChanged: (text) => update(
                                    () => search = text.trim().toLowerCase()))),
                        Expanded(
                            child: ListView.builder(
                                itemCount: matches.length,
                                itemBuilder: (context, index) {
                                  final seat = matches[index];
                                  final section =
                                      _map.sectionById(seat.sectionId);
                                  final chosen = _selected.contains(seat.id);
                                  final available = chosen ||
                                      ((seat.selectable ||
                                              _held.contains(seat.id)) &&
                                          section?.price != null);
                                  return ListTile(
                                      enabled: available,
                                      leading: Icon(
                                          chosen
                                              ? Icons.check_circle
                                              : Icons.event_seat,
                                          color: chosen
                                              ? ticketOrange
                                              : available && section != null
                                                  ? sectionColor(section)
                                                  : Colors.grey),
                                      title: Text(seat.label),
                                      subtitle:
                                          Text(_map.seatSectionLabel(seat)),
                                      trailing: Text(available &&
                                              section != null
                                          ? '${amount(section.price ?? seat.price)} ${section.currency ?? "JOD"}'
                                          : 'Unavailable'),
                                      onTap: () =>
                                          Navigator.pop(sheet, seat.id));
                                }))
                      ])));
            }));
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
    DiagnosticsLog.event('Seat $action event=${_map.eventId}$section '
        'seat=${seat.id} selected=${_selected.length} tickets=$_count');
  }

  void _toggle(Seat s) {
    if (_busy || _expired) return;
    if (_selected.contains(s.id)) {
      setState(() => _selected.remove(s.id));
      _logSeatChange(s, added: false);
      return;
    }
    if (!s.selectable && !_held.contains(s.id)) {
      DiagnosticsLog.event('Seat rejected, unavailable');
      _snack('Seat ${_map.labels.seat(s.sectionId, s.label)} is unavailable.');
      return;
    }
    final section = _map.sectionById(s.sectionId);
    if (section == null ||
        section.isGeneralAdmission ||
        section.price == null) {
      DiagnosticsLog.event('Seat rejected, section unavailable');
      _snack('This section is unavailable.');
      return;
    }
    if (_count >= _limit) {
      DiagnosticsLog.event('Seat rejected, ticket limit=$_limit');
      _snack('Maximum $_limit tickets per booking.');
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
        child: counts.isEmpty
            ? const Align(
                alignment: Alignment.centerLeft,
                child: Text(
                    'Pinch to zoom, then tap a chair or search by number.',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis))
            : ListView(scrollDirection: Axis.horizontal, children: [
                for (final section in _map.sections)
                  if (counts.containsKey(section.id))
                    Center(
                        child: Padding(
                            padding: const EdgeInsets.only(right: 12),
                            child: Text(
                                '${_map.sectionLabel(section)} × ${counts[section.id]}',
                                style: TextStyle(
                                    color: sectionColor(section),
                                    fontWeight: FontWeight.bold)))),
                for (final s in _map.seats)
                  if (_selected.contains(s.id))
                    Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: InputChip(
                            label: Text(_map.labels.seat(s.sectionId, s.label)),
                            onDeleted: () => _toggle(s))),
              ]));
  }

  Widget _previewFooter(Map<int, int> counts) {
    final empty = _selected.isEmpty;
    return Material(
        color: const Color(0xff262626),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
        child: SafeArea(
            top: false,
            child: SizedBox(
                height: 76,
                child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(children: [
                      Expanded(
                          child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('$_count / $_limit seats',
                                        style: const TextStyle(fontSize: 12)),
                                    Text(
                                        empty
                                            ? 'Select seats'
                                            : '${amount(totalDue(_map, counts))} ${widget.event.currency ?? "JOD"}',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 20,
                                            color: empty
                                                ? Colors.white
                                                : ticketOrange)),
                                  ]))),
                      const SizedBox(width: 12),
                      Expanded(
                          child: FilledButton(
                              style: FilledButton.styleFrom(
                                  minimumSize: const Size(0, 46),
                                  backgroundColor: ticketOrange,
                                  foregroundColor: Colors.black,
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10))),
                              onPressed: _busy
                                  ? null
                                  : empty
                                      ? _chooseByNumber
                                      : _complete
                                          ? _continue
                                          : null,
                              child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(_busy
                                      ? 'Please wait…'
                                      : empty
                                          ? 'Find a seat'
                                          : 'Continue'))))
                    ])))));
  }

  Widget _seatPlan() {
    final selected = Set<int>.of(_selected);
    final plan = HallPlan(
        controller: _view,
        map: _map,
        held: _held,
        selected: selected,
        onSeat: _toggle);
    if (!_map.seatMap3d) return plan;

    // Older servers supply a 3D layout without a dynamic viewer protocol.
    if (_map.viewerUrl == null && _map.viewerVersion == null) {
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
                  controller: _view)));
    }
    return DynamicVenue(
        key: _remote,
        map: _map,
        selected: selected,
        held: Set.of(_held),
        onToggle: _toggle,
        fallback: plan);
  }

  @override
  Widget build(BuildContext context) {
    final preview = _booking == null;
    final counts = _counts;
    final hasSeats = _map.seats.isNotEmpty;
    return PopScope(
        canPop: !_full && !_busy && (preview || _expired),
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) {
            if (_full) {
              _expand();
            } else {
              _leave();
            }
          }
        },
        child: Scaffold(
          backgroundColor: planBackground,
          body: SafeArea(
              child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: _full ? 0 : 6),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          BackButton(
                              color: Colors.white,
                              onPressed: _full ? _expand : _leave),
                          if (hasSeats)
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
                                              onPressed: () => _zoom(.5)),
                                          IconButton(
                                              tooltip: 'Zoom in',
                                              icon: const Icon(Icons.add),
                                              onPressed: () => _zoom(2)),
                                          IconButton(
                                              tooltip: 'Fit hall',
                                              icon: const Icon(
                                                  Icons.fit_screen_outlined),
                                              onPressed: () {
                                                if (!(_remote.currentState
                                                        ?.camera('fit') ??
                                                    false)) {
                                                  _view.value =
                                                      Matrix4.identity();
                                                }
                                              }),
                                          IconButton(
                                              tooltip: _full
                                                  ? 'Exit full screen'
                                                  : 'Full screen',
                                              icon: Icon(_full
                                                  ? Icons.fullscreen_exit
                                                  : Icons.fullscreen),
                                              onPressed: _expand),
                                        ]))),
                          if (hasSeats)
                            IconButton(
                                tooltip: 'Choose by seat number',
                                icon: const Icon(Icons.manage_search),
                                onPressed:
                                    _busy || _expired ? null : _chooseByNumber),
                          const Spacer(),
                          if (!preview && _booking!.expiresAt != null)
                            Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 8),
                                decoration: BoxDecoration(
                                    color: const Color(0xFFEFE5FF),
                                    borderRadius: BorderRadius.circular(24)),
                                child: Row(children: [
                                  const Icon(Icons.timer_outlined,
                                      color: Colors.black, size: 17),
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
                                          fontWeight: FontWeight.w700))
                                ]))
                        ]),
                        if (!_full) ...[
                          const Text('Seating Plan Layout',
                              style: TextStyle(
                                  fontWeight: FontWeight.w800, fontSize: 23)),
                          const SizedBox(height: 10),
                          if (!preview || !hasSeats)
                            Text(
                                preview
                                    ? 'Go back to choose admission tickets.'
                                    : _expired
                                        ? 'Your hold expired. Go back to choose tickets again.'
                                        : !hasSeats
                                            ? 'General admission tickets do not require a seat.'
                                            : 'Tap seats to add or remove them. Continue to save changes. ($_count/$_limit)',
                                style: const TextStyle(
                                    fontSize: 14, height: 1.45)),
                          if (hasSeats || counts.isNotEmpty)
                            _selectionRail(counts),
                        ],
                        Expanded(
                            child: hasSeats
                                ? SizedBox.expand(
                                    key: _viewport, child: _seatPlan())
                                : SectionMapView(
                                    map: _map, onSectionTap: (_) {})),
                        if (!_full) ...[
                          const SizedBox(height: 6),
                          ConstrainedBox(
                              constraints: BoxConstraints(
                                  maxHeight:
                                      MediaQuery.sizeOf(context).height * .15),
                              child: SingleChildScrollView(
                                  child: PlanLegend(map: _map))),
                          const SizedBox(height: 6),
                        ]
                      ]))),
          floatingActionButton: _full && _count > 0
              ? FloatingActionButton.extended(
                  backgroundColor: ticketOrange,
                  foregroundColor: Colors.black,
                  onPressed: _busy || !_complete ? null : _continue,
                  label: Text('Continue · $_count'),
                  icon: const Icon(Icons.arrow_forward))
              : null,
          bottomNavigationBar: _full
              ? null
              : preview
                  ? (hasSeats ? _previewFooter(counts) : null)
                  : TicketTotal(
                      total: _changed
                          ? totalDue(_map, counts)
                          : _booking!.totalAmount,
                      currency: widget.event.currency ?? 'JOD',
                      busy: _busy,
                      onContinue: _complete ? _continue : null),
        ));
  }
}
