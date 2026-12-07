import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_button.dart';
import '../../../l10n/app_localizations.dart';

/// Shows photo guidelines before the camera / gallery picker.
/// Returns `true` when the user taps Continue.
Future<bool> showParcelPhotoGuidelinesDialog(BuildContext context) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => const _ParcelPhotoGuidelinesDialog(),
  );
  return result == true;
}

class _ParcelPhotoGuidelinesDialog extends StatelessWidget {
  const _ParcelPhotoGuidelinesDialog();

  static const _guidelines = [
    'Take a clear and properly visible photo of your parcel.',
    'The current condition of the parcel should be clearly visible.',
    'This photo will be used as evidence for insurance claims and reimbursement.',
  ];

  @override
  Widget build(BuildContext context) {
    final typo = context.typo;
    final size = MediaQuery.sizeOf(context);
    final width = (size.width - 40).clamp(0.0, 420.0);

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      backgroundColor: AppColors.surface,
      child: SizedBox(
        width: width,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    const Icon(
                      Icons.photo_camera_outlined,
                      color: AppColors.primary,
                      size: 34,
                    ),
                    Positioned(
                      right: 10,
                      bottom: 10,
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: const BoxDecoration(
                          color: AppColors.success,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.check_rounded,
                          color: Colors.white,
                          size: 14,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text(
                context.tr('Photo Guidelines'),
                textAlign: TextAlign.center,
                style: typo.h3.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 16),
              for (final guideline in _guidelines) ...[
                _GuidelineRow(text: guideline),
                const SizedBox(height: 10),
              ],
              const SizedBox(height: 8),
              AppButton(
                label: context.tr('Continue'),
                onPressed: () => Navigator.pop(context, true),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GuidelineRow extends StatelessWidget {
  const _GuidelineRow({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final typo = context.typo;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 22,
          height: 22,
          margin: const EdgeInsets.only(top: 1),
          decoration: BoxDecoration(
            color: AppColors.success.withValues(alpha: 0.14),
            shape: BoxShape.circle,
          ),
          child: const Icon(
            Icons.check_rounded,
            color: AppColors.success,
            size: 14,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            context.tr(text),
            style: typo.sm.copyWith(
              color: AppColors.textPrimary,
              height: 1.4,
            ),
          ),
        ),
      ],
    );
  }
}
