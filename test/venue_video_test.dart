import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ticketing_mobile/src/config.dart';
import 'package:ticketing_mobile/src/models/event_detail.dart';
import 'package:ticketing_mobile/src/widgets/hall_gallery.dart';

const _channel = MethodChannel('ticketing/venue_video');
const _upload = '/uploads/0123456789abcdef0123456789abcdef.mp4';
const _prepared = {
  'textureId': 42,
  'width': 1280,
  'height': 720,
  'durationMs': 12000,
};

class _VideoBridge {
  final calls = <MethodCall>[];
  bool completed = false;
  bool failOpen = false;
  final Completer<Map<String, int>>? pending;

  _VideoBridge({this.pending}) {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'open':
          if (failOpen) throw PlatformException(code: 'video_error');
          if (pending != null) return pending!.future;
          return _prepared;
        case 'position':
          return {
            'positionMs': completed ? 12000 : 3000,
            'playing': !completed,
            'completed': completed,
          };
        default:
          return null;
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
  }

  Iterable<MethodCall> commands(String method) =>
      calls.where((call) => call.method == method);
}

// Playback polls and the buffering spinner can keep scheduling frames.
Future<void> _pumpTransition(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
  await t.pump();
}

Future<void> _show(WidgetTester t) async {
  t.view.physicalSize = const Size(390, 844);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: Column(children: [
          const Text('Event details'),
          HallGallery(
            hallName: 'Palace',
            imageUrls: const [],
            video: HallVideo.fromHall({
              'video': {'type': 'SERVICE', 'url': _upload},
            }),
          ),
        ]),
      ),
    ),
  ));
  expect(find.byType(Texture), findsNothing);
  final tile = t.getRect(find.bySemanticsLabel('Play venue video'));
  await t.tap(find.bySemanticsLabel('Play venue video'));
  await _pumpTransition(t);
  expect(t.getRect(find.byKey(const ValueKey('venue-video-slot'))), tile);
}

Future<void> _close(WidgetTester t) async {
  await t.tap(find.byTooltip('Close video'));
  await _pumpTransition(t);
  expect(find.text('Event details'), findsOneWidget);
  expect(find.bySemanticsLabel('Play venue video'), findsOneWidget);
  expect(find.byType(Texture), findsNothing);
}

void main() {
  testWidgets('inline video survives full screen, restore and Android back',
      (t) async {
    final bridge = _VideoBridge();
    await _show(t);

    void expectInline() {
      expect(find.text('Event details'), findsOneWidget);
      expect(find.byTooltip('Full screen'), findsOneWidget);
      expect(find.byTooltip('Exit full screen'), findsNothing);
      final inline = find.descendant(
          of: find.byType(HallGallery), matching: find.byType(Texture));
      expect(t.widget<Texture>(inline).textureId, 42);
    }

    expectInline();
    await t.tap(find.byTooltip('Full screen'));
    await _pumpTransition(t);
    expect(find.byTooltip('Exit full screen'), findsOneWidget);
    await t.tap(find.byTooltip('Pause'));
    await _pumpTransition(t);
    expect(bridge.commands('pause').single.arguments, {'textureId': 42});
    await t.tap(find.byTooltip('Exit full screen'));
    await _pumpTransition(t);
    expectInline();
    expect(find.byTooltip('Play'), findsOneWidget);

    await t.tap(find.byTooltip('Full screen'));
    await _pumpTransition(t);
    expect(find.byTooltip('Exit full screen'), findsOneWidget);
    await t.binding.handlePopRoute();
    await _pumpTransition(t);
    expectInline();
    expect(find.byTooltip('Play'), findsOneWidget);
    expect(bridge.commands('open'), hasLength(1));
    expect(bridge.commands('play'), hasLength(1));
    expect(bridge.commands('dispose'), isEmpty);

    await _close(t);
    expect(bridge.commands('dispose').single.arguments, {'textureId': 42});
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'video opens on the API host, pauses, seeks, replays and releases',
      (t) async {
    final bridge = _VideoBridge();
    await _show(t);
    expect(bridge.commands('open').single.arguments,
        {'url': Uri.parse(Config.baseUrl).resolve(_upload).toString()});
    expect(bridge.commands('play').single.arguments, {'textureId': 42});
    expect(t.widget<Texture>(find.byType(Texture)).textureId, 42);
    await t.tap(find.byTooltip('Full screen'));
    await _pumpTransition(t);
    expect(find.text('0:12'), findsOneWidget);

    await t.tap(find.byTooltip('Pause'));
    await _pumpTransition(t);
    expect(bridge.commands('pause').single.arguments, {'textureId': 42});
    final polls = bridge.commands('position').length;
    await t.pump(const Duration(seconds: 1));
    expect(bridge.commands('position'), hasLength(polls));

    final slider = t.widget<Slider>(find.byType(Slider));
    slider.onChangeStart!(slider.value);
    slider.onChanged!(6000);
    slider.onChangeEnd!(6000);
    await _pumpTransition(t);
    expect(bridge.commands('seek').single.arguments,
        {'textureId': 42, 'positionMs': 6000});
    expect(find.text('0:06'), findsOneWidget);

    bridge.completed = true;
    await t.tap(find.byTooltip('Play'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
    await t.pump();
    expect(find.byTooltip('Replay'), findsOneWidget);
    expect(t.widget<Slider>(find.byType(Slider)).value, 12000);
    bridge.completed = false;
    await t.tap(find.byTooltip('Replay'));
    await t.pump();
    await t.pump();
    expect(bridge.commands('play'), hasLength(3));
    expect(t.widget<Slider>(find.byType(Slider)).value, 0);
    expect(find.byTooltip('Pause'), findsOneWidget);
    await t.tap(find.byTooltip('Exit full screen'));
    await _pumpTransition(t);

    await _close(t);
    expect(bridge.commands('dispose').single.arguments, {'textureId': 42});
    final count = bridge.calls.length;
    await t.pump(const Duration(seconds: 1));
    expect(bridge.calls, hasLength(count));
  });

  testWidgets('an open failure offers a retry without starting playback',
      (t) async {
    final bridge = _VideoBridge()..failOpen = true;
    await _show(t);
    expect(find.text('Video unavailable'), findsOneWidget);
    expect(bridge.commands('play'), isEmpty);
    expect(find.byType(Texture), findsNothing);
    bridge.failOpen = false;
    await t.tap(find.text('Retry'));
    await _pumpTransition(t);
    expect(bridge.commands('open'), hasLength(2));
    expect(bridge.commands('play'), hasLength(1));
    expect(find.byType(Texture), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
    await _close(t);
  });

  testWidgets('closing while preparing releases a late texture without playing',
      (t) async {
    final pending = Completer<Map<String, int>>();
    final bridge = _VideoBridge(pending: pending);
    await _show(t);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await _close(t);
    expect(bridge.commands('dispose').single.arguments, {'textureId': null});
    pending.complete(_prepared);
    await t.pump();
    await t.pump();
    expect(bridge.commands('dispose').last.arguments, {'textureId': 42});
    expect(bridge.commands('play'), isEmpty);
    expect(t.takeException(), isNull);
  });
}
