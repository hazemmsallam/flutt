import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config.dart';
import '../diagnostics/diagnostics_log.dart';
import '../models/seat_map.dart';
import 'venue_tour.dart';
import 'viewer_assets.dart';
import 'youtube_video.dart';

/// Only the drawing and map selections cross the viewer boundary. Keep the
/// camera intact when availability or ticket quantities change.
class VenueSession {
  SeatMap? _map;
  String? _geometry;

  String update(SeatMap map, Set<int> selected, Set<int> held,
      {Map<int, int>? gaQuantities,
      Map<int, int>? admissionStock,
      Set<int> selectedTables = const {},
      Set<int> heldTables = const {}}) {
    final geometry = identical(_map, map) ? _geometry! : venueTourJson(map);
    final changed = geometry != _geometry;
    _map = map;
    _geometry = geometry;
    final priced = {
      for (final section in map.sections)
        if (!section.isGeneralAdmission && section.price != null) section.id
    };
    // A zero keeps the area interactive and clears a previous selection.
    // Omitting the field preserves the original seat-only protocol.
    final admissions = {
      if (gaQuantities != null)
        for (final section in map.sections)
          if (section.isGeneralAdmission)
            'section:${section.id}': gaQuantities[section.id] ?? 0
    };
    final freeTables = {
      for (final t in map.offers)
        if (t.selectable || heldTables.contains(t.id)) t.id
    };
    bool seatAvailable(Seat seat) {
      final table = map.tableBySeat[seat.id];
      return table == null
          ? priced.contains(seat.sectionId) &&
              (seat.selectable || held.contains(seat.id))
          : freeTables.contains(table.id);
    }

    final state = jsonEncode({
      'type': changed ? 'layout' : 'state',
      if (admissions.isNotEmpty) 'admissions': admissions,
      if (admissionStock != null && admissions.isNotEmpty)
        'unavailableAdmissions': [
          for (final s in map.sections)
            if (s.isGeneralAdmission &&
                (admissionStock[s.id] ?? s.available) <= 0)
              'section:${s.id}'
        ],
      if (map.offers.isNotEmpty) ...{
        'selectedTableIds': selectedTables.toList(),
        'availableTableIds': freeTables.toList(),
      },
      'selected': [
        ...selected,
        for (final t in map.offers)
          if (selectedTables.contains(t.id)) ...t.seatIds
      ],
      'available': [
        for (final seat in map.seats)
          if (seatAvailable(seat)) seat.id
      ]
    });
    // The drawing is JSON already. A stadium is too large to read and write it again.
    return changed
        ? '{"version":1,"layout":$geometry,${state.substring(1)}'
        : state;
  }

  Seat? requestedSeat(Map<String, dynamic> message) {
    final id = message['seatId'];
    if (message.length != 2 ||
        message['type'] != 'toggleSeat' ||
        id is! int ||
        id <= 0) {
      return null;
    }
    for (final seat in _map?.seats ?? const <Seat>[]) {
      if (seat.id == id) return seat;
    }
    return null;
  }

  int? requestedTable(Map<String, dynamic> message) {
    final id = message['tableId'];
    if (message.length != 2 ||
        message['type'] != 'toggleTable' ||
        id is! int ||
        id <= 0 ||
        id > 9007199254740991) {
      return null;
    }
    return _map?.offersById[id]?.id;
  }

  VenueSection? requestedSection(Map<String, dynamic> message) {
    final id = message['sectionId'];
    if (message.length != 2 ||
        message['type'] != 'chooseAdmission' ||
        id is! int ||
        id <= 0 ||
        id > 9007199254740991) {
      return null;
    }
    final section = _map?.sectionById(id);
    return section != null && section.isGeneralAdmission ? section : null;
  }
}

class DynamicVenue extends StatefulWidget {
  const DynamicVenue(
      {super.key,
      required this.map,
      required this.selected,
      required this.held,
      required this.onToggle,
      this.selectedTables = const {},
      this.heldTables = const {},
      this.onTableTap,
      this.gaQuantities = const {},
      this.admissionStock,
      this.onSectionTap,
      required this.fallback});
  final SeatMap map;
  final Set<int> selected, held;
  final ValueChanged<Seat> onToggle;
  final Set<int> selectedTables, heldTables;
  final ValueChanged<int>? onTableTap;
  final Map<int, int> gaQuantities;
  final Map<int, int>? admissionStock;
  final ValueChanged<VenueSection>? onSectionTap;
  final Widget fallback;

  static bool supports(SeatMap map) =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      ViewerAssets.supports(map, Config.baseUrl);

  @override
  DynamicVenueState createState() => DynamicVenueState();
}

class DynamicVenueState extends State<DynamicVenue> {
  MethodChannel? _channel;
  ViewerAssets? _assets;
  Timer? _timeout;
  Stopwatch? _startup;
  VenueSession _session = VenueSession();
  Map<int, int>? _sentAdmissions;
  bool _ready = false, _rendered = false, _failed = false;
  int _instance = 0;

  bool get _supported => DynamicVenue.supports(widget.map);
  Map<int, int>? get _admissions =>
      widget.onSectionTap == null ? null : widget.gaQuantities;

  @override
  void initState() {
    super.initState();
    _armTimeout();
  }

  void _armTimeout() {
    if (_supported && !_failed) {
      if (kDebugMode) _startup ??= Stopwatch()..start();
      // The limit is for drawing, so it starts once there is something to draw.
      if (!widget.map.complete) return;
      _timeout = Timer(
          const Duration(seconds: 22), () => _fail('startup timeout 22s'));
    } else if (!_supported) {
      final reason = kIsWeb || defaultTargetPlatform != TargetPlatform.android
          ? 'unsupported platform'
          : 'unsupported viewer configuration';
      DiagnosticsLog.event('Server viewer fallback to native 2D: $reason');
    }
  }

  void _detach() {
    _screenUrl = null;
    _screenFrame = null;
    _timeout?.cancel();
    _channel?.setMethodCallHandler(null);
    _channel = null;
    _assets?.close();
    _assets = null;
    _startup = null;
    _session = VenueSession();
    _sentAdmissions = null;
    _ready = _rendered = false;
    _instance++;
  }

  void _logOutcome(String outcome) {
    if (!kDebugMode) return;
    _startup?.stop();
    final stage = switch ((_channel, _ready, _rendered)) {
      (null, _, _) => 'no-platform-view',
      (_, false, _) => 'waiting-ready',
      (_, _, false) => 'waiting-rendered',
      _ => 'rendered',
    };
    final display = widget.map.seatMap3d ? '3D' : '2D';
    DiagnosticsLog.event('Live $display $outcome event=${widget.map.eventId} '
        'stage=$stage startupMs=${_startup?.elapsedMilliseconds} '
        'networkBytes=${_assets?.networkBytes ?? 0} '
        '${_assets?.debugSummary ?? 'files=not-started'}');
  }

  void _fail(String reason) {
    if (!mounted || _failed) return;
    _logOutcome('fallback to 2D: $reason');
    _detach();
    setState(() => _failed = true);
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  @override
  void didUpdateWidget(DynamicVenue oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.map.viewerUrl != widget.map.viewerUrl ||
        oldWidget.map.viewerVersion != widget.map.viewerVersion) {
      _detach();
      _failed = false;
      _armTimeout();
      return;
    }
    if (!oldWidget.map.complete && widget.map.complete) _armTimeout();
    if (_ready &&
        (oldWidget.map != widget.map ||
            !mapEquals(_sentAdmissions, _admissions) ||
            !mapEquals(oldWidget.admissionStock, widget.admissionStock) ||
            !setEquals(oldWidget.selectedTables, widget.selectedTables) ||
            !setEquals(oldWidget.heldTables, widget.heldTables) ||
            !setEquals(oldWidget.selected, widget.selected) ||
            !setEquals(oldWidget.held, widget.held))) {
      _sync();
    }
  }

  void _connect(int id, int instance) {
    if (!mounted || _instance != instance || _failed) return;
    final channel = _channel = MethodChannel('dynamic-venue/$id');
    final assets =
        _assets = ViewerAssets(Config.baseUrl, widget.map.viewerUrl!);
    channel.setMethodCallHandler((call) async {
      if (!mounted || _channel != channel || _instance != instance) return null;
      final raw = call.arguments;
      if (raw is! String) return null;
      if (call.method == 'asset') return assets.read(raw);
      if (call.method != 'message' || raw.length > 256) return null;
      try {
        final message = jsonDecode(raw);
        if (message is! Map<String, dynamic>) return null;
        switch (message['type']) {
          case 'ready':
            if (_ready || message['version'] != 1) {
              _fail('invalid handshake');
              return null;
            }
            _ready = true;
            _sync();
          case 'rendered':
            if (!_ready) {
              _fail('frame before handshake');
              return null;
            }
            _timeout?.cancel();
            if (!_rendered) {
              setState(() => _rendered = true);
              _logOutcome('shown');
            }
          case 'stadiumFrame':
            final values = message['values'];
            if (_rendered &&
                values is List &&
                (values.isEmpty ||
                    (values.length == 8 &&
                        values.every((v) => v is int && v.abs() <= 800000)))) {
              setState(() => _screenFrame = values.isEmpty
                  ? null
                  : values.cast<int>().map((n) => n / 100000).toList());
            }
          case 'playStadiumVideo':
            if (_rendered && ModalRoute.of(context)?.isCurrent == true) {
              unawaited(_openStadiumVideo());
            }
          case 'toggleSeat':
            if (_rendered && ModalRoute.of(context)?.isCurrent == true) {
              final seat = _session.requestedSeat(message);
              if (seat != null) widget.onToggle(seat);
            }
          case 'toggleTable':
            if (_rendered && ModalRoute.of(context)?.isCurrent == true) {
              final id = _session.requestedTable(message);
              if (id != null) widget.onTableTap?.call(id);
            }
          case 'chooseAdmission':
            if (_rendered && ModalRoute.of(context)?.isCurrent == true) {
              final section = _session.requestedSection(message);
              if (section != null) widget.onSectionTap?.call(section);
            }
          case 'error':
            _fail('viewer error');
        }
      } on FormatException {
        _fail('malformed viewer message');
      }
      return null;
    });
    unawaited(_invoke('start'));
  }

  String? _screenUrl;
  List<double>? _screenFrame;
  Map? get _stadium {
    for (final t in widget.map.tables) {
      final media = t.viewerData?['stadiumMedia'];
      if (media is Map) return media;
    }
    return null;
  }

  // The viewer only supplies a normalized projection, never HTML or video IDs.
  Widget _screenPlayer(List<double> p) {
    final id = _stadium?['youtubeId'];
    if (id is! String || !RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(id)) {
      return const SizedBox.shrink();
    }
    return LayoutBuilder(builder: (context, bounds) {
      final w = bounds.maxWidth, h = bounds.maxHeight;
      final matrix = p.every((v) => v == 0)
          ? Matrix4.identity()
          : Matrix4(
              p[0] * w / 640,
              p[1] * h / 640,
              0,
              p[6] / 640,
              p[2] * w / 360,
              p[3] * h / 360,
              0,
              p[7] / 360,
              0,
              0,
              1,
              0,
              p[4] * w,
              p[5] * h,
              0,
              1,
            );
      return ClipRect(
          child: OverflowBox(
        alignment: Alignment.topLeft,
        minWidth: 640,
        maxWidth: 640,
        minHeight: 360,
        maxHeight: 360,
        child: Transform(
            transform: matrix,
            child: YouTubePlayer(videoId: id, key: ValueKey(id), loop: true)),
      ));
    });
  }

  // Never accept a URL from the WebView. Only play the current layout's saved ID.
  Future<void> _openStadiumVideo() async {
    for (final t in widget.map.tables) {
      final media = t.viewerData?['stadiumMedia'];
      if (media is! Map) continue;
      final id = media['youtubeId'];
      if (id is! String || !RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(id)) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 12),
          backgroundColor: Colors.black,
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Align(
                  alignment: Alignment.centerRight,
                  child: CloseButton(
                      color: Colors.white,
                      onPressed: () => Navigator.pop(ctx))),
              Flexible(
                  child: AspectRatio(
                      aspectRatio: 16 / 9, child: YouTubePlayer(videoId: id))),
            ]),
          ),
        ),
      );
      return;
    }
  }

  Future<void> _invoke(String method, [String? data]) async {
    final channel = _channel;
    try {
      await channel?.invokeMethod<void>(method, data);
    } on Exception {
      if (channel == _channel) _fail('platform channel error');
    }
  }

  void _sync() {
    // The viewer may be ready before the seats are here. They follow in didUpdateWidget.
    if (!widget.map.complete) return;
    final clip = _stadium?['mp4Url'];
    if (clip is String && clip != _screenUrl) {
      _screenUrl = clip;
      unawaited(_invoke('stadiumSource', clip));
    }
    final admissions = _admissions;
    _sentAdmissions = admissions == null ? null : Map.of(admissions);
    unawaited(_invoke(
        'send',
        _session.update(widget.map, widget.selected, widget.held,
            gaQuantities: admissions,
            admissionStock: widget.admissionStock,
            selectedTables: widget.selectedTables,
            heldTables: widget.heldTables)));
  }

  bool camera(String action, {int? seatId}) {
    if (!_rendered) return false;
    unawaited(_invoke(
        'send',
        jsonEncode({
          'type': 'camera',
          'action': action,
          if (seatId != null) 'seatId': seatId
        })));
    return true;
  }

  @override
  Widget build(BuildContext context) {
    if (!_supported || _failed) return widget.fallback;
    final instance = _instance;
    return Stack(fit: StackFit.expand, children: [
      AndroidView(
        key: ValueKey(instance),
        viewType: 'dynamic-venue',
        creationParams: {
          'baseUrl': Config.baseUrl,
          'viewerUrl': widget.map.viewerUrl
        },
        creationParamsCodec: const StandardMessageCodec(),
        onPlatformViewCreated: (id) => _connect(id, instance),
        gestureRecognizers: {
          Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer())
        },
      ),
      // Hide the projection without pausing the live stadium feed.
      if (_screenFrame case final frame?)
        Offstage(
            offstage: frame.every((v) => v == 0), child: _screenPlayer(frame)),
      if (!_rendered)
        ColoredBox(
            color: const Color(0xff151421),
            child: Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 14),
              Text(widget.map.seatMap3d
                  ? 'Loading the 3D hall…'
                  : 'Loading the seat map…')
            ]))),
    ]);
  }
}
