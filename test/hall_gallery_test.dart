import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ticketing_mobile/src/api/api_client.dart';
import 'package:ticketing_mobile/src/config.dart';
import 'package:ticketing_mobile/src/models/booking.dart';
import 'package:ticketing_mobile/src/models/event_detail.dart';
import 'package:ticketing_mobile/src/models/event_summary.dart';
import 'package:ticketing_mobile/src/models/seat_map.dart';
import 'package:ticketing_mobile/src/screens/event_detail_screen.dart';
import 'package:ticketing_mobile/src/screens/events_screen.dart';
import 'package:ticketing_mobile/src/theme/app_theme.dart';
import 'package:ticketing_mobile/src/widgets/hall_gallery.dart';

const first = '/uploads/0123456789abcdef0123456789abcdef.jpg';
const second = '/uploads/11aa22bb33cc44dd55ee66ff77889900.webp';

const clip = '/uploads/0123456789abcdef0123456789abcdef.mp4';
const service = {'type': 'SERVICE', 'url': clip};
const youtubeId = 'AX_-1234567';
const thumbnail = 'https://i.ytimg.com/vi/$youtubeId/hqdefault.jpg';
const youtube = {'type': 'YOUTUBE', 'videoId': youtubeId};
const youtubeChannel = MethodChannel('ticketing/youtube');

class _PhotoApi extends ApiClient {
  _PhotoApi(this.images, {this.video});
  final Map<String, String>? video;
  final List<String> images;
  int requests = 0;

  @override
  Future<List<Booking>> myBookings() async => [];

  @override
  Future<EventDetail> eventDetail(int eventId) async {
    requests++;
    return EventDetail.fromJson({
      'hall': {'imageUrls': images, 'video': video},
    });
  }

  @override
  Future<SeatMap> seatMap(int eventId, {bool seats = true}) async =>
      SeatMap.fromJson({'eventId': eventId, 'maxTicketsPerBooking': 5});
}

Future<void> showDetail(WidgetTester t, ApiClient api,
    {Size size = const Size(360, 820)}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: EventDetailScreen(
          event: EventSummary.fromJson({
            'id': 9,
            'name': 'Symphony',
            'hallName': 'Gallery Hall',
            'status': 'PUBLISHED',
          }),
          api: api)));
  await t.pumpAndSettle();
}

Future<void> cachePhotos(WidgetTester t, List<String> paths) async {
  for (final path in paths) {
    for (final width in <int?>[null, 360, 640]) {
      final key = await ResizeImage.resizeIfNeeded(width, null,
              NetworkImage(path == thumbnail ? path : resolveEventImage(path)))
          .obtainKey(ImageConfiguration.empty);
      final image =
          await t.runAsync(() => createTestImage(width: 16, height: 9));
      imageCache.putIfAbsent(
          key,
          () => OneFrameImageStreamCompleter(
              SynchronousFuture(ImageInfo(image: image!))));
      addTearDown(() => imageCache.evict(key));
    }
  }
}

void main() {
  test('legacy and service MP4 videos only accept uploaded paths', () {
    HallVideo? legacy(Object? url) => EventDetail.fromJson({
          'hall': {'videoUrl': url}
        }).hallVideo;
    HallVideo? structured(Object? url) => EventDetail.fromJson({
          'hall': {
            'video': {'type': 'SERVICE', 'url': url},
          }
        }).hallVideo;
    expect((legacy(clip) as ServiceVideo).path, clip);
    expect((structured(clip) as ServiceVideo).path, clip);
    for (final bad in [
      null,
      false,
      '',
      first,
      'https://invalid.example$clip',
      '$clip?token=x',
      '/uploads/../$clip'
    ]) {
      expect(legacy(bad), isNull);
      expect(structured(bad), isNull);
    }
  });

  test('structured video overrides legacy URL even if removed or malformed',
      () {
    HallVideo? parse(Object? video) => EventDetail.fromJson({
          'hall': {'video': video, 'videoUrl': clip}
        }).hallVideo;
    expect((parse(youtube) as YouTubeVideo).videoId, youtubeId);
    for (final bad in [
      null,
      false,
      clip,
      {},
      {'type': 'UNKNOWN', 'url': clip},
      {'type': 'YOUTUBE', 'url': clip},
      for (final id in [
        null,
        1,
        'short',
        '${youtubeId}1',
        'abcdefghij/',
        'https://youtu.be/$youtubeId'
      ])
        {'type': 'YOUTUBE', 'videoId': id},
    ]) {
      expect(parse(bad), isNull);
    }
    expect(
        EventDetail.fromJson({
          'hall': {'id': 4}
        }).hallVideo,
        isNull);
  });

  testWidgets('YouTube starts on tap and passes just the ID to Android',
      (t) async {
    final messenger = t.binding.defaultBinaryMessenger;
    final commands = <MethodCall>[];
    final views = <MethodCall>[];
    messenger.setMockMethodCallHandler(youtubeChannel, (call) async {
      commands.add(call);
      return call.method == 'isSupported' ? true : null;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform_views,
        (call) async {
      if (call.method == 'create') {
        views.add(call);
        return 99;
      }
      if (call.method == 'resize') {
        return {
          'width': call.arguments['width'],
          'height': call.arguments['height'],
        };
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(youtubeChannel, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
    });
    final api = _PhotoApi([first, second], video: youtube);
    await cachePhotos(t, [thumbnail, ...api.images]);
    await showDetail(t, api, size: const Size(320, 820));
    expect(views, isEmpty);
    expect(commands, isEmpty);
    final previews = t.widgetList<Image>(find.descendant(
        of: find.byType(HallGallery), matching: find.byType(Image)));
    expect(previews.map((i) => (i.image as ResizeImage).imageProvider), [
      const NetworkImage(thumbnail),
      NetworkImage(resolveEventImage(first)),
      NetworkImage(resolveEventImage(second)),
    ]);
    expect(find.text('YouTube'), findsOneWidget);
    final previewRect = t.getRect(find.bySemanticsLabel('Play venue video'));
    final firstPhoto = t.getRect(find.bySemanticsLabel('Open photo 1 of 2'));
    final strip = t.getRect(find.byType(HallGallery));
    await t.tap(find.bySemanticsLabel('Play venue video'));
    await t.pumpAndSettle();
    expect(commands.single.method, 'isSupported');
    expect(views.single.arguments['viewType'], 'ticketing-youtube');
    final player = find.byType(AndroidView);
    expect(
        t.widget<AndroidView>(player).creationParams, {'videoId': youtubeId});
    expect(t.widget<AndroidView>(player).creationParamsCodec,
        isA<StandardMessageCodec>());
    expect(
        t.getRect(find.byKey(const ValueKey('venue-video-slot'))), previewRect);
    expect(t.getRect(find.bySemanticsLabel('Open photo 1 of 2')), firstPhoto);
    expect(t.getRect(find.byType(HallGallery)), strip);
    expect(find.byType(EventDetailScreen), findsOneWidget);
    await t.tap(find.byTooltip('Full screen'));
    await t.pumpAndSettle();
    expect(find.byTooltip('Exit full screen'), findsOneWidget);
    expect((t.getTopRight(player) - t.getTopLeft(player)).distance,
        greaterThan(previewRect.width));
    expect(find.byKey(const ValueKey('venue-video-slot')), findsNothing);
    expect(views, hasLength(1));
    await t.tap(find.byTooltip('Exit full screen'));
    await t.pumpAndSettle();
    expect(views, hasLength(1));
    expect(
        t.getRect(find.byKey(const ValueKey('venue-video-slot'))), previewRect);
    expect(t.getRect(find.bySemanticsLabel('Open photo 1 of 2')), firstPhoto);
    expect(t.getRect(find.byType(HallGallery)), strip);
    await t.tap(find.byTooltip('Full screen'));
    await t.pumpAndSettle();
    t.view.physicalSize = const Size(820, 320);
    t.view.padding = const FakeViewPadding(left: 32, right: 48);
    addTearDown(t.view.resetPadding);
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(views, hasLength(1));
    expect(find.byTooltip('Exit full screen'), findsNothing);
    final restored = t.getRect(find.byKey(const ValueKey('venue-video-slot')));
    expect(restored.top, greaterThanOrEqualTo(0));
    expect(restored.bottom, lessThanOrEqualTo(320));
    expect(t.getSize(player).aspectRatio, closeTo(16 / 9, .001));
    expect(t.getRect(find.byTooltip('Close video')).left,
        greaterThanOrEqualTo(32));
    expect(t.getRect(find.text('Open in YouTube')).right,
        lessThanOrEqualTo(820 - 48));
    await t.ensureVisible(find.text('Open in YouTube'));
    await t.pumpAndSettle();
    await t.tap(find.text('Open in YouTube'));
    await t.pumpAndSettle();
    expect(commands.last.method, 'openExternal');
    expect(commands.last.arguments, {'videoId': youtubeId});
    await t.tap(find.byTooltip('Close video'));
    await t.pumpAndSettle();
    expect(find.byType(AndroidView), findsNothing);
    expect(api.requests, 1);
    expect(t.takeException(), isNull);
  });

  testWidgets('without a YouTube bridge a standalone video offers a copy link',
      (t) async {
    final bridge = t.binding.defaultBinaryMessenger;
    bridge.setMockMethodCallHandler(
        youtubeChannel, (_) async => throw MissingPluginException());
    addTearDown(() => bridge.setMockMethodCallHandler(youtubeChannel, null));
    await cachePhotos(t, [thumbnail]);
    await showDetail(t, _PhotoApi([], video: youtube));
    expect(find.text('YouTube'), findsOneWidget);
    final image = t.widget<Image>(find.descendant(
        of: find.byType(HallGallery), matching: find.byType(Image)));
    expect((image.image as ResizeImage).imageProvider,
        const NetworkImage(thumbnail));
    await t.tap(find.bySemanticsLabel('Play venue video'));
    await t.pumpAndSettle();
    expect(find.byType(AndroidView), findsNothing);
    expect(find.text('Open in YouTube to watch this video.'), findsOneWidget);
    await t.tap(find.text('Open in YouTube'));
    await t.pumpAndSettle();
    final messenger = t.binding.defaultBinaryMessenger;
    String? copied;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await t.tap(find.text('Copy link'));
    await t.pumpAndSettle();
    expect(copied, 'https://www.youtube.com/watch?v=$youtubeId');
    expect(t.takeException(), isNull);
  });

  testWidgets('landscape strip keeps photos clear of the system navigation bar',
      (t) async {
    t.view.padding = const FakeViewPadding(left: 32, right: 48);
    addTearDown(t.view.resetPadding);
    await cachePhotos(t, [first, second]);
    await showDetail(t, _PhotoApi([first, second], video: service),
        size: const Size(844, 390));
    await t.scrollUntilVisible(find.text('All photos'), 180,
        scrollable: find.byType(Scrollable).first);
    final strip = t.getRect(find.byType(HallGallery));
    expect(strip.left, greaterThanOrEqualTo(32));
    expect(strip.right, lessThanOrEqualTo(844 - 48));
    expect(t.takeException(), isNull);
  });

  testWidgets('standalone video opens only on tap', (t) async {
    await showDetail(t, _PhotoApi([], video: service));
    expect(find.text('Video'), findsOneWidget);
    expect(find.text('All photos'), findsNothing);
    expect(find.byType(Texture), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('mixed strip leads with video and opens the full photo album',
      (t) async {
    final api = _PhotoApi([
      first,
      second,
      first.replaceAll('jpg', 'png'),
      second.replaceAll('webp', 'png')
    ], video: service);
    await cachePhotos(t, api.images);
    await showDetail(t, api);
    expect(find.text('+3'), findsOneWidget);
    expect(t.getCenter(find.text('Video')).dx,
        lessThan(t.getCenter(find.text('+3')).dx));
    expect(find.byType(Texture), findsNothing);
    await t.tap(find.text('All photos'));
    await t.pumpAndSettle();
    expect(find.text('1 / 4'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  test('hall images accept ordered public upload paths and tolerate older data',
      () {
    for (final hall in [
      null,
      false,
      {},
      {'imageUrls': first}
    ]) {
      expect(EventDetail.fromJson({'hall': hall}).hallImageUrls, isEmpty);
    }
    final detail = EventDetail.fromJson({
      'hall': {
        'imageUrls': [
          second,
          first,
          second,
          42,
          null,
          '',
          'https://invalid.example$first',
          '//invalid.example$first',
          '$first?foo=1',
          '/uploads/../$first',
          '/uploads/0123456789abcdef0123456789abcdef.mp4',
        ],
      },
    });
    expect(detail.hallImageUrls, [second, first]);
    expect(resolveEventImage(first),
        Uri.parse(Config.baseUrl).resolve(first).toString());
  });

  testWidgets('empty galleries leave the detail and pricing controls intact',
      (t) async {
    await showDetail(t, _PhotoApi([]));
    expect(find.byType(HallGallery), findsNothing);
    expect(find.text('Inside the venue'), findsNothing);
    expect(find.text('Seating Plan Layout'), findsOneWidget);
  });

  testWidgets(
      'swipe, enlarge, zoom and return without refetching event details',
      (t) async {
    final api = _PhotoApi([first, second]);
    await cachePhotos(t, api.images);
    await showDetail(t, api);
    expect(find.text('Inside the venue'), findsOneWidget);
    expect(find.byType(PageView), findsNothing);
    expect(t.getBottomLeft(find.byType(HallGallery)).dy,
        lessThan(t.getTopLeft(find.text('Seating Plan Layout')).dy));
    await t.tap(find.bySemanticsLabel('Open photo 2 of 2'));
    await t.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.text('2 / 2'), findsOneWidget);
    await t.tap(find.byTooltip('Zoom in'));
    await t.pumpAndSettle();
    final controller = t
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!;
    expect(controller.value.getMaxScaleOnAxis(), 2);
    await t.tap(find.byTooltip('Reset zoom'));
    await t.pumpAndSettle();
    expect(controller.value.getMaxScaleOnAxis(), 1);
    await t.drag(find.byType(PageView), const Offset(280, 0));
    await t.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);
    await t.tap(find.byTooltip('Close photos'));
    await t.pumpAndSettle();
    expect(find.text('All photos'), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsNothing);
    expect(api.requests, 1);
    expect(t.takeException(), isNull);
  });
}
