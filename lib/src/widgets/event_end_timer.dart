import 'dart:async';

import 'package:flutter/material.dart';

const eventEndedMessage = 'This event has ended. Ticket sales are closed.';

class EndedEventScreen extends StatelessWidget {
  const EndedEventScreen({super.key, required this.eventName});
  final String eventName;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(eventName)),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(eventEndedMessage, textAlign: TextAlign.center),
          ),
        ),
      );
}

/// Refresh an open screen at the cutoff, even when there is no active hold.
/// Actions still check the current time in case the app was suspended.
mixin EventEndTimer<T extends StatefulWidget> on State<T> {
  Timer? _timer;
  DateTime? _deadline;

  void watchEventEnd(DateTime? endAt) {
    if (_deadline == endAt && _timer?.isActive == true) return;
    _timer?.cancel();
    _deadline = endAt;
    if (endAt == null) return;
    final remaining = endAt.difference(DateTime.now());
    if (remaining <= Duration.zero) return;
    _timer = Timer(remaining, () {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
