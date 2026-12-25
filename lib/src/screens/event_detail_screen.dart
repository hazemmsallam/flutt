import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../api/api_client.dart';
import '../diagnostics/diagnostics_log.dart';
import '../models/booking.dart';
import '../models/event_detail.dart';
import '../models/event_summary.dart';
import '../models/seat_map.dart';
import '../models/table_offer.dart';
import '../theme/app_theme.dart';
import '../widgets/countdown.dart';
import '../widgets/event_end_timer.dart';
import '../widgets/hall_gallery.dart';
import '../widgets/ticket_plan.dart';
import '../widgets/table_options.dart';
import 'events_screen.dart';
import 'seat_map_screen.dart';

class EventDetailScreen extends StatefulWidget {
  const EventDetailScreen({super.key, required this.event, this.api});
  final ApiClient? api;
  final EventSummary event;
  @override
  State<EventDetailScreen> createState() => _EventDetailScreenState();
}

class _EventDetailScreenState extends State<EventDetailScreen>
    with EventEndTimer {
  late final _api = widget.api ?? ApiClient();
  late DateTime? _endAt = widget.event.endAt;
  bool get _eventEnded => eventHasEnded(_endAt);
  late final Future<EventDetail> _detail = _loadDetail();

  Future<EventDetail> _loadDetail() async {
    final detail = await DiagnosticsLog.step(
        'Event details event=${widget.event.id}',
        () => _api.eventDetail(widget.event.id));
    if (mounted && detail.endAt != null && detail.endAt != _endAt) {
      setState(() => _endAt = detail.endAt);
    }
    return detail;
  }

  // This page shows prices only. The chairs are fetched when the map opens.
  Future<SeatMap> _prices() => _api.seatMap(widget.event.id, seats: false);
  late Future<SeatMap> _initialMap =
      DiagnosticsLog.step('Pricing event=${widget.event.id}', _prices);
  // A completed poll must not send the pricing UI back through a waiting frame.
  SeatMap? _latestMap;
  bool _expanded = false;
  final _quantities = <int, int>{};
  final _tableIds = <int>{};
  void _clearSelection() {
    _quantities.clear();
    _tableIds.clear();
  }

  Booking? _hold;
  bool _checkingHold = true;
  bool _opening = false;
  bool _refreshing = false;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _loadHold();
    _poll = Timer.periodic(const Duration(seconds: 8), (_) => _refresh());
  }

  Future<void> _loadHold() async {
    try {
      final active = await _api.activeHold();
      if (!mounted) return;
      setState(() {
        _hold = active;
        if (active?.eventId == widget.event.id) _clearSelection();
      });
    } catch (_) {
      // Public pricing remains usable if booking history is temporarily offline.
    } finally {
      if (mounted && _checkingHold) setState(() => _checkingHold = false);
    }
  }

  void _expire(Booking hold) {
    if (!mounted || _hold != hold) return;
    setState(() => _hold = null);
    _refresh();
  }

  Future<void> _cancelHold(Booking hold) async {
    final cancel = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cancel this hold?'),
        content:
            const Text('Your tickets will be released for others to book.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep tickets')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Release tickets')),
        ],
      ),
    );
    if (!mounted || cancel != true || _hold != hold || _opening) return;
    setState(() => _opening = true);
    try {
      await DiagnosticsLog.step(
          'Release hold booking=${hold.id}', () => _api.cancel(hold.id));
      if (mounted) setState(() => _hold = null);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) {
        setState(() => _opening = false);
        await _refresh();
      }
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    if (widget.api == null) _api.close();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_eventEnded ||
        _opening ||
        _refreshing ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _refreshing = true;
    try {
      final fresh = await _prices();
      if (!mounted || _opening || ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final previous = _quantities.length;
      final previousTables = _tableIds.length;
      setState(() {
        _tableIds.removeWhere((id) => fresh.offersById[id]?.selectable != true);
        _quantities.removeWhere(
            (id, _) => (fresh.sectionById(id)?.available ?? 0) <= 0);
        _latestMap = fresh;
      });
      if (previousTables != _tableIds.length) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content:
                Text('Table availability changed. Check your selection.')));
      } else if (previous != _quantities.length) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content:
                Text('Sold-out sections removed. Check your quantities.')));
      }
    } catch (_) {
      // The server rechecks capacity under lock before issuing a hold.
    } finally {
      _refreshing = false;
    }
  }

  void _adjust(VenueSection section, int value) {
    if (_opening || _eventEnded) return;
    DiagnosticsLog.event(
        'Quantity event=${widget.event.id} section=${section.id} tickets=$value');
    setState(() {
      if (value == 0) {
        _quantities.remove(section.id);
      } else {
        _quantities[section.id] = value;
      }
    });
  }

  Future<void> _open(SeatMap map, {bool preview = false}) async {
    if (_opening || _checkingHold || _eventEnded) return;
    final active = _hold;
    if (active != null &&
        active.hasActiveHold &&
        active.eventId != widget.event.id) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              'Finish or cancel your reservation for ${active.eventName} first.')));
      return;
    }
    setState(() => _opening = true);
    final quantities = Map<int, int>.of(_quantities);
    final tableIds = _tableIds.toList();
    try {
      if (_endAt == null) {
        // Older list responses may only expose the cutoff in event details.
        try {
          await _detail;
        } catch (_) {
          // Keep pricing usable when only the optional details failed.
        }
        if (!mounted || _eventEnded) return;
      }
      Booking? booking;
      if (active != null &&
          active.hasActiveHold &&
          active.eventId == widget.event.id) {
        final fresh = await DiagnosticsLog.step(
            'Resume booking=${active.id}', () => _api.getBooking(active.id));
        if (!mounted) return;
        if (!fresh.hasActiveHold ||
            fresh.id != active.id ||
            fresh.eventId != widget.event.id) {
          _expire(active);
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('This reservation is no longer pending.')));
          return;
        }
        booking = fresh;
      } else if (preview) {
        DiagnosticsLog.event('Map preview event=${widget.event.id}');
      } else {
        booking = await DiagnosticsLog.step(
            'Reserve by section event=${widget.event.id}',
            () => _api.createBooking(widget.event.id, const [],
                tableIds: tableIds,
                seatedSections: {
                  for (final s in map.sections)
                    if (!s.isGeneralAdmission && quantities.containsKey(s.id))
                      s.id: quantities[s.id]!
                },
                generalAdmission: {
                  for (final s in map.sections)
                    if (s.isGeneralAdmission && quantities.containsKey(s.id))
                      s.id: quantities[s.id]!
                }));
      }
      if (!mounted || _eventEnded) return;
      if (booking != null) {
        _hold = booking;
        _clearSelection();
      }
      final completed = await Navigator.push<bool>(
          context,
          MaterialPageRoute(
              builder: (_) => SeatMapScreen(
                  event: widget.event,
                  eventEndAt: _endAt,
                  api: _api,
                  initialMap: map,
                  quantities: quantities,
                  initialTableIds: tableIds,
                  resuming: active != null && active.id == booking?.id,
                  booking: booking)));
      if (!mounted) return;
      if (completed == true) {
        _hold = null;
        _clearSelection();
      } else {
        // The map may have created or edited the hold before checkout.
        await _loadHold();
      }
    } catch (error) {
      if (error is ApiException &&
          (error.statusCode == 409 || error.statusCode == 404)) {
        await _loadHold();
      }
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) {
        setState(() => _opening = false);
        await _refresh();
      }
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<SeatMap>(
      future: _eventEnded ? null : _initialMap,
      builder: (context, snap) {
        final event = widget.event;
        watchEventEnd(_endAt);
        final ended = _eventEnded;
        final map = ended ? null : _latestMap ?? snap.data;
        final active = ended ? null : _hold;
        final hold =
            active != null && active.eventId == event.id && active.hasActiveHold
                ? active
                : null;
        final selectedTables =
            map?.offers.where((t) => _tableIds.contains(t.id)) ??
                const <TableOffer>[];
        final count = _quantities.values.fold<int>(0, (a, b) => a + b) +
            selectedTables.guests;
        final currency = event.currency ?? 'JOD';
        final soldOut = event.status == 'SOLD_OUT';
        final limit = map?.maxTicketsPerBooking ?? 0;
        final ready = map != null &&
            count <= limit &&
            !soldOut &&
            _tableIds.every((id) => map.offersById[id]?.selectable == true) &&
            _quantities.entries.every((e) =>
                map.sectionById(e.key)?.price != null &&
                (map.sectionById(e.key)?.available ?? 0) >= e.value);
        final insets = MediaQuery.paddingOf(context);
        return PopScope(
            canPop: !_opening,
            child: Scaffold(
              backgroundColor: planBackground,
              body: Stack(children: [
                ListView(padding: EdgeInsets.zero, children: [
                  _Hero(event: event),
                  Padding(
                      padding: EdgeInsets.fromLTRB(
                          16 + insets.left, 22, 16 + insets.right, 24),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(event.name,
                                style: const TextStyle(
                                    fontSize: 23, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 16),
                            _MetaRow(event: event),
                            const SizedBox(height: 16),
                            FutureBuilder<EventDetail>(
                                future: _detail,
                                builder: (context, detail) {
                                  final text = detail.data?.description ?? '';
                                  final photos = detail.data?.hallImageUrls ??
                                      const <String>[];
                                  final video = detail.data?.hallVideo;
                                  if (text.isEmpty &&
                                      photos.isEmpty &&
                                      video == null) {
                                    return const SizedBox.shrink();
                                  }
                                  return Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        if (text.isNotEmpty) ...[
                                          Text(text,
                                              maxLines: _expanded ? null : 3,
                                              overflow: _expanded
                                                  ? null
                                                  : TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                  color: AppColors.muted,
                                                  fontSize: 14,
                                                  height: 1.43)),
                                          InkWell(
                                              onTap: () => setState(
                                                  () => _expanded = !_expanded),
                                              child: Padding(
                                                  padding: const EdgeInsets
                                                      .symmetric(vertical: 6),
                                                  child: Text(
                                                      _expanded
                                                          ? 'Show less'
                                                          : 'More Details',
                                                      style: const TextStyle(
                                                          color:
                                                              ticketOrange)))),
                                        ],
                                        if (photos.isNotEmpty ||
                                            video != null) ...[
                                          if (text.isNotEmpty)
                                            const SizedBox(height: 8),
                                          HallGallery(
                                            key: ValueKey(event.id),
                                            hallName: event.hallName,
                                            video: video,
                                            imageUrls: photos
                                                .map(resolveEventImage)
                                                .toList(growable: false),
                                          ),
                                        ],
                                      ]);
                                }),
                            const SizedBox(height: 14),
                            if (ended)
                              const Text(eventEndedMessage,
                                  style: TextStyle(fontWeight: FontWeight.w600))
                            else if (map == null) ...[
                              if (snap.hasError)
                                Center(
                                    child: TextButton(
                                        onPressed: () => setState(
                                            () => _initialMap = _prices()),
                                        child: const Text(
                                            'Unable to load pricing. Retry')))
                              else
                                const Center(
                                    child: CircularProgressIndicator()),
                            ] else if (hold != null) ...[
                              Text('Your selection',
                                  style:
                                      Theme.of(context).textTheme.titleMedium),
                              const SizedBox(height: 8),
                              Wrap(spacing: 6, runSpacing: 6, children: [
                                for (final t in hold.tables)
                                  Chip(
                                      avatar: const Icon(
                                          Icons.table_restaurant_outlined),
                                      label: Text('${t.name} · ${t.party}')),
                                for (final seat in hold.seats)
                                  Chip(
                                      label: Text(hold.labels
                                          .seat(seat.sectionId, seat.label))),
                                for (final line in hold.generalAdmission)
                                  Chip(
                                      label: Text(
                                          '${hold.labels(line.sectionId, line.sectionName)} × ${line.quantity}')),
                              ]),
                            ] else ...[
                              SizedBox(
                                  width: double.infinity,
                                  child: OutlinedButton.icon(
                                      style: OutlinedButton.styleFrom(
                                          foregroundColor: Colors.white,
                                          side: const BorderSide(
                                              color: Colors.white),
                                          shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(8))),
                                      onPressed: _opening || _checkingHold
                                          ? null
                                          : () => _open(map, preview: true),
                                      icon: const Icon(Icons.event_seat),
                                      label:
                                          const Text('Seating Plan Layout'))),
                              const SizedBox(height: 18),
                              if (map.sections.isEmpty && map.offers.isEmpty)
                                const Text('No tickets available.'),
                              if (map.offers.isNotEmpty)
                                TableOptions(
                                    tables: map.offers,
                                    selected: _tableIds,
                                    remaining:
                                        limit > count ? limit - count : 0,
                                    currency: currency,
                                    soldOut: soldOut,
                                    onToggle: _opening
                                        ? null
                                        : (id) => setState(() {
                                              if (!_tableIds.remove(id)) {
                                                _tableIds.add(id);
                                              }
                                            })),
                              for (final group in map.sectionsByName)
                                PriceGroup(
                                  name: map.sectionLabel(group.first),
                                  rows: [
                                    for (final s in group)
                                      PriceRow(
                                          key: ValueKey(s.id),
                                          section: s,
                                          grouped: group.length > 1,
                                          side: map.sectionSide(s, group),
                                          quantity: _quantities[s.id] ?? 0,
                                          canAdd: count < limit && !_opening,
                                          currency: s.currency ?? currency,
                                          soldOut: soldOut,
                                          onChanged: (n) => _adjust(s, n)),
                                  ],
                                ),
                              if (limit < 1)
                                const Text("Booking configuration unavailable.")
                              else if (count >= limit)
                                Text(
                                    'Maximum $limit ${map.offers.isEmpty ? "tickets" : "guests"} per booking.',
                                    style: const TextStyle(
                                        color: AppColors.muted)),
                              if (count > 0 &&
                                  (selectedTables.any((t) => t.fee > 0) ||
                                      map.sections.any((s) =>
                                          _quantities.containsKey(s.id) &&
                                          s.serviceFeePerTicket > 0)))
                                const Text('Total includes service fees.',
                                    style: TextStyle(
                                        color: AppColors.muted, fontSize: 12)),
                              if (count > 0 && !ready)
                                TextButton(
                                    onPressed: () => setState(() {
                                          _clearSelection();
                                        }),
                                    child: const Text(
                                        'Availability changed. Reset quantities')),
                            ],
                          ])),
                ]),
                Positioned(
                    left: 8,
                    top: MediaQuery.paddingOf(context).top + 4,
                    child: const BackButton(color: Colors.white)),
              ]),
              bottomNavigationBar: hold != null
                  ? SafeArea(
                      minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Row(children: [
                          const Icon(Icons.timer_outlined,
                              color: ticketOrange, size: 18),
                          const SizedBox(width: 6),
                          Expanded(
                              child: Countdown(
                                  key: ValueKey(hold.id),
                                  expiresAt: hold.expiresAt!,
                                  style: const TextStyle(fontSize: 14),
                                  onExpired: () => _expire(hold))),
                          TextButton(
                              onPressed:
                                  _opening ? null : () => _cancelHold(hold),
                              child: const Text('Cancel hold')),
                        ]),
                        SizedBox(
                            width: double.infinity,
                            child: FilledButton(
                                onPressed: _opening || map == null
                                    ? null
                                    : () => _open(map),
                                child: Text(
                                    'Resume booking · ${amount(hold.totalAmount)} ${hold.currency}'))),
                      ]))
                  : count == 0 || map == null
                      ? null
                      : TicketTotal(
                          busy: _opening,
                          total:
                              totalDue(map, _quantities) + selectedTables.cost,
                          currency: currency,
                          onContinue: ready && !_checkingHold
                              ? () => _open(map)
                              : null),
            ));
      });
}

/// Hero poster with tagline + category pill overlaid, matching the Figma detail header.
class _Hero extends StatelessWidget {
  const _Hero({required this.event});
  final EventSummary event;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: MediaQuery.sizeOf(context).width.clamp(300.0, 440.0) * .84,
        width: double.infinity,
        child: Stack(fit: StackFit.expand, children: [
          EventPoster(imageUrl: event.imageUrl),
          const DecoratedBox(
              decoration: BoxDecoration(
                  gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                Color(0x66000000),
                Colors.transparent,
                Color(0xDD101113),
              ],
                      stops: [
                0.0,
                0.35,
                1.0
              ]))),
          Positioned(
              left: 20,
              top: 76,
              right: 20,
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (event.tagline?.isNotEmpty == true) ...[
                      Text(event.tagline!.toUpperCase(),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              letterSpacing: 6,
                              fontWeight: FontWeight.w600)),
                      const SizedBox(height: 4),
                    ],
                  ])),
          Positioned(
              left: 20,
              right: 20,
              bottom: 70,
              child: Text(event.name.toUpperCase(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 42,
                      height: 0.95,
                      letterSpacing: 2,
                      fontWeight: FontWeight.w900,
                      shadows: [
                        Shadow(blurRadius: 18, color: Colors.black54)
                      ]))),
          Positioned(
              left: 20,
              bottom: 20,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                decoration: BoxDecoration(
                    color: AppColors.orange,
                    borderRadius: BorderRadius.circular(20)),
                child: Text(event.category ?? 'Events',
                    style: const TextStyle(
                        color: Colors.black,
                        fontWeight: FontWeight.w800,
                        fontSize: 13)),
              )),
          Positioned(
              right: 20,
              bottom: 20,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                    color: AppColors.orange,
                    borderRadius: BorderRadius.circular(26)),
                child: const Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.ios_share, size: 20, color: Colors.black),
                  SizedBox(width: 14),
                  Icon(Icons.location_on, size: 20, color: Colors.black),
                ]),
              )),
        ]),
      );
}

/// Date-time and venue, side by side like the Figma meta row.
class _MetaRow extends StatelessWidget {
  const _MetaRow({required this.event});
  final EventSummary event;

  @override
  Widget build(BuildContext context) {
    final date = event.startAt == null
        ? 'Date TBA'
        : DateFormat('d MMMM • h:mm a').format(event.startAt!);
    final venueLine = event.hallAddress?.isNotEmpty == true
        ? '${event.hallName} · ${event.hallAddress}'
        : event.hallName;
    return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      const Icon(Icons.calendar_today_outlined,
          size: 16, color: AppColors.orange),
      const SizedBox(width: 6),
      Flexible(
          child: Text(date,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: AppColors.muted, fontWeight: FontWeight.w600))),
      const SizedBox(width: 14),
      const Icon(Icons.location_on_outlined, size: 16, color: AppColors.orange),
      const SizedBox(width: 6),
      Flexible(
          child: Text(venueLine,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: AppColors.muted, fontWeight: FontWeight.w600))),
    ]);
  }
}
