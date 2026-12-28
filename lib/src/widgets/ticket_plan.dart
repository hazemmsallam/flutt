import 'dart:math' as math;
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import '../models/seat_map.dart';
import '../booking/selection_policy.dart';
import 'section_map_view.dart'
    show
        VenueFurniturePainter,
        paintAdmissionArea,
        sectionColor,
        sectionContains;
import '../theme/app_theme.dart';

const planBackground = Color(0xFF0A0A0A);
const ticketOrange = Color(0xFFFF7900);

String amount(double value) =>
    value.toStringAsFixed(value == value.roundToDouble() ? 0 : 2);

double totalDue(SeatMap map, Map<int, int> quantities) => map.sections
    .fold<double>(
        0,
        (sum,
                s) =>
            sum +
            ((s.price ?? 0) + s.serviceFeePerTicket) * (quantities[s.id] ?? 0));

class TicketTotal extends StatelessWidget {
  const TicketTotal(
      {super.key,
      required this.total,
      required this.currency,
      required this.onContinue,
      this.busy = false});
  final double total;
  final String currency;
  final VoidCallback? onContinue;
  final bool busy;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: const BoxDecoration(
            color: Color(0xFF262626),
            borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
        child: SafeArea(
            top: false,
            child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Text('Total Due Amount',
                      style:
                          TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text.rich(
                      TextSpan(text: amount(total), children: [
                        TextSpan(
                            text: ' $currency',
                            style: const TextStyle(fontSize: 15))
                      ]),
                      style: const TextStyle(
                          color: ticketOrange,
                          fontSize: 24,
                          fontWeight: FontWeight.w800)),
                  const SizedBox(height: 10),
                  SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                          style: FilledButton.styleFrom(
                              backgroundColor: ticketOrange,
                              foregroundColor: Colors.black,
                              minimumSize: const Size(0, 44),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8))),
                          onPressed: busy ? null : onContinue,
                          child: Text(busy ? 'Please wait…' : 'Continue'))),
                ]))),
      );
}

/// One card per display name, with separate availability and controls for
/// every bookable section, even when two prices happen to match.
class PriceGroup extends StatelessWidget {
  const PriceGroup({super.key, required this.name, required this.rows});
  final String name;
  final List<PriceRow> rows;

  @override
  Widget build(BuildContext context) {
    final selected = rows.any((row) => row.quantity > 0);
    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 14),
      decoration: BoxDecoration(
          color: const Color(0xFF262626),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: selected ? ticketOrange : Colors.white24)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (rows.length > 1)
          Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(name,
                  style: const TextStyle(fontWeight: FontWeight.w700))),
        for (final row in rows) ...[
          if (row != rows.first)
            const Divider(height: 18, color: Colors.white12),
          row,
        ]
      ]),
    );
  }
}

class PriceRow extends StatelessWidget {
  const PriceRow(
      {super.key,
      required this.section,
      this.grouped = false,
      this.side,
      required this.quantity,
      required this.onChanged,
      required this.canAdd,
      required this.currency,
      required this.soldOut});
  final VenueSection section;
  final bool grouped;
  final String? side;
  final int quantity;
  final ValueChanged<int> onChanged;
  final bool canAdd, soldOut;
  final String currency;
  @override
  Widget build(BuildContext context) {
    final s = section;
    final name = s.name.trim();
    final label = grouped ? side : name;
    final detail =
        side ?? (s.price == null ? '' : '${amount(s.price!)} $currency');
    final controlLabel = grouped ? '$name $detail'.trim() : name;
    final unavailable = soldOut || s.available <= 0 || s.price == null;
    Widget step(bool add) => IconButton(
        tooltip: '${add ? "Add" : "Remove"} $controlLabel',
        style: IconButton.styleFrom(
            backgroundColor: const Color(0xFF252525),
            disabledForegroundColor: Colors.white24,
            minimumSize: const Size.square(36),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: EdgeInsets.zero),
        onPressed: (add ? !canAdd || quantity >= s.available : quantity == 0)
            ? null
            : () => onChanged(quantity + (add ? 1 : -1)),
        icon: Icon(add ? Icons.add : Icons.remove, size: 22));
    return Row(children: [
      Icon(
          s.isGeneralAdmission
              ? Icons.confirmation_number_outlined
              : Icons.chair,
          color: sectionColor(s).withValues(alpha: unavailable ? .45 : 1),
          size: 36),
      const SizedBox(width: 10),
      Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (label != null)
          Text(label,
              style: TextStyle(
                  color: unavailable ? Colors.white38 : Colors.white70,
                  fontSize: 13)),
        if (s.price != null)
          Text('${amount(s.price!)} $currency',
              style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: unavailable ? Colors.white38 : Colors.white)),
        if (s.isGeneralAdmission)
          const Text('General admission',
              style: TextStyle(color: AppColors.muted, fontSize: 11)),
      ])),
      if (unavailable)
        Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
            decoration: BoxDecoration(
                color: const Color(0xFFE34949),
                borderRadius: BorderRadius.circular(20)),
            child: Text(s.price == null ? 'Unavailable' : 'Sold Out',
                style: const TextStyle(
                    color: Colors.black,
                    fontSize: 11,
                    fontWeight: FontWeight.bold)))
      else
        DecoratedBox(
            decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: .055),
                borderRadius: BorderRadius.circular(24)),
            child: Padding(
                padding: const EdgeInsets.all(3),
                child: Row(children: [
                  step(false),
                  SizedBox(
                      width: 34,
                      child: Text('$quantity', textAlign: TextAlign.center)),
                  step(true)
                ]))),
    ]);
  }
}

/// All coordinates, including hit tests, use the same fitted hall transform.
class HallPlan extends StatelessWidget {
  final TransformationController? controller;
  const HallPlan(
      {super.key,
      this.controller,
      required this.map,
      required this.selected,
      this.held = const {},
      this.selectedTables = const {},
      this.heldTables = const {},
      this.onTableTap,
      this.gaQuantities = const {},
      this.admissionStock = const {},
      this.onSectionTap,
      required this.onSeat});
  final SeatMap map;
  final Set<int> selected;
  final Set<int> held;
  final ValueChanged<Seat>? onSeat;
  final Set<int> selectedTables, heldTables;
  final ValueChanged<int>? onTableTap;
  final ValueChanged<VenueSection>? onSectionTap;
  final Map<int, int> gaQuantities, admissionStock;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final scale = math.min(
            box.maxWidth / map.layoutWidth, box.maxHeight / map.layoutHeight);
        final size = Size(map.layoutWidth * scale, map.layoutHeight * scale);
        return InteractiveViewer(
            transformationController: controller,
            maxScale: 32,
            child: SizedBox.expand(
                child: Center(
                    child: GestureDetector(
              key: const ValueKey('hall-plan'),
              behavior: HitTestBehavior.opaque,
              onTapUp: onSeat == null &&
                      onSectionTap == null &&
                      onTableTap == null
                  ? null
                  : (details) {
                      final p = details.localPosition / scale;
                      for (final s in map.seats.reversed) {
                        final d = p - Offset(s.x + s.w / 2, s.y + s.h / 2);
                        final a = s.rotation * math.pi / 180;
                        if ((d.dx * math.cos(a) + d.dy * math.sin(a)).abs() <=
                                s.w / 2 &&
                            (d.dy * math.cos(a) - d.dx * math.sin(a)).abs() <=
                                s.h / 2) {
                          final table = map.tableBySeat[s.id];
                          if (table != null) {
                            onTableTap?.call(table.id);
                          } else {
                            onSeat?.call(s);
                          }
                          return;
                        }
                      }
                      if (onTableTap != null) {
                        for (final t in map.tables.reversed) {
                          if (t.objectType != 'TABLE' ||
                              !map.offersById.containsKey(t.id) ||
                              t.w <= 0 ||
                              t.d <= 0) {
                            continue;
                          }
                          final d = p - Offset(t.x + t.w / 2, t.y + t.d / 2);
                          final a = t.rotation * math.pi / 180;
                          final x = (d.dx * math.cos(a) + d.dy * math.sin(a)) *
                              2 /
                              t.w;
                          final y = (d.dy * math.cos(a) - d.dx * math.sin(a)) *
                              2 /
                              t.d;
                          if (t.shape == TableShape.circle
                              ? x * x + y * y <= 1
                              : x.abs() <= 1 && y.abs() <= 1) {
                            onTableTap!(t.id!);
                            return;
                          }
                        }
                      }
                      if (onSectionTap == null) return;
                      for (final s in map.sections.reversed) {
                        if (!s.isGeneralAdmission ||
                            !sectionContains(s.points, p)) {
                          continue;
                        }
                        if ((admissionStock[s.id] ?? s.available) > 0 ||
                            (gaQuantities[s.id] ?? 0) > 0) {
                          onSectionTap!(s);
                        }
                        return;
                      }
                    },
              child: CustomPaint(
                  size: size,
                  painter: _PlanPainter(
                      map,
                      scale,
                      selected,
                      held,
                      selectedTables,
                      heldTables,
                      Map.of(gaQuantities),
                      admissionStock,
                      Directionality.of(context))),
            ))));
      });
}

class _PlanPainter extends CustomPainter {
  _PlanPainter(
      this.map,
      this.scale,
      this.selected,
      this.held,
      this.selectedTables,
      this.heldTables,
      this.gaQuantities,
      this.admissionStock,
      this.textDirection);
  final Set<int> selectedTables, heldTables;
  final Set<int> held;
  final SeatMap map;
  final double scale;
  final Set<int> selected;
  final Map<int, int> gaQuantities, admissionStock;
  final TextDirection textDirection;
  @override
  void paint(Canvas canvas, Size size) {
    if (map.stagePoints.isEmpty) {
      final stage = Rect.fromLTWH(
          size.width * .05, 12 * scale, size.width * .9, 54 * scale);
      final path = Path()
        ..moveTo(stage.left, stage.top)
        ..lineTo(stage.right, stage.top)
        ..lineTo(stage.right, stage.bottom)
        ..quadraticBezierTo(stage.center.dx, stage.bottom - 10 * scale,
            stage.left, stage.bottom)
        ..close();
      canvas.drawPath(path, Paint()..color = const Color(0xFFD9D9D9));
      final title = TextPainter(
          text: TextSpan(
              text: 'Stage',
              style: TextStyle(
                  color: Colors.black,
                  fontSize: math.min(13.0, stage.height * .68),
                  fontWeight: FontWeight.w700)),
          textDirection: TextDirection.ltr)
        ..layout();
      title.paint(
          canvas, stage.center - Offset(title.width / 2, title.height / 2));
      title.dispose();
    }
    for (final s
        in map.sections.where((s) => s.isGeneralAdmission && s.hasBoundary)) {
      paintAdmissionArea(
          canvas, map, s, scale, gaQuantities[s.id] ?? 0, textDirection,
          stock: admissionStock[s.id]);
    }
    VenueFurniturePainter(
            map: map,
            scale: scale,
            drawSeats: false,
            selectedTables: selectedTables,
            heldTables: heldTables)
        .paint(canvas, size);
    final paint = Paint();
    final colors = {for (final s in map.sections) s.id: sectionColor(s)};
    for (final s in map.seats) {
      final table = map.tableBySeat[s.id];
      final chosen = table == null
          ? selected.contains(s.id)
          : selectedTables.contains(table.id);
      final available = table == null
          ? SelectionPolicy.seat(s, map, held)
          : SelectionPolicy.table(table, heldTables);
      paint.color = chosen
          ? ticketOrange
          : !available
              ? Colors.grey
              : colors[s.sectionId] ?? Colors.white;
      final w = s.w * scale * .9, h = s.h * scale * .9;
      canvas.save();
      canvas.translate((s.x + s.w / 2) * scale, (s.y + s.h / 2) * scale);
      canvas.rotate(s.rotation * math.pi / 180);
      canvas.drawRect(
          Rect.fromCenter(center: Offset.zero, width: w, height: h), paint);
      if (chosen) {
        final mark = Path()
          ..moveTo(-w * .32, 0)
          ..lineTo(-w * .08, h * .24)
          ..lineTo(w * .34, -h * .25);
        canvas.drawPath(
            mark,
            Paint()
              ..color = Colors.black
              ..style = PaintingStyle.stroke
              ..strokeWidth = w * .12);
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_PlanPainter old) =>
      old.selectedTables != selectedTables ||
      old.heldTables != heldTables ||
      old.map != map ||
      old.scale != scale ||
      old.selected != selected ||
      old.textDirection != textDirection ||
      !mapEquals(old.gaQuantities, gaQuantities) ||
      !mapEquals(old.admissionStock, admissionStock) ||
      old.held != held;
}

class PlanLegend extends StatelessWidget {
  const PlanLegend({super.key, required this.map});
  final SeatMap map;
  @override
  Widget build(BuildContext context) {
    Widget item(Iterable<Color> colors, String name, {bool check = false}) =>
        Row(mainAxisSize: MainAxisSize.min, children: [
          for (final color in colors)
            Container(
                width: 13,
                height: 13,
                color: color,
                child: check
                    ? const Icon(Icons.check, color: Colors.black, size: 12)
                    : null),
          const SizedBox(width: 6),
          Text(name,
              style:
                  const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
        ]);
    return Wrap(spacing: 20, runSpacing: 11, children: [
      if (map.seats.isNotEmpty || map.hasIndividualSeats) ...[
        item(const [Colors.grey], 'Unavailable'),
        item(const [ticketOrange], 'Selection', check: true),
      ],
      for (final group in map.sectionsByName)
        item(group.map(sectionColor).toSet(), map.sectionLabel(group.first)),
    ]);
  }
}
