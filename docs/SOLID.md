# SOLID handover for the mobile ticketing client

## Feature entry and ownership

The public entry points in `lib/ticketing_mobile.dart` remain `Config` and `EventsScreen`. The host can inject its current booking token reader when initializing the feature. `ApiClient` reads that token per personal request. The viewer transport and public events do not receive it.

`EventsScreen` owns a default client or borrows an injected one. It passes that client through event details, the seat map and checkout, and into the booking history and detail screens. History, booking detail and payment can still open independently, creating and disposing their own client if needed. Borrowers never close a client. The feature owner should remain mounted until its child routes close.

`PaymentConfirmationScreen` takes an `onMyTickets` callback. The event flow opens history above the feature owner. The history flow returns to the existing list and reloads it. Direct internal use without the callback falls back to popping confirmation. Poster rendering and local upload URL resolution live in [event_poster.dart](../lib/src/widgets/event_poster.dart). The old events screen import re-exports both names for compatibility.

## Booking boundaries

[booking_gateway.dart](../lib/src/api/booking_gateway.dart) defines capabilities. [ApiClient](../lib/src/api/api_client.dart) implements them using the same HTTP routes and JSON bodies. Tests can implement one contract without inheriting the HTTP client or opening sockets.

| Consumer | Contract and responsibility |
| --- | --- |
| [HoldCoordinator](../lib/src/booking/hold_coordinator.dart) | HoldGateway creates a hold by section or by explicit seat, table and GA selection. A saved draft reuses an unchanged hold or sends a replacement. |
| [SeatMapScreen](../lib/src/screens/seat_map_screen.dart) | SeatMapGateway provides polling, holds and checkout. The widget guards stale results, owns timers, shows messages and navigates. |
| [CheckoutSession](../lib/src/booking/checkout_session.dart) | CheckoutGateway supplies pay and getBooking. The session coalesces concurrent authorization and remembers successful payment for this checkout. |
| [BookingsScreen](../lib/src/screens/bookings_screen.dart) | BookingHistoryGateway adds history and cancellation to checkout capabilities. |

### Selection rules

[BookingSelection](../lib/src/booking/booking_selection.dart) keeps the last accepted hold separate from the editable draft. A table counts by guests even if the backend issues a single group pass. An existing table keeps its hold price. On replacement, an empty table list releases a held table. An omitted field preserves compatibility with layouts where tables never applied.

A map obtained before a new hold still counts that user's places as available. Only a later poll adds back the user's own GA places, bounded by section capacity. A resumed hold starts with that later-snapshot behavior. Refresh removes unavailable selections and clamps GA quantities. The server remains authoritative.

[SelectionPolicy](../lib/src/booking/selection_policy.dart) is shared between map taps, seat search, HallPlan and VenueSession. Available individual seats need a priced seated section. The user's held seat remains restorable. Whole-table offers use the table status and ownership instead. This intentionally fixes a visual discrepancy where an unpriced seat could appear available in native 2D and be rejected on tap. SeatMap indexes sections once per snapshot.

After payment acceptance, retrying ticket retrieval issues only a GET. Acceptance lives in memory for the open checkout. A lost response before acceptance or process termination still requires server-side reconciliation. The client does not promise exactly-once settlement across restarts.

## Signed viewer and Android

1. [ViewerAssets](../lib/src/widgets/viewer_assets.dart) owns the per-session preload, origin and path checks, timeouts, single-file compatibility path and teardown.
2. [ViewerTransport](../lib/src/viewer/viewer_transport.dart) uses an isolated HTTP client with redirects disabled, MIME checks and limits on streamed response size.
3. [ViewerBundle](../lib/src/viewer/viewer_bundle.dart) reads a V1 binary package, delegates manifest verification, and publishes only after all packaged files pass integrity, bounds and required-entry checks. Large bundles use a worker isolate.
4. [ViewerTrust and ViewerManifest](../lib/src/viewer/viewer_manifest.dart) retain the pinned-key, signature, expiry and file checks. [ViewerReleaseStore](../lib/src/viewer/viewer_release_store.dart) serializes version and digest updates under the existing preferences key. The release floor is recorded at manifest verification as before. A compatibility export remains at the old widget path.
5. On Android, `DynamicVenueFactory.kt` controls WebView lifecycle, request interception, the per-view asset cache and channel. [ViewerMessageCodec.kt](../android/app/src/main/kotlin/com/example/ticketing_mobile/ViewerMessageCodec.kt) validates the existing protocol and [StadiumClip.kt](../android/app/src/main/kotlin/com/example/ticketing_mobile/StadiumClip.kt) handles the virtual MP4 route. Native validation and Flutter's current-map selection checks both remain. The legacy play message remains accepted by the native codec without adding a playback command to Flutter.

No new deployment keys, viewer release or backend change is needed for this refactor. An app rebuild is required before clients run these changes.

## Seat map after cleanup

[SeatMapScreen](../lib/src/screens/seat_map_screen.dart) owns the editable selection, polling timer, stale-result guard, holds, checkout and camera lifetime. A tap updates the draft. Switching renderers or opening a sheet does not create a new hold. Keep gesture and search eligibility aligned with SelectionPolicy.

| File | Responsibility |
| --- | --- |
| [plan_view.dart](../lib/src/screens/seat_map/plan_view.dart) | SeatPlanPresentation chooses a renderer using one map snapshot. SeatPlanCamera routes zoom and fit to the active view. SeatPlanView passes the same held and selected items to DynamicVenue and its native fallback. |
| [plan_toolbar.dart](../lib/src/screens/seat_map/plan_toolbar.dart) | SeatPlanToolbar and SeatPlanHeading present navigation, zoom, search and context. |
| [selection_sheets.dart](../lib/src/screens/seat_map/selection_sheets.dart) | showAdmissionSheet, showTableSheet and showSeatSearchSheet return a choice to the screen. |
| [selection_bars.dart](../lib/src/screens/seat_map/selection_bars.dart) | SeatSelectionRail and SeatSelectionFooter display the current choice, total and available actions. |

The verified Android WebView remains registered as `dynamic-venue`. Its geometry and selection data still use the current map. A missing or unsupported viewer configuration now uses the native plan directly even when the old 3D flag is true. A failed signed load also has a native fallback. HallPlan handles chairs and tables. SectionMapView handles sections without individual seating. Never run an unverified viewer to recover from a failed download.

The obsolete bundled 3D tour, its Android factory and assets, the unused SeatMapView and the unused TicketReviewScreen were removed. Keep `venue_tour.dart` because the active bridge needs its data encoder. This is a compatibility change for an old server that only supplies the 3D flag.

## Verification after cleanup

The starting point was `54fae18`. The old suite passed 164 tests. The updated suite passed 166 with none skipped, including the case where a refreshed map loses viewer metadata while a chair is selected. Flutter analysis reported no issues. Arm64 debug builds using the isolated test application ID measured 100,293,687 and 90,096,174 bytes respectively. This measures APK size only.

## Earlier SOLID verification

The isolated clone used existing dependency caches. Run `flutter pub get --offline`, `flutter test --no-pub`, `flutter analyze --no-pub`, and from the Android project run `gradle --offline :app:compileDebugKotlin` with Gradle 9.1.0.

- Flutter passed 164 tests in 27 suites. The 25 baseline suites and one fixture were byte-identical to the previous version. Comparing the Flutter JSON reports by suite, test name, result and skip state confirmed all 157 originals passed without skips. Analysis reported no issues. Android debug Kotlin compilation succeeded.
- [booking_boundaries_test.dart](../test/booking_boundaries_test.dart) adds five cases covering injected checkout and ticket retry, concurrent authorization, signed and native eligibility, held GA stock across snapshots, and table replacement semantics.
- [checkout_navigation_test.dart](../test/checkout_navigation_test.dart) covers two embedded checkout journeys through the map and through booking history. Both check event refresh, one charge, a refreshed My Tickets list, back navigation to the feature and then its host, and ownership of the borrowed client. The map only pops after confirmation if its route is still current. Reloading events or bookings updates state synchronously before awaiting the request.
- Existing host session, table booking, ticket plan, signed viewer, release, bundle, and dynamic viewer tests protect compatibility. Real release assets and physical Android playback were not exercised.

## Remaining work

If refresh policy changes, consider moving polling into a lifecycle-aware controller. Keep the stale-response guard, draft state and native fallback intact. The API adapter owns map ETags and response mapping.
