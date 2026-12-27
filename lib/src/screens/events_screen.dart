import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../api/api_client.dart';
import '../config.dart';
import '../diagnostics/diagnostics_log.dart';
import '../models/booking.dart';
import '../models/event_summary.dart';
import '../theme/app_theme.dart';
import '../widgets/countdown.dart';
import '../widgets/event_end_timer.dart';
import 'bookings_screen.dart';
import 'event_detail_screen.dart';

class EventsScreen extends StatefulWidget {
  const EventsScreen({
    super.key,
    this.api,
    this.restoreOrientations = const [],
  });

  final ApiClient? api;

  /// Host orientation policy on exit. An empty list returns control to the OS.
  final List<DeviceOrientation> restoreOrientations;

  @override
  State<EventsScreen> createState() => _EventsScreenState();
}

class _EventsScreenState extends State<EventsScreen> with EventEndTimer {
  late final _api = widget.api ?? ApiClient();
  late Future<List<EventSummary>> _future;
  String _query = '';
  String _category = 'All';
  Booking? _hold;
  int _lookup = 0;

  Future<void> _refreshHold() async {
    final request = ++_lookup;
    try {
      final hold = await _api.activeHold();
      if (mounted && request == _lookup) setState(() => _hold = hold);
    } catch (_) {
      // A failed personal request must not interrupt the public events feed.
      if (mounted && request == _lookup) setState(() => _hold = null);
    }
  }

  Future<void> _openEvent(EventSummary event) async {
    await Navigator.push<void>(
        context,
        MaterialPageRoute(
            builder: (_) => EventDetailScreen(event: event, api: _api)));
    if (mounted) await _refreshHold();
  }

  @override
  void dispose() {
    unawaited(
        SystemChrome.setPreferredOrientations(widget.restoreOrientations));
    if (widget.api == null) _api.close();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    // This route stays mounted under the booking flow, including in a host app.
    unawaited(SystemChrome.setPreferredOrientations(
        const [DeviceOrientation.portraitUp]));
    _future = DiagnosticsLog.step('Events', _api.availableEvents);
    _refreshHold();
  }

  Future<void> _reload() async {
    setState(
        () => _future = DiagnosticsLog.step('Events', _api.availableEvents));
    _refreshHold();
    await _future;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
            child: FutureBuilder<List<EventSummary>>(
          future: _future,
          builder: (context, snapshot) {
            final events = snapshot.data ?? <EventSummary>[];
            final hold = _hold;
            final now = DateTime.now();
            DateTime? nextEnd;
            for (final end in [
              hold?.eventEndAt,
              for (final event in events) event.endAt
            ]) {
              if (end != null &&
                  end.isAfter(now) &&
                  (nextEnd == null || end.isBefore(nextEnd))) {
                nextEnd = end;
              }
            }
            watchEventEnd(nextEnd);
            final heldEvent = events
                .where((e) =>
                    e.id == hold?.eventId && !eventHasEnded(e.endAt, now))
                .firstOrNull;
            final categories = [
              'All',
              ...{
                for (final e in events)
                  if (e.category?.isNotEmpty == true) e.category!
              }
            ];
            final filtered = events.where((e) {
              final q = _query.toLowerCase();
              return (_category == 'All' || e.category == _category) &&
                  (e.name.toLowerCase().contains(q) ||
                      e.hallName.toLowerCase().contains(q) ||
                      (e.hallAddress?.toLowerCase().contains(q) ?? false) ||
                      (e.category?.toLowerCase().contains(q) ?? false));
            }).toList();
            final feed = RefreshIndicator(
              onRefresh: _reload,
              child: CustomScrollView(slivers: [
                SliverToBoxAdapter(
                    child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          const Expanded(
                              child: Text('Events',
                                  style: TextStyle(
                                      fontSize: 32,
                                      fontWeight: FontWeight.w900))),
                          IconButton.filledTonal(
                            tooltip: 'My tickets',
                            onPressed: () async {
                              await Navigator.push<void>(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) => const BookingsScreen()));
                              if (mounted) await _refreshHold();
                            },
                            icon:
                                const Icon(Icons.confirmation_number_outlined),
                          ),
                        ]),
                        const Text('Book amazing events',
                            style: TextStyle(
                                color: AppColors.muted, fontSize: 16)),
                        const SizedBox(height: 24),
                        TextField(
                          onChanged: (value) =>
                              setState(() => _query = value.trim()),
                          decoration: const InputDecoration(
                              hintText: 'Search events or venues',
                              prefixIcon: Icon(Icons.search)),
                        ),
                        const SizedBox(height: 20),
                      ]),
                )),
                SliverToBoxAdapter(
                    child: SizedBox(
                        height: 48,
                        child: ListView.separated(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          scrollDirection: Axis.horizontal,
                          itemCount: categories.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 8),
                          itemBuilder: (_, i) => ChoiceChip(
                            label: Text(categories[i]),
                            selected: _category == categories[i],
                            onSelected: (_) =>
                                setState(() => _category = categories[i]),
                          ),
                        ))),
                const SliverToBoxAdapter(child: SizedBox(height: 18)),
                if (snapshot.connectionState != ConnectionState.done)
                  const SliverFillRemaining(
                      child: Center(child: CircularProgressIndicator()))
                else if (snapshot.hasError)
                  SliverFillRemaining(
                      child: _Message('${snapshot.error}', onRetry: _reload))
                else if (filtered.isEmpty)
                  SliverFillRemaining(
                      child: _Message(events.isEmpty
                          ? 'No events available right now.'
                          : 'No events match your search.'))
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
                    sliver: SliverList.separated(
                      itemCount: filtered.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 18),
                      itemBuilder: (_, i) => _EventCard(
                          event: filtered[i],
                          onTap: () => _openEvent(filtered[i])),
                    ),
                  ),
              ]),
            );
            return Column(children: [
              Expanded(child: feed),
              if (hold != null && hold.hasActiveHold && heldEvent != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
                  child: ListTile(
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                    tileColor: AppColors.surface,
                    leading: const Icon(Icons.timer_outlined,
                        color: AppColors.orange),
                    title: const Text('Pending reservation'),
                    subtitle: Text(heldEvent.name,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: Countdown(
                      key: ValueKey(hold.id),
                      expiresAt: hold.expiresAt!,
                      style: const TextStyle(
                          color: AppColors.orange, fontSize: 13),
                      onExpired: () {
                        if (mounted && _hold == hold) {
                          setState(() => _hold = null);
                        }
                      },
                    ),
                    onTap: () => _openEvent(heldEvent),
                  ),
                ),
            ]);
          },
        )),
      );
}

class _EventCard extends StatelessWidget {
  const _EventCard({required this.event, required this.onTap});
  final VoidCallback onTap;
  final EventSummary event;

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(20)),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
                height: 200,
                width: double.infinity,
                child: Stack(fit: StackFit.expand, children: [
                  EventPoster(imageUrl: event.imageUrl),
                  if (eventHasEnded(event.endAt))
                    const Positioned(
                        top: 14,
                        right: 14,
                        child: _Badge('Ended', color: Color(0xFF555963)))
                  else if (event.status == 'SOLD_OUT')
                    const Positioned(
                        top: 14,
                        right: 14,
                        child: _Badge('Sold out', color: Color(0xFFBD3939)))
                  else if (event.featured)
                    const Positioned(
                        top: 14,
                        right: 14,
                        child: _Badge('Featured', color: AppColors.orange)),
                ])),
            Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(event.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 20, fontWeight: FontWeight.w800)),
                        ),
                        const SizedBox(width: 8),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 112),
                          child: _Badge(
                              event.category?.trim().isNotEmpty == true
                                  ? event.category!.trim()
                                  : 'Event'),
                        ),
                      ],
                    ),
                    if (event.tagline?.isNotEmpty == true) ...[
                      const SizedBox(height: 4),
                      Text(event.tagline!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: AppColors.muted)),
                    ],
                    const SizedBox(height: 12),
                    _IconText(
                        Icons.calendar_today_outlined,
                        event.startAt == null
                            ? 'Date TBA'
                            : DateFormat('EEE, d MMM • h:mm a')
                                .format(event.startAt!)),
                    const SizedBox(height: 8),
                    _IconText(Icons.location_on_outlined, event.locationLabel),
                    const SizedBox(height: 14),
                    Align(
                        alignment: Alignment.centerRight,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 9),
                          decoration: BoxDecoration(
                              color: AppColors.orange,
                              borderRadius: BorderRadius.circular(30)),
                          child: Text(
                              event.startingPrice == null ||
                                      eventHasEnded(event.endAt)
                                  ? 'View details  ›'
                                  : 'From ${event.startingPrice!.toStringAsFixed(2)} ${event.currency ?? 'JOD'}',
                              style: const TextStyle(
                                  color: Colors.black,
                                  fontWeight: FontWeight.w800)),
                        )),
                  ],
                )),
          ]),
        ),
      );
}

class EventPoster extends StatelessWidget {
  const EventPoster({super.key, this.imageUrl, this.fit = BoxFit.cover});
  final BoxFit fit;
  final String? imageUrl;
  @override
  Widget build(BuildContext context) {
    if (imageUrl?.isNotEmpty == true) {
      return Image.network(
        resolveEventImage(imageUrl!),
        fit: fit,
        frameBuilder: fit == BoxFit.contain
            ? (context, child, frame, _) =>
                frame == null ? const AspectRatio(aspectRatio: 16 / 9) : child
            : null,
        errorBuilder: (_, __, ___) => const _PosterFallback(),
      );
    }
    return const _PosterFallback();
  }
}

/// Only local uploads need the phone's API origin. Keep CDN signatures intact.
String resolveEventImage(String stored) {
  final value = stored.trim();
  final src = Uri.tryParse(value);
  final base = Uri.parse(Config.baseUrl);
  if (src == null) return value;
  if (!src.hasAuthority) return base.resolveUri(src).toString();
  if (const {'localhost', '127.0.0.1', '::1', '10.0.2.2'}.contains(src.host) &&
      src.path.startsWith('/uploads/')) {
    return base
        .replace(path: src.path, query: src.hasQuery ? src.query : null)
        .toString();
  }
  return src.hasScheme ? value : base.resolveUri(src).toString();
}

class _PosterFallback extends StatelessWidget {
  const _PosterFallback();
  @override
  Widget build(BuildContext context) => Container(
        decoration: const BoxDecoration(
            gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF5B231A), Color(0xFFAA401A), Color(0xFF241D31)],
        )),
        child: const Center(
            child: Icon(Icons.theater_comedy_outlined,
                size: 80, color: Color(0x88FFFFFF))),
      );
}

class _Badge extends StatelessWidget {
  const _Badge(this.text, {this.color = AppColors.raised});
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
            color: color, borderRadius: BorderRadius.circular(20)),
        child: Text(text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
      );
}

class _IconText extends StatelessWidget {
  const _IconText(this.icon, this.text);
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Row(children: [
        Icon(icon, size: 17, color: AppColors.orange),
        const SizedBox(width: 8),
        Expanded(
            child: Text(text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AppColors.muted))),
      ]);
}

class _Message extends StatelessWidget {
  const _Message(this.message, {this.onRetry});
  final String message;
  final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) => Center(
          child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.event_busy_outlined,
              size: 48, color: AppColors.muted),
          const SizedBox(height: 12),
          Text(message, textAlign: TextAlign.center),
          if (onRetry != null) ...[
            const SizedBox(height: 12),
            FilledButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ],
      ));
}
