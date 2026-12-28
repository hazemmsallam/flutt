# Ticketing Mobile (Flutter)

Customer-facing app for the event-ticketing API. Browse events, pick seats on the **live
seat map** (the exact layout arranged in the admin editor), hold seats, and pay.

## Use the signed-in session of a host app

Import the feature in the host app. Keep the existing imports for GetIt and
GlobalLocalDataSource in that app. Register the callback after dependency
registration and before opening the first ticketing screen.

```dart
import 'package:ticketing_mobile/ticketing_mobile.dart' as ticketing;

Future<void> configureTicketing() async {
  await ticketing.Config.init(
    getToken: () => GetIt.I<GlobalLocalDataSource>().getToken(),
  );
}
```

Call `await configureTicketing()` once during host startup. Open
`const ticketing.EventsScreen()` from your navigator. If the feature is copied
into another project, point the import at its local `ticketing_mobile.dart`.

`EventsScreen` locks the ticketing flow to upright portrait until the route
is disposed. By default, exit restores system rotation. If the host restricts
rotation, pass its policy in `restoreOrientations` (for example,
`restoreOrientations: const [DeviceOrientation.portraitUp]`).

- Each booking request awaits the callback, including history, edits, payment
  and cancellations. A raw token or a value already prefixed with `Bearer`
  produces one `Authorization: Bearer <token>` header.
- No device UUID or language headers are required. Public event, layout and
  viewer requests omit the token. The feature does not save the host token.
- A null or blank token omits Authorization. The server decides whether to
  allow that request. Keep a signed-in session through checkout. A token
  lookup error stops the request without switching to the device identity.
- Configure `API_BASE_URL` for the intended backend. Use test credentials
  for development. The test gateway associates bookings with the supplied
  token, so a changed token can start a separate booking history.

## Signed viewer setup for Android

For manual setup, open [Config](lib/src/config.dart) in the app that runs
Flutter. Set `viewerPublicKey` to the base64 public key from the release
owner and `viewerMinVersion` to the minimum release number. For a remote
API, set the `baseUrl` default to its HTTPS origin. Keep these local edits
out of Git. Run `flutter pub get`, then stop and restart with `flutter run`.
No change to `Config.init` is required.

Build defines take precedence over manual values. To use a public settings
file instead, obtain it through a trusted channel and keep it outside Git.

```sh
flutter pub get
flutter run --dart-define-from-file=../ticketing-preview.json
```

The file contains the API origin in `API_BASE_URL`, a base64-encoded
32-byte Ed25519 public key in `VIEWER_PUBLIC_KEY` and a positive release
floor in `VIEWER_MIN_VERSION`. A planned key rotation can include
`VIEWER_NEXT_PUBLIC_KEY`. Never include a private signing key or user token.
Rebuild after changing these settings. If copying the feature into a host,
include the crypto, cryptography and shared_preferences dependencies from
pubspec.yaml and keep the Android registration below.

Both server map modes require a valid signed `/viewer/v1/manifest.json`
and matching assets. Without a pin, the app falls back to the built-in 2D
map. For `untrusted-release`, check the build pin, release number, expiry
and device clock. For `integrity`, verify the deployed files and manifest
belong to the same release.

When the seat response supplies a viewerBundle profile, Flutter fetches
one GET /viewer/v1/bundles/{profile}.bin in parallel with the full map.
This includes the signed manifest, the 2D shell, and the scene files for
that profile. A switchable map gets both modes in one response. The session
shares the verified files in memory until its WebView closes. A failed
bundle falls back to the built-in map. Servers without the field retain
the signed per-file protocol.

## Live 3D in an Android host

Importing Dart alone leaves the Android view unregistered. Include
[`DynamicVenueFactory.kt`](android/app/src/main/kotlin/com/example/ticketing_mobile/DynamicVenueFactory.kt)
in the host Android source set and adjust its package or import. In the host's
`configureFlutterEngine`, after `super.configureFlutterEngine(flutterEngine)`,
register it once on the engine that displays ticketing. For a cached engine,
register it when creating that engine.

```kotlin
flutterEngine.platformViewsController.registry.registerViewFactory(
    "dynamic-venue",
    DynamicVenueFactory(flutterEngine.dartExecutor.binaryMessenger)
)
```

Rebuild the host app. In a debug build, filter the console for `[Journey] Live 3D`.
Startup has 22 seconds in total, including file transfers (12 seconds per file).

- `no-platform-view` means Flutter never received Android's creation callback.
  Check factory registration and platform view creation errors first.
- `waiting-ready` means the view connected but the viewer hasn't sent `ready`.
  `waiting-rendered` means the handshake completed without a first frame.
- `firstFileError=network` or `timeout-12s` suggests checking connectivity from
  the phone. `http-403` is an example HTTP rejection. `unexpected-type` can
  indicate an HTML challenge page in place of a script.
- `firstFileError=none` only means no file failure was observed. Check
  `filesLoaded` and `pending` for unfinished transfers. If files loaded and
  none are pending, check Android System WebView, hardware acceleration and WebGL2.

## Standalone development

Run the existing Android app from the project root. With no host callback,
the standalone app uses its saved per-install reference as the bearer value.
For a USB device and the default API address `http://127.0.0.1:8082`, run

```sh
adb reverse tcp:8082 tcp:8082
flutter run
```

Use `--dart-define=API_BASE_URL=https://api.example.org` to select a different
API origin at build time. Replace the example with your own origin.

## What it does

- **Events** — `GET /api/events/available`; tap a *seated* event to open its seat map.
- **Seat map** — `GET /api/events/{id}/seats`, redrawn from the stored `layoutX/Y`, size and
  `rotationDegrees` (same coordinate space as the admin editor). Pinch-zoom / pan via
  `InteractiveViewer`. Tap available seats to select; polls every 8s for live status.
- **Hold** — `POST /api/bookings` with the selected `seatIds`.
- **Booking** — expiry countdown, `POST /api/bookings/{id}/payment`, `DELETE /api/bookings/{id}`.
- **My bookings** — `GET /api/bookings` (scoped to the current bearer).

## Structure

```
lib/
  main.dart                     app entry (initialises Config, shows EventsScreen)
  src/
    config.dart                 API origin and booking token provider
    api/api_client.dart         all HTTP calls + error parsing
    models/                     SeatMap/Seat, EventSummary, Booking
    theme/seat_colors.dart      type/status colours (match the admin)
    widgets/
      ticket_plan.dart          pricing rows and the interactive 2D seat map
      dynamic_venue.dart        signed Android 2D and 3D viewer bridge
      countdown.dart            hold-expiry timer
    screens/                    events, seat map, booking, bookings list
      seat_map/                 presentation, camera, toolbar, sheets and selection bars
    viewer/                     signed transport, bundle, manifest and release checks
    booking/                    draft selection, holds and checkout policy
```

## Notes

- Seat colours mirror the admin: VIP purple, Premium blue, Regular slate; held = grey,
  sold = dark, selected = amber.
- The open map polls every eight seconds. ApiClient sends the last ETag for each path and reuses the previous snapshot on HTTP 304.
- If the signed viewer cannot start or its metadata is missing, the native 2D plan keeps the current selection. See the [screen and viewer handover](docs/SOLID.md#seat-map-after-cleanup).
