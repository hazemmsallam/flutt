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

/// Only the drawing and seat IDs cross the viewer boundary. Keep the camera
/// intact when an availability poll or a selection changes only seat state.
class VenueSession {
  SeatMap? _map;
  String? _geometry;

  String update(SeatMap map, Set<int> selected, Set<int> held) {
    final geometry = identical(_map, map) ? _geometry! : venueTourJson(map);
    final changed = geometry != _geometry;
    _map = map;
    _geometry = geometry;
    final priced = {
      for (final section in map.sections)
        if (!section.isGeneralAdmission && section.price != null) section.id
    };
    return jsonEncode({
      'type': changed ? 'layout' : 'state',
      if (changed) ...{'version': 1, 'layout': jsonDecode(geometry)},
      'selected': selected.toList(),
      'available': [
        for (final seat in map.seats)
          if (priced.contains(seat.sectionId) &&
              (seat.selectable || held.contains(seat.id)))
            seat.id
      ]
    });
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
}

class DynamicVenue extends StatefulWidget {
  const DynamicVenue(
      {super.key,
      required this.map,
      required this.selected,
      required this.held,
      required this.onToggle,
      required this.fallback});
  final SeatMap map;
  final Set<int> selected, held;
  final ValueChanged<Seat> onToggle;
  final Widget fallback;

  @override
  DynamicVenueState createState() => DynamicVenueState();
}

class DynamicVenueState extends State<DynamicVenue> {
  MethodChannel? _channel;
  ViewerAssets? _assets;
  Timer? _timeout;
  VenueSession _session = VenueSession();
  bool _ready = false, _rendered = false, _failed = false;
  int _instance = 0;

  bool get _supported =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      ViewerAssets.supports(widget.map, Config.baseUrl);

  @override
  void initState() {
    super.initState();
    _armTimeout();
  }

  void _armTimeout() {
    if (_supported && !_failed) {
      _timeout = Timer(
          const Duration(seconds: 22), () => _fail('startup timeout 22s'));
    } else if (!_supported) {
      final reason = kIsWeb || defaultTargetPlatform != TargetPlatform.android
          ? 'unsupported platform'
          : 'unsupported viewer configuration';
      DiagnosticsLog.event('Live 3D fallback to 2D: $reason');
    }
  }

  void _detach() {
    _timeout?.cancel();
    _channel?.setMethodCallHandler(null);
    _channel = null;
    _assets?.close();
    _assets = null;
    _session = VenueSession();
    _ready = _rendered = false;
    _instance++;
  }

  void _fail(String reason) {
    if (!mounted || _failed) return;
    DiagnosticsLog.event('Live 3D fallback to 2D: $reason');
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
    } else if (_ready &&
        (oldWidget.map != widget.map ||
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
              DiagnosticsLog.event('Live 3D shown event=${widget.map.eventId}');
              setState(() => _rendered = true);
            }
          case 'toggleSeat':
            if (_rendered && ModalRoute.of(context)?.isCurrent == true) {
              final seat = _session.requestedSeat(message);
              if (seat != null) widget.onToggle(seat);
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

  Future<void> _invoke(String method, [String? data]) async {
    final channel = _channel;
    try {
      await channel?.invokeMethod<void>(method, data);
    } on Exception {
      if (channel == _channel) _fail('platform channel error');
    }
  }

  void _sync() => unawaited(_invoke(
      'send', _session.update(widget.map, widget.selected, widget.held)));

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
      if (!_rendered)
        const ColoredBox(
            color: Color(0xff151421),
            child: Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              CircularProgressIndicator(),
              SizedBox(height: 14),
              Text('Loading the 3D hall…')
            ]))),
    ]);
  }
}
