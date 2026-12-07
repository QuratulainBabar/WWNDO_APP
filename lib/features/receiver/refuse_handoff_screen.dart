import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_toast.dart';
import '../../core/widgets/back_header.dart';
import '../../core/widgets/scrollable_form_screen.dart';
import '../../data/services/fulfillment_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/auth_provider.dart';

class RefuseHandoffScreen extends StatefulWidget {
  const RefuseHandoffScreen({super.key, required this.shipmentId});

  final String shipmentId;

  @override
  State<RefuseHandoffScreen> createState() => _RefuseHandoffScreenState();
}

class _RefuseHandoffReason {
  const _RefuseHandoffReason({
    required this.code,
    required this.label,
  });

  final String code;
  final String label;
}

class _RefuseHandoffScreenState extends State<RefuseHandoffScreen> {
  static const _reasons = [
    _RefuseHandoffReason(code: 'damaged_parcel', label: 'Damaged Parcel'),
    _RefuseHandoffReason(code: 'wrong_item', label: 'Wrong Item / Parcel'),
    _RefuseHandoffReason(code: 'other', label: 'Other Reason'),
  ];

  String? _selectedCode;
  String? _error;
  bool _submitting = false;
  final _noteController = TextEditingController();

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final code = _selectedCode;
    if (code == null) {
      setState(() => _error = 'Select a refusal reason');
      return;
    }

    final note = _noteController.text.trim();
    if (code == 'other' && note.length < 3) {
      setState(() => _error = 'Please describe what is wrong');
      return;
    }

    setState(() {
      _error = null;
      _submitting = true;
    });

    try {
      final auth = context.read<AuthProvider>();
      final repo = FulfillmentRepository(apiClient: auth.repository.apiClient);
      await repo.refuseHandoff(
        deliveryId: widget.shipmentId,
        reason: code,
        note: note.isEmpty ? null : note,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      AppToast.error(
        context,
        e.toString().replaceFirst('Exception: ', ''),
      );
      return;
    }

    if (!mounted) return;
    AppToast.success(context, 'Handoff refusal submitted');
    context.pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final typo = context.typo;
    final showNote = _selectedCode == 'other';

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: BackHeader(
        title: context.tr('Refuse Handoff'),
        fallbackRoute: '/receiver-tracking',
      ),
      body: ScrollableFormScreen(
        pinActions: true,
        actions: [
          AppButton(
            label: context.tr('Cancel'),
            variant: AppButtonVariant.outline,
            onPressed: _submitting ? null : () => context.pop(false),
          ),
          AppButton(
            label: _submitting
                ? context.tr('Submitting…')
                : context.tr('Submit Refusal'),
            variant: AppButtonVariant.danger,
            onPressed: _submitting ? null : _submit,
          ),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.tr('Why are you refusing this parcel?'),
              style: typo.h3.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(
              context.tr(
                'Inspect the parcel carefully. NFC confirmation will not run if you refuse.',
              ),
              style: typo.sm.copyWith(
                color: AppColors.textSecondary,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 20),
            for (final reason in _reasons) ...[
              _ReasonTile(
                label: reason.label,
                selected: _selectedCode == reason.code,
                onTap: () => setState(() {
                  _selectedCode = reason.code;
                  _error = null;
                }),
              ),
              const SizedBox(height: 10),
            ],
            if (showNote) ...[
              const SizedBox(height: 8),
              Text(
                context.tr('Tell us what is wrong'),
                style: typo.inputLabel.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _noteController,
                maxLines: 4,
                minLines: 3,
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
                decoration: InputDecoration(
                  hintText: context.tr('Describe the issue with the parcel...'),
                  hintStyle: typo.input.copyWith(color: AppColors.textDisabled),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                context.tr('Your reason will be saved with this delivery.'),
                style: typo.sm.copyWith(color: AppColors.textSecondary),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: typo.sm.copyWith(color: AppColors.danger),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ReasonTile extends StatelessWidget {
  const _ReasonTile({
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
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          decoration: BoxDecoration(
            color: selected
                ? AppColors.danger.withValues(alpha: 0.06)
                : AppColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? AppColors.danger : AppColors.border,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                color: selected ? AppColors.danger : AppColors.textDisabled,
                size: 22,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  context.tr(label),
                  style: typo.bodyBold.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
