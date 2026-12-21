import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config.dart';
import '../theme/app_theme.dart';

/// Inline video controls. The Android bridge owns the decoder and texture.
class VenueVideo extends StatefulWidget {
  const VenueVideo({super.key, required this.path});
  final String path;

  @override
  State<VenueVideo> createState() => _VenueVideoState();
}

class _VenueVideoState extends State<VenueVideo> with WidgetsBindingObserver {
  static const _player = MethodChannel('ticketing/venue_video');
  int? _texture;
  Timer? _timer;
  double _aspect = 16 / 9;
  int _duration = 0, _position = 0;
  bool _playing = false, _ended = false, _failed = false;
  bool _reading = false, _dragging = false, _foreground = true;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _open();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground && _texture != null) _command('pause');
  }

  static Future<void> _release(int? id) async {
    try {
      await _player.invokeMethod<void>('dispose', {'textureId': id});
    } on MissingPluginException {
      // The host may not have registered video support yet.
    } on PlatformException {
      // The engine may already be shutting down.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _generation++;
    unawaited(_release(_texture));
    super.dispose();
  }

  void _fail(int generation) {
    if (!mounted || generation != _generation) return;
    _generation++;
    _timer?.cancel();
    unawaited(_release(_texture));
    setState(() {
      _failed = true;
      _playing = false;
      _texture = null;
    });
  }

  Future<void> _open() async {
    final generation = ++_generation;
    if (_failed) setState(() => _failed = false);
    try {
      final args = {
        'url': Uri.parse(Config.baseUrl).resolve(widget.path).toString(),
      };
      final data = await _player.invokeMapMethod<String, dynamic>('open', args);
      final id = data!['textureId'] as int;
      if (!mounted || generation != _generation) {
        await _release(id);
        return;
      }
      setState(() {
        _texture = id;
        _aspect = (data['width'] as int) / (data['height'] as int);
        _duration = data['durationMs'] as int;
        _position = 0;
        _ended = false;
      });
      if (_foreground) await _command('play');
      if (!mounted || generation != _generation) return;
      _timer =
          Timer.periodic(const Duration(milliseconds: 300), (_) => _poll());
    } catch (_) {
      _fail(generation);
    }
  }

  Future<void> _command(String method) async {
    final generation = _generation;
    final id = _texture;
    if (id == null) return;
    try {
      await _player.invokeMethod<void>(method, {
        'textureId': id,
        if (method == 'seek') 'positionMs': _position,
      });
      if (!mounted || generation != _generation) return;
      setState(() {
        if (method == 'play') {
          if (_ended) _position = 0;
          _playing = true;
          _ended = false;
        } else if (method == 'pause') {
          _playing = false;
        } else if (method == 'seek') {
          _ended = false;
        }
      });
    } catch (_) {
      _fail(generation);
    }
  }

  Future<void> _poll() async {
    if (!_playing || _reading || _dragging || !_foreground) return;
    _reading = true;
    final generation = _generation;
    try {
      final status = await _player.invokeMapMethod<String, dynamic>(
          'position', {'textureId': _texture});
      if (!mounted || generation != _generation || _dragging || !_playing) {
        return;
      }
      setState(() {
        _position = (status!['positionMs'] as int).clamp(0, _duration);
        _ended = status['completed'] == true;
        _playing = status['playing'] == true && !_ended;
      });
    } catch (_) {
      _fail(generation);
    } finally {
      _reading = false;
    }
  }

  String _time(int ms) =>
      '${ms ~/ 60000}:${(ms ~/ 1000 % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    void toggle() => _command(_playing ? 'pause' : 'play');
    return LayoutBuilder(builder: (context, bounds) {
      final small = bounds.maxHeight < 170;
      final image = Center(
          child: _failed
              ? Column(mainAxisSize: MainAxisSize.min, children: [
                  const Text('Video unavailable'),
                  TextButton(onPressed: _open, child: const Text('Retry')),
                ])
              : _texture == null
                  ? const CircularProgressIndicator(color: AppColors.orange)
                  : GestureDetector(
                      onTap: toggle,
                      child: AspectRatio(
                        aspectRatio: _aspect,
                        child: Stack(fit: StackFit.expand, children: [
                          Texture(textureId: _texture!),
                          if (!_playing)
                            Center(
                                child: CircleAvatar(
                                    backgroundColor: Colors.black54,
                                    radius: 28,
                                    child: Icon(
                                        _ended
                                            ? Icons.replay
                                            : Icons.play_arrow_rounded,
                                        color: Colors.white,
                                        size: 34))),
                        ]),
                      ),
                    ));
      if (small) {
        return Stack(fit: StackFit.expand, children: [
          image,
          if (_texture != null)
            PositionedDirectional(
              bottom: 0,
              end: 0,
              child: IconButton(
                tooltip: _playing
                    ? 'Pause'
                    : _ended
                        ? 'Replay'
                        : 'Play',
                style: IconButton.styleFrom(
                    backgroundColor: Colors.black45,
                    foregroundColor: Colors.white),
                iconSize: 18,
                onPressed: toggle,
                icon: Icon(_playing
                    ? Icons.pause_rounded
                    : _ended
                        ? Icons.replay
                        : Icons.play_arrow_rounded),
              ),
            ),
        ]);
      }
      return Column(children: [
        Expanded(child: image),
        if (_texture != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 2, 8, 2),
            child: Row(children: [
              IconButton(
                  tooltip: _playing
                      ? 'Pause'
                      : _ended
                          ? 'Replay'
                          : 'Play',
                  icon: Icon(_playing
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded),
                  onPressed: toggle),
              Text(_time(_position)),
              Expanded(
                  child: Slider(
                activeColor: AppColors.orange,
                value: _position.toDouble(),
                max: _duration.toDouble(),
                onChangeStart: (_) => _dragging = true,
                onChanged: (value) => setState(() => _position = value.round()),
                onChangeEnd: (_) async {
                  await _command('seek');
                  _dragging = false;
                },
              )),
              Text(_time(_duration)),
            ]),
          )
      ]);
    });
  }
}
