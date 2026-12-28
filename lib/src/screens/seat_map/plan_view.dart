import 'package:flutter/material.dart';

import '../../booking/booking_selection.dart';
import '../../models/seat_map.dart';
import '../../widgets/dynamic_venue.dart';
import '../../widgets/section_map_view.dart' show SectionMapView;
import '../../widgets/ticket_plan.dart' show HallPlan;

/// Choose controls and renderer from the same server snapshot. A 3D flag
/// alone isn't a viewer protocol, so older layouts use the local plan.
class SeatPlanPresentation {
  SeatPlanPresentation(BookingSelection draft)
      : map = draft.map,
        hasTables = draft.hasTables;

  final SeatMap map;
  final bool hasTables;
  late final hasSeats = map.hasIndividualSeats;
  late final _supported = DynamicVenue.supports(map);
  late final _configured = map.viewerConfig != null &&
      _supported &&
      (hasSeats ||
          map.offers.isNotEmpty ||
          map.sections.any((s) => s.isGeneralAdmission && s.hasBoundary));

  // The server can prepare its viewer while the full seat map is in flight.
  late final waiting =
      !map.complete && (hasSeats || hasTables || map.seatMap3d || _configured);
  late final zoomable = waiting ||
      hasSeats ||
      hasTables ||
      _configured ||
      (_supported && _hasTerraces());
  bool get useViewer =>
      zoomable && _supported && (map.seatMap3d || _configured);

  // A terrace has geometry but no individual seat IDs.
  bool _hasTerraces() {
    if (map.seats.isNotEmpty) return false;
    for (final object in map.tables) {
      if (object.objectType != 'SEATING_TIERS') continue;
      final settings = object.viewerData?['sections'];
      if (settings is! Map) continue;
      for (final section in map.sections) {
        if (!section.isGeneralAdmission || !section.hasBoundary) continue;
        final tier = settings['section:${section.id}'];
        if (tier is Map && tier['mode'] == 'TERRACE') return true;
      }
    }
    return false;
  }

  String get label {
    if (!map.complete) return 'waiting for seats';
    if (_configured) return 'server ${map.viewerConfig!['defaultMode']}';
    if (!hasSeats && !hasTables) {
      return useViewer ? 'live 3D terraces' : '2D sections';
    }
    if (useViewer) return 'live 3D';
    return hasTables ? '2D tables' : '2D seats';
  }
}

/// A single set of controls drives the server camera or the native viewport.
class SeatPlanCamera {
  final _view = TransformationController();
  final _viewport = GlobalKey();
  final _remote = GlobalKey<DynamicVenueState>();

  void dispose() => _view.dispose();

  void resetViewport() => _view.value = Matrix4.identity();

  void fit() {
    if (_remote.currentState?.camera('fit') != true) resetViewport();
  }

  void focusSeat(int id) {
    _remote.currentState?.camera('focusSeat', seatId: id);
  }

  void zoom(double factor) {
    final action = factor > 1 ? 'zoomIn' : 'zoomOut';
    if (_remote.currentState?.camera(action) == true) return;
    final size = _viewport.currentContext?.size;
    if (size == null) return;
    final center = size.center(Offset.zero);
    final point = _view.toScene(center);
    final scale =
        (_view.value.getMaxScaleOnAxis() * factor).clamp(1.0, 32.0).toDouble();
    final offset = center - point * scale;
    _view.value = Matrix4.identity()
      ..setEntry(0, 0, scale)
      ..setEntry(1, 1, scale)
      ..setEntry(
        0,
        3,
        offset.dx.clamp(size.width * (1 - scale), 0.0).toDouble(),
      )
      ..setEntry(
        1,
        3,
        offset.dy.clamp(size.height * (1 - scale), 0.0).toDouble(),
      );
  }
}

class SeatPlanView extends StatelessWidget {
  const SeatPlanView({
    super.key,
    required this.draft,
    required this.presentation,
    required this.camera,
    required this.onSeat,
    required this.onTable,
    required this.onAdmission,
    this.onRetry,
  });

  final BookingSelection draft;
  final SeatPlanPresentation presentation;
  final SeatPlanCamera camera;
  final ValueChanged<Seat> onSeat;
  final ValueChanged<int> onTable;
  final ValueChanged<VenueSection> onAdmission;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final map = presentation.map;
    final quantities = Map.of(draft.admissions);
    final stock = draft.admissionStock;
    Widget sectionPlan() => SectionMapView(
          map: map,
          onSectionTap: onAdmission,
          gaQuantities: quantities,
          admissionStock: stock,
        );

    if (!presentation.zoomable) return sectionPlan();

    // The live renderer and its fallback must see identical selections.
    // Copy the mutable collections so the next update can be compared.
    final selected = Set.of(draft.selected);
    final held = Set.of(draft.held);
    final selectedTables = Set.of(draft.tableIds);
    final heldTables = draft.heldTables.keys.toSet();
    final Widget nativePlan;
    if (presentation.waiting) {
      nativePlan = Center(
        child: onRetry == null
            ? const CircularProgressIndicator()
            : TextButton(
                onPressed: onRetry,
                child: const Text('Unable to load the seats. Retry'),
              ),
      );
    } else if (map.seats.isEmpty && !presentation.hasTables) {
      nativePlan = InteractiveViewer(
        transformationController: camera._view,
        maxScale: 32,
        child: sectionPlan(),
      );
    } else {
      nativePlan = HallPlan(
        controller: camera._view,
        map: map,
        held: held,
        selected: selected,
        selectedTables: selectedTables,
        heldTables: heldTables,
        onTableTap: onTable,
        onSectionTap: onAdmission,
        gaQuantities: quantities,
        admissionStock: stock,
        onSeat: onSeat,
      );
    }
    final showViewer =
        presentation.useViewer && !(presentation.waiting && onRetry != null);
    return SizedBox.expand(
      key: camera._viewport,
      child: showViewer
          ? DynamicVenue(
              key: camera._remote,
              map: map,
              selected: selected,
              held: held,
              onToggle: onSeat,
              selectedTables: selectedTables,
              heldTables: heldTables,
              onTableTap: onTable,
              onSectionTap: onAdmission,
              gaQuantities: quantities,
              admissionStock: stock,
              fallback: nativePlan,
            )
          : nativePlan,
    );
  }
}
