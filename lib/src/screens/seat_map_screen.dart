import 'dart:async';

import 'package:flutter/material.dart';

import '../api/booking_gateway.dart';
import '../booking/booking_selection.dart';
import '../booking/hold_coordinator.dart';
import '../booking/selection_policy.dart';
import '../diagnostics/diagnostics_log.dart';
import '../models/booking.dart';
import '../models/event_summary.dart';
import '../models/seat_map.dart';
import '../widgets/event_end_timer.dart';
import '../widgets/ticket_plan.dart';
import 'payment_confirmation_screen.dart';
import 'payment_methods_screen.dart';
import 'seat_map/plan_toolbar.dart';
import 'seat_map/plan_view.dart';
import 'seat_map/selection_bars.dart';
import 'seat_map/selection_sheets.dart';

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
    this.onMyTickets,
  });
  final EventSummary event;
  final DateTime? eventEndAt;
  final SeatMap initialMap;
  final SeatMapGateway api;
  final VoidCallback? onMyTickets;
  final Map<int, int> quantities;
  final List<int> initialTableIds;
  final Booking? booking;
  final bool resuming;
  @override
  State<SeatMapScreen> createState() => _SeatMapScreenState();
}

class _SeatMapScreenState extends State<SeatMapScreen> with EventEndTimer {
  late final _draft = BookingSelection(widget.initialMap,
      initial: widget.booking,
      quantities: widget.quantities,
      initialTableIds: widget.initialTableIds,
      resuming: widget.resuming);
  SeatMap get _map => _draft.map;
  Booking? get _booking => _draft.booking;
  Timer? _poll;
  final _camera = SeatPlanCamera();
  bool _full = false;
  bool _busy = false, _loading = false, _ended = false, _seatsFailed = false;

  String get _currency => widget.event.currency ?? 'JOD';
  SeatPlanPresentation get _presentation => SeatPlanPresentation(_draft);
  DateTime? get _endAt =>
      _booking?.eventEndAt ?? widget.eventEndAt ?? widget.event.endAt;
  bool get _expired =>
      _ended || eventHasEnded(_endAt) || _booking?.hasActiveHold == false;
  bool get _complete =>
      !_expired && _draft.count > 0 && _draft.count <= _draft.limit;
  bool get _canEdit => !_busy && !_expired;

  void _expand() {
    _camera.resetViewport();
    setState(() => _full = !_full);
  }

  void _holdExpired() {
    if (!mounted || _ended) return;
    if (!_busy) DiagnosticsLog.event('Hold expired on map');
    setState(() => _ended = true);
  }

  @override
  void initState() {
    super.initState();
    DiagnosticsLog.event(
      'Map loaded event=${_map.eventId} '
      'mode=${_presentation.label} seats=${_map.seats.length} '
      'held=${_draft.held.length} tables=${_map.offers.length} '
      'heldTables=${_draft.heldTables.length} limit=${_draft.limit}',
    );
    for (final admission in _draft.admissions.entries) {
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
    _camera.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_loading || !_canEdit) return;
    _loading = true;
    if (_seatsFailed) setState(() => _seatsFailed = false);
    final booking = _booking;
    try {
      final next = await widget.api.seatMap(widget.event.id);
      if (!mounted || !_canEdit || booking != _booking) return;
      final previousMode = _presentation.label;
      final before = _draft.count;
      setState(() => _draft.refresh(next));
      final mode = _presentation.label;
      if (mode != previousMode) {
        DiagnosticsLog.event(
            'Map mode changed event=${_map.eventId} mode=$mode');
      }
      if (before != _draft.count) {
        DiagnosticsLog.event(
          'Selection reduced by availability '
          'event=${next.eventId} before=$before after=${_draft.count}',
        );
        _snack('Availability changed. Check your selection.');
      }
    } catch (_) {
      // Retain the last successful snapshot until the next poll.
      if (mounted && _canEdit && booking == _booking && !_map.complete) {
        setState(() => _seatsFailed = true);
      }
    } finally {
      _loading = false;
    }
  }

  Future<void> _continue() async {
    if (_busy || !_complete) return;
    setState(() => _busy = true);
    try {
      final booking =
          await HoldCoordinator(widget.api).save(widget.event.id, _draft);
      if (!mounted) return;
      if (!identical(booking, _booking)) {
        setState(() => _draft.acceptHold(booking));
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
          builder: (_) => PaymentMethodsScreen(
              booking: pending, eventEndAt: _endAt, api: widget.api),
        ),
      );
      if (!mounted) return;
      if (paid == null) {
        DiagnosticsLog.event('Returned to map from checkout');
        return;
      }
      _ended = true;
      final mapRoute = ModalRoute.of(context);
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => PaymentConfirmationScreen(
              booking: paid, onMyTickets: widget.onMyTickets),
        ),
      );
      // My Tickets can remove the confirmation and map together. A removed
      // route's future completes while its widget may still be mounted.
      if (mounted && mapRoute?.isCurrent == true) Navigator.pop(context, true);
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
    if (!_canEdit ||
        !section.isGeneralAdmission ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final id = section.id;
    final result = await showAdmissionSheet(
      context,
      draft: _draft,
      section: section,
      currency: _currency,
    );
    if (!mounted || result == null || !_canEdit) return;
    final current = _map.sectionById(id);
    if (current == null ||
        !current.isGeneralAdmission ||
        result > _draft.stock(current) ||
        (result > (_draft.admissions[id] ?? 0) &&
            result + _draft.count - (_draft.admissions[id] ?? 0) >
                _draft.limit)) {
      _snack('Availability changed. Check your selection.');
      return;
    }
    setState(() {
      if (result == 0) {
        _draft.admissions.remove(id);
      } else {
        _draft.admissions[id] = result;
      }
    });
    DiagnosticsLog.event(
      'GA changed event=${_map.eventId} section=$id quantity=$result tickets=${_draft.count}',
    );
  }

  Future<void> _chooseTable() async {
    if (!_canEdit) return;
    final id =
        await showTableSheet(context, draft: _draft, currency: _currency);
    if (mounted && id != null) _toggleTable(id);
  }

  void _toggleTable(int id) {
    if (!_canEdit) return;
    if (_draft.tableIds.contains(id)) {
      setState(() => _draft.tableIds.remove(id));
      DiagnosticsLog.event(
          'Table removed event=${_map.eventId} table=$id guests=${_draft.count}');
      return;
    }
    final table = _draft.table(id);
    if (table == null ||
        !SelectionPolicy.table(table, _draft.heldTables.keys.toSet())) {
      _snack('This table is unavailable.');
      return;
    }
    if (_draft.count + table.guests > _draft.limit) {
      _snack(
          'Maximum ${_draft.limit} guests per booking. This table includes ${table.party}.');
      return;
    }
    setState(() => _draft.tableIds.add(id));
    DiagnosticsLog.event(
        'Table selected event=${_map.eventId} table=$id guests=${_draft.count}');
  }

  Future<void> _chooseByNumber() async {
    if (!_canEdit) return;
    final id = await showSeatSearchSheet(context, draft: _draft);
    if (!mounted || id == null || !_canEdit) return;
    for (final seat in _map.seats) {
      if (seat.id == id) {
        _toggle(seat);
        _camera.focusSeat(seat.id);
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
      'seat=${seat.id} selected=${_draft.selected.length} tickets=${_draft.count}',
    );
  }

  void _toggle(Seat s) {
    if (!_canEdit) return;
    final table = _map.tableBySeat[s.id];
    if (table != null) {
      _toggleTable(table.id);
      return;
    }
    if (_draft.selected.contains(s.id)) {
      setState(() => _draft.selected.remove(s.id));
      _logSeatChange(s, added: false);
      return;
    }
    if (!SelectionPolicy.seat(s, _map, _draft.held)) {
      DiagnosticsLog.event('Seat rejected, unavailable');
      _snack(s.selectable
          ? 'This section is unavailable.'
          : 'Seat ${_map.labels.seat(s.sectionId, s.label)} is unavailable.');
      return;
    }
    if (_draft.count >= _draft.limit) {
      DiagnosticsLog.event('Seat rejected, ticket limit=${_draft.limit}');
      _snack(
          'Maximum ${_draft.limit} ${_draft.hasTables ? "guests" : "tickets"} per booking.');
      return;
    }
    setState(() => _draft.selected.add(s.id));
    _logSeatChange(s, added: true);
  }

  @override
  Widget build(BuildContext context) {
    watchEventEnd(_endAt);
    if (eventHasEnded(_endAt)) {
      return EndedEventScreen(eventName: widget.event.name);
    }
    final plan = _presentation;
    final counts = _draft.counts;
    final showRail =
        _draft.hasTables || _draft.hasGa || (!_full && plan.hasSeats);
    final showFooter = !_full && (_booking != null || showRail);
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
                SeatPlanToolbar(
                  presentation: plan,
                  camera: _camera,
                  fullScreen: _full,
                  onToggleFullScreen: _expand,
                  onSearch: _canEdit ? _chooseByNumber : null,
                  expiresAt: _booking?.expiresAt,
                  onExpired: _holdExpired,
                ),
                if (!_full) SeatPlanHeading(draft: _draft, expired: _expired),
                if (showRail)
                  SeatSelectionRail(
                    draft: _draft,
                    counts: counts,
                    enabled: _canEdit,
                    onChooseTable: _chooseTable,
                    onRemoveTable: _toggleTable,
                    onChooseAdmission: _chooseAdmission,
                    onRemoveSeat: _toggle,
                  ),
                Expanded(
                  child: SeatPlanView(
                    draft: _draft,
                    presentation: plan,
                    camera: _camera,
                    onSeat: _toggle,
                    onTable: _toggleTable,
                    onAdmission: _chooseAdmission,
                    onRetry: _seatsFailed ? _refresh : null,
                  ),
                ),
                if (!_full && plan.hasSeats) ...[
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
        floatingActionButton: _full && _draft.count > 0
            ? FloatingActionButton.extended(
                backgroundColor: ticketOrange,
                foregroundColor: Colors.black,
                onPressed: _busy || !_complete ? null : _continue,
                label: Text('Continue · ${_draft.count}'),
                icon: const Icon(Icons.arrow_forward),
              )
            : null,
        bottomNavigationBar: showFooter
            ? SeatSelectionFooter(
                draft: _draft,
                counts: counts,
                currency: _currency,
                busy: _busy,
                waiting: plan.waiting,
                onChooseTable: _chooseTable,
                onChooseAdmission: _chooseAdmission,
                onFindSeat: _chooseByNumber,
                onContinue: _complete ? _continue : null,
              )
            : null,
      ),
    );
  }
}
