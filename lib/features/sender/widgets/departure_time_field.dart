import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_labeled_field.dart';
import '../../../l10n/app_localizations.dart';

/// Time picker for Post Trip departure time (hour + AM/PM only).
class DepartureTimeField extends StatelessWidget {
  const DepartureTimeField({
    super.key,
    required this.value,
    required this.onChanged,
    this.errorText,
    this.label,
    this.hintText,
  });

  final TimeOfDay? value;
  final ValueChanged<TimeOfDay> onChanged;
  final String? errorText;
  final String? label;
  final String? hintText;

  Future<void> _pickTime(BuildContext context) async {
    final picked = await showModalBottomSheet<TimeOfDay>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => _DepartureTimePickerSheet(
        initialTime: value ?? TimeOfDay.now(),
      ),
    );
    if (picked != null) {
      onChanged(picked);
    }
  }

  String _format(BuildContext context, TimeOfDay time) {
    return MaterialLocalizations.of(context).formatTimeOfDay(
      time,
      alwaysUse24HourFormat: false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final typo = context.typo;
    final l10n = context.l10n;
    final fieldLabel = label ?? l10n.departureTime;
    final fieldHint = hintText ?? l10n.selectDepartureTime;
    final formatted = value == null ? '' : _format(context, value!);

    return AppLabeledField(
      label: fieldLabel,
      labelStyle: typo.inputLabel.copyWith(fontWeight: FontWeight.w600),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => _pickTime(context),
              borderRadius: BorderRadius.circular(12),
              child: InputDecorator(
                isEmpty: value == null,
                decoration: InputDecoration(
                  hintText: fieldHint,
                  errorText: errorText,
                  suffixIcon: Icon(
                    Icons.access_time_outlined,
                    color: AppColors.textSecondary,
                  ),
                ),
                child: Text(
                  formatted,
                  style: typo.input,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DepartureTimePickerSheet extends StatefulWidget {
  const _DepartureTimePickerSheet({required this.initialTime});

  final TimeOfDay initialTime;

  @override
  State<_DepartureTimePickerSheet> createState() =>
      _DepartureTimePickerSheetState();
}

class _DepartureTimePickerSheetState extends State<_DepartureTimePickerSheet> {
  late int _hour12;
  late bool _isAm;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialTime;
    _hour12 = initial.hourOfPeriod == 0 ? 12 : initial.hourOfPeriod;
    _isAm = initial.period == DayPeriod.am;
  }

  TimeOfDay get _selectedTime {
    final hour24 = _isAm
        ? (_hour12 == 12 ? 0 : _hour12)
        : (_hour12 == 12 ? 12 : _hour12 + 12);
    // Hour-only picker — minutes are always on the hour.
    return TimeOfDay(hour: hour24, minute: 0);
  }

  @override
  Widget build(BuildContext context) {
    final typo = context.typo;
    final l10n = context.l10n;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(20, 10, 20, 16 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            l10n.selectDepartureTimeTitle,
            textAlign: TextAlign.center,
            style: typo.headerTitle.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 24),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Center(
                  child: _AnalogHourClock(
                    selectedHour: _hour12,
                    onHourSelected: (hour) {
                      setState(() => _hour12 = hour);
                    },
                  ),
                ),
              ),
              const SizedBox(width: 12),
              _AmPmSelector(
                isAm: _isAm,
                onChanged: (isAm) => setState(() => _isAm = isAm),
              ),
            ],
          ),
          const SizedBox(height: 28),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 52,
                  child: Material(
                    color: AppColors.background,
                    borderRadius: BorderRadius.circular(28),
                    child: InkWell(
                      onTap: () => Navigator.of(context).pop(),
                      borderRadius: BorderRadius.circular(28),
                      child: Center(
                        child: Text(
                          l10n.cancel,
                          style: typo.buttonSm.copyWith(
                            color: AppColors.textPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: SizedBox(
                  height: 52,
                  child: Material(
                    color: AppColors.primary,
                    borderRadius: BorderRadius.circular(28),
                    child: InkWell(
                      onTap: () => Navigator.of(context).pop(_selectedTime),
                      borderRadius: BorderRadius.circular(28),
                      child: Center(
                        child: Text(
                          l10n.done,
                          style: typo.buttonSm.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AnalogHourClock extends StatelessWidget {
  const _AnalogHourClock({
    required this.selectedHour,
    required this.onHourSelected,
  });

  final int selectedHour;
  final ValueChanged<int> onHourSelected;

  static const double _size = 220;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: _size,
      height: _size,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (details) {
          final hour = _hourFromOffset(details.localPosition, _size);
          if (hour != null) onHourSelected(hour);
        },
        onPanUpdate: (details) {
          final hour = _hourFromOffset(details.localPosition, _size);
          if (hour != null) onHourSelected(hour);
        },
        child: CustomPaint(
          size: const Size(_size, _size),
          painter: _AnalogHourClockPainter(selectedHour: selectedHour),
        ),
      ),
    );
  }

  /// Maps a tap to hour 1–12. Returns null if too close to the center.
  static int? _hourFromOffset(Offset local, double size) {
    final center = Offset(size / 2, size / 2);
    final dx = local.dx - center.dx;
    final dy = local.dy - center.dy;
    final distance = math.sqrt(dx * dx + dy * dy);
    if (distance < size * 0.12) return null;

    // 12 o'clock is straight up; angles increase clockwise.
    var angle = math.atan2(dx, -dy);
    if (angle < 0) angle += 2 * math.pi;
    final hour = ((angle / (2 * math.pi)) * 12).round() % 12;
    return hour == 0 ? 12 : hour;
  }
}

class _AnalogHourClockPainter extends CustomPainter {
  _AnalogHourClockPainter({required this.selectedHour});

  final int selectedHour;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;

    // Clock face
    canvas.drawCircle(
      center,
      radius,
      Paint()..color = AppColors.primary.withValues(alpha: 0.06),
    );

    // Soft outer ring
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = AppColors.primary.withValues(alpha: 0.12)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    final labelRadius = radius * 0.78;
    final handLength = radius * 0.55;
    final selectedRadius = radius * 0.14;

    for (var hour = 1; hour <= 12; hour++) {
      final angle = (hour % 12) * (2 * math.pi / 12) - math.pi / 2;
      final labelCenter = Offset(
        center.dx + labelRadius * math.cos(angle),
        center.dy + labelRadius * math.sin(angle),
      );
      final selected = hour == selectedHour;

      if (selected) {
        canvas.drawCircle(
          labelCenter,
          selectedRadius,
          Paint()..color = AppColors.primary,
        );
      }

      final tp = TextPainter(
        text: TextSpan(
          text: '$hour',
          style: TextStyle(
            color: selected ? Colors.white : AppColors.textPrimary,
            fontSize: selected ? 16 : 15,
            fontWeight: FontWeight.w700,
            height: 1,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset(
          labelCenter.dx - tp.width / 2,
          labelCenter.dy - tp.height / 2,
        ),
      );
    }

    // Hour hand toward selected hour
    final handAngle = (selectedHour % 12) * (2 * math.pi / 12) - math.pi / 2;
    final handEnd = Offset(
      center.dx + handLength * math.cos(handAngle),
      center.dy + handLength * math.sin(handAngle),
    );
    canvas.drawLine(
      center,
      handEnd,
      Paint()
        ..color = AppColors.primary
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round,
    );

    // Center knobs
    canvas.drawCircle(center, 5.5, Paint()..color = AppColors.primary);
    canvas.drawCircle(center, 2.2, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant _AnalogHourClockPainter oldDelegate) {
    return oldDelegate.selectedHour != selectedHour;
  }
}

class _AmPmSelector extends StatelessWidget {
  const _AmPmSelector({
    required this.isAm,
    required this.onChanged,
  });

  final bool isAm;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Container(
      width: 64,
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _AmPmOption(
            label: l10n.periodAm,
            selected: isAm,
            onTap: () => onChanged(true),
          ),
          Container(height: 1, color: AppColors.border),
          _AmPmOption(
            label: l10n.periodPm,
            selected: !isAm,
            onTap: () => onChanged(false),
          ),
        ],
      ),
    );
  }
}

class _AmPmOption extends StatelessWidget {
  const _AmPmOption({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final typo = context.typo;

    return Material(
      color: selected
          ? AppColors.primary.withValues(alpha: 0.12)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 48,
          width: double.infinity,
          child: Center(
            child: Text(
              label,
              style: typo.body.copyWith(
                fontSize: 15,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected
                    ? AppColors.primary
                    : AppColors.textSecondary.withValues(alpha: 0.7),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
