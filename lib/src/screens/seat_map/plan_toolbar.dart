import 'package:flutter/material.dart';

import '../../booking/booking_selection.dart';
import '../../widgets/countdown.dart';
import 'plan_view.dart';

class SeatPlanToolbar extends StatelessWidget {
  const SeatPlanToolbar({
    super.key,
    required this.presentation,
    required this.camera,
    required this.fullScreen,
    required this.onToggleFullScreen,
    required this.onSearch,
    required this.expiresAt,
    required this.onExpired,
  });

  final SeatPlanPresentation presentation;
  final SeatPlanCamera camera;
  final bool fullScreen;
  final VoidCallback onToggleFullScreen, onExpired;
  final VoidCallback? onSearch;
  final DateTime? expiresAt;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          BackButton(
            color: Colors.white,
            onPressed: () => Navigator.maybePop(context),
          ),
          if (presentation.zoomable)
            Flexible(
              flex: 8,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Zoom out',
                      icon: const Icon(Icons.remove),
                      onPressed: () => camera.zoom(.5),
                    ),
                    IconButton(
                      tooltip: 'Zoom in',
                      icon: const Icon(Icons.add),
                      onPressed: () => camera.zoom(2),
                    ),
                    IconButton(
                      tooltip: 'Fit hall',
                      icon: const Icon(Icons.fit_screen_outlined),
                      onPressed: camera.fit,
                    ),
                    IconButton(
                      tooltip: fullScreen ? 'Exit full screen' : 'Full screen',
                      icon: Icon(
                        fullScreen ? Icons.fullscreen_exit : Icons.fullscreen,
                      ),
                      onPressed: onToggleFullScreen,
                    ),
                  ],
                ),
              ),
            ),
          if (presentation.hasSeats)
            IconButton(
              tooltip: 'Choose by seat number',
              icon: const Icon(Icons.manage_search),
              onPressed: presentation.waiting ? null : onSearch,
            ),
          const Spacer(),
          if (expiresAt case final expiry?)
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 8,
              ),
              decoration: BoxDecoration(
                color: const Color(0xFFEFE5FF),
                borderRadius: BorderRadius.circular(24),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.timer_outlined,
                    color: Colors.black,
                    size: 17,
                  ),
                  const SizedBox(width: 5),
                  Countdown(
                    expiresAt: expiry,
                    onExpired: onExpired,
                    style: const TextStyle(
                      color: Colors.black,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
}

class SeatPlanHeading extends StatelessWidget {
  const SeatPlanHeading({
    super.key,
    required this.draft,
    required this.expired,
  });

  final BookingSelection draft;
  final bool expired;

  String get _instructions {
    if (expired) return 'Your hold expired. Go back to choose tickets again.';
    final count = '${draft.count}/${draft.limit}';
    if (draft.hasTables) {
      return 'Tap a whole table or choose from the list. ($count guests)';
    }
    if (draft.hasGa) {
      return draft.map.hasIndividualSeats
          ? 'Tap a seat or a general admission area. ($count)'
          : 'Tap a section to choose tickets. No assigned seats. ($count)';
    }
    return 'Tap seats to add or remove them. Continue to save changes. ($count)';
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Seating Plan Layout',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 23),
          ),
          const SizedBox(height: 10),
          if (draft.booking != null || draft.hasGa || draft.hasTables)
            Text(
              _instructions,
              style: const TextStyle(fontSize: 14, height: 1.45),
            ),
        ],
      );
}
