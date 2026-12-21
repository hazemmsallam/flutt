import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../api/api_client.dart';
import '../diagnostics/diagnostics_log.dart';
import '../models/event_detail.dart';
import '../models/event_summary.dart';
import '../models/seat_map.dart';
import '../theme/app_theme.dart';
import '../widgets/ticket_plan.dart';
import 'events_screen.dart';
import 'seat_map_screen.dart';

class EventDetailScreen extends StatefulWidget {
  const EventDetailScreen({super.key, required this.event, this.api});
  final ApiClient? api;
  final EventSummary event;
  @override
  State<EventDetailScreen> createState() => _EventDetailScreenState();
}

class _EventDetailScreenState extends State<EventDetailScreen> {
  late final _api = widget.api ?? ApiClient();
  late final Future<EventDetail> _detail = DiagnosticsLog.step(
      'Event details event=${widget.event.id}',
      () => _api.eventDetail(widget.event.id));
  late Future<SeatMap> _seatMap = DiagnosticsLog.step(
      'Pricing event=${widget.event.id}', () => _api.seatMap(widget.event.id));
  bool _expanded = false;
  final _quantities = <int, int>{};
  bool _opening = false;
  bool _refreshing = false;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _poll = Timer.periodic(const Duration(seconds: 8), (_) => _refresh());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_opening || _refreshing || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _refreshing = true;
    try {
      final fresh = await _api.seatMap(widget.event.id);
      if (!mounted || _opening || ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final previous = _quantities.length;
      setState(() {
        _quantities.removeWhere(
            (id, _) => (fresh.sectionById(id)?.available ?? 0) <= 0);
        _seatMap = Future.value(fresh);
      });
      if (previous != _quantities.length) {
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
    if (_opening) return;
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
    if (_opening) return;
    setState(() => _opening = true);
    final quantities = Map<int, int>.of(_quantities);
    if (preview) DiagnosticsLog.event('Map preview event=${widget.event.id}');
    try {
      final booking = preview
          ? null
          : await DiagnosticsLog.step(
              'Reserve by section event=${widget.event.id}',
              () => _api.createBooking(widget.event.id, const [],
                      seatedSections: {
                        for (final s in map.sections)
                          if (!s.isGeneralAdmission &&
                              quantities.containsKey(s.id))
                            s.id: quantities[s.id]!
                      },
                      generalAdmission: {
                        for (final s in map.sections)
                          if (s.isGeneralAdmission &&
                              quantities.containsKey(s.id))
                            s.id: quantities[s.id]!
                      }));
      if (!mounted) {
        if (booking != null) await _api.cancel(booking.id);
        return;
      }
      final completed = await Navigator.push<bool>(
          context,
          MaterialPageRoute(
              builder: (_) => SeatMapScreen(
                  event: widget.event,
                  api: _api,
                  initialMap: map,
                  quantities: preview ? const {} : quantities,
                  booking: booking)));
      if (completed == true) _quantities.clear();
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
  Widget build(BuildContext context) => FutureBuilder<SeatMap>(
      future: _seatMap,
      builder: (context, snap) {
        final event = widget.event;
        final map = snap.data;
        final count = _quantities.values.fold<int>(0, (a, b) => a + b);
        final currency = event.currency ?? 'JOD';
        final soldOut = event.status == 'SOLD_OUT';
        final limit = map?.maxTicketsPerBooking ?? 0;
        final ready = map != null &&
            count <= limit &&
            !soldOut &&
            snap.connectionState == ConnectionState.done &&
            _quantities.entries.every((e) =>
                map.sectionById(e.key)?.price != null &&
                (map.sectionById(e.key)?.available ?? 0) >= e.value);
        return PopScope(
            canPop: !_opening,
            child: Scaffold(
              backgroundColor: planBackground,
              body: Stack(children: [
                ListView(padding: EdgeInsets.zero, children: [
                  _Hero(event: event),
                  Padding(
                      padding: const EdgeInsets.fromLTRB(16, 22, 16, 24),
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
                                  if (text.isEmpty) {
                                    return const SizedBox.shrink();
                                  }
                                  return Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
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
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        vertical: 6),
                                                child: Text(
                                                    _expanded
                                                        ? 'Show less'
                                                        : 'More Details',
                                                    style: const TextStyle(
                                                        color: ticketOrange)))),
                                      ]);
                                }),
                            const SizedBox(height: 14),
                            if (map == null) ...[
                              if (snap.hasError)
                                Center(
                                    child: TextButton(
                                        onPressed: () => setState(() =>
                                            _seatMap = _api.seatMap(event.id)),
                                        child: const Text(
                                            'Unable to load pricing. Retry')))
                              else
                                const Center(
                                    child: CircularProgressIndicator()),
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
                                      onPressed: _opening
                                          ? null
                                          : () => _open(map, preview: true),
                                      icon: const Icon(Icons.event_seat),
                                      label:
                                          const Text('Seating Plan Layout'))),
                              const SizedBox(height: 18),
                              if (map.sections.isEmpty)
                                const Text('No tickets available.'),
                              for (final s in map.sections)
                                PriceRow(
                                    section: s,
                                    sectionLabel: map.sectionLabel(s),
                                    quantity: _quantities[s.id] ?? 0,
                                    canAdd: count < limit && !_opening,
                                    currency: s.currency ?? currency,
                                    soldOut: soldOut,
                                    onChanged: (n) => _adjust(s, n)),
                              if (limit < 1)
                                const Text("Booking configuration unavailable.")
                              else if (count >= limit)
                                Text('Maximum $limit tickets per booking.',
                                    style: const TextStyle(
                                        color: AppColors.muted)),
                              if (count > 0 &&
                                  map.sections.any((s) =>
                                      _quantities.containsKey(s.id) &&
                                      s.serviceFeePerTicket > 0))
                                const Text('Total includes service fees.',
                                    style: TextStyle(
                                        color: AppColors.muted, fontSize: 12)),
                              if (count > 0 &&
                                  !ready &&
                                  snap.connectionState == ConnectionState.done)
                                TextButton(
                                    onPressed: () => setState(() {
                                          _quantities.clear();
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
              bottomNavigationBar: count == 0 || map == null
                  ? null
                  : TicketTotal(
                      busy: _opening,
                      total: totalDue(map, _quantities),
                      currency: currency,
                      onContinue: ready ? () => _open(map) : null),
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
