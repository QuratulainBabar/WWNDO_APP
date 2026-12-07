import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/back_header.dart';
import '../../core/widgets/scrollable_form_screen.dart';
import '../../l10n/app_localizations.dart';
import 'models/parcel_insurance_plan.dart';

class ParcelInsurancePlansScreen extends StatefulWidget {
  const ParcelInsurancePlansScreen({super.key, this.initialPlan});

  final ParcelInsurancePlan? initialPlan;

  @override
  State<ParcelInsurancePlansScreen> createState() =>
      _ParcelInsurancePlansScreenState();
}

class _ParcelInsurancePlansScreenState
    extends State<ParcelInsurancePlansScreen> {
  late ParcelInsurancePlan? _selected;

  @override
  void initState() {
    super.initState();
    _selected = widget.initialPlan;
  }

  void _continue() {
    if (_selected == null) return;
    context.pop<ParcelInsurancePlan>(_selected);
  }

  @override
  Widget build(BuildContext context) {
    final typo = context.typo;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: BackHeader(
        title: context.l10n.postDelivery,
        onBack: () => context.pop(),
      ),
      body: ScrollableFormScreen(
        pinActions: true,
        actions: [
          AppButton(
            label: context.tr('Continue'),
            onPressed: _selected == null ? null : _continue,
          ),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.tr('Choose Parcel Insurance'),
              style: typo.h3.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(
              context.tr('Select one option to protect your parcel.'),
              style: typo.sm.copyWith(
                color: AppColors.textSecondary,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 20),
            for (final plan in ParcelInsurancePlan.values) ...[
              _PlanCard(
                plan: plan,
                selected: _selected == plan,
                onTap: () => setState(() => _selected = plan),
              ),
              const SizedBox(height: 12),
            ],
          ],
        ),
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.plan,
    required this.selected,
    required this.onTap,
  });

  final ParcelInsurancePlan plan;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final typo = context.typo;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: selected
                ? AppColors.primary.withValues(alpha: 0.06)
                : AppColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? AppColors.primary : AppColors.border,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                color: selected ? AppColors.primary : AppColors.textDisabled,
                size: 22,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.tr(plan.title),
                      style: typo.bodyBold.copyWith(
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      context.tr(plan.providerLabel),
                      style: typo.sm.copyWith(
                        color: AppColors.textSecondary,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
