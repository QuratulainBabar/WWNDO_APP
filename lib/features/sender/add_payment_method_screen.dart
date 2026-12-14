import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/api/api_exception.dart';
import '../../core/config/demo_mode.dart';
import '../../core/layout/responsive.dart';
import '../../core/payments/stripe_payments.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/app_toast.dart';
import '../../core/widgets/back_header.dart';
import '../../data/services/wallet_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/auth_provider.dart';

class AddPaymentMethodScreen extends StatefulWidget {
  const AddPaymentMethodScreen({super.key});

  @override
  State<AddPaymentMethodScreen> createState() => _AddPaymentMethodScreenState();
}

class _AddPaymentMethodScreenState extends State<AddPaymentMethodScreen> {
  bool _busy = false;

  WalletRepository _walletRepo() {
    final auth = context.read<AuthProvider>();
    return WalletRepository(
      apiClient: auth.repository.apiClient,
      demoMode: context.read<DemoModeProvider>(),
    );
  }

  Future<void> _addCreditCard() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final data = await _walletRepo().createCardSetupIntent();
      final clientSecret = data['clientSecret'] as String?;
      if (clientSecret == null || clientSecret.isEmpty) {
        throw const ApiException(
            message: 'Setup intent secret is missing',
            code: 'STRIPE_ERROR');
      }
      await StripePayments.presentSetupIntent(
        setupIntentClientSecret: clientSecret,
      );
      if (mounted) {
        AppToast.success(context, context.tr('Card saved successfully'));
        context.pop(true);
      }
    } on ApiException catch (e) {
      if (mounted) AppToast.error(context, e.message);
    } catch (e) {
      if (mounted) {
        final msg = e.toString().contains('cancel')
            ? context.tr('Card setup cancelled')
            : context.tr('Something went wrong. Please try again.');
        AppToast.error(context, msg);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _selectRevolutPay() {
    if (_busy) return;
    AppToast.success(
      context,
      context.tr(
        'Revolut Pay appears in Stripe Payment Sheet when available',
      ),
    );
    // Return without saving — Payment Methods already offers Revolut Pay.
    context.pop(false);
  }

  @override
  Widget build(BuildContext context) {
    final typo = context.typo;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: BackHeader(title: context.tr('Add Payment Method')),
      body: Padding(
        padding: context.pagePadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 8),
            Text(
              context.tr('Choose how to pay'),
              style: typo.h3.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 16),
            _OptionCard(
              icon: Icons.credit_card_rounded,
              title: context.tr('Credit / Debit Card'),
              subtitle: context.tr('Save a card via Stripe for future payments'),
              busy: _busy,
              onTap: _addCreditCard,
            ),
            const SizedBox(height: 12),
            _OptionCard(
              icon: Icons.account_balance_rounded,
              title: context.tr('Revolut Pay'),
              subtitle: context.tr(
                'Use Revolut Pay in Stripe when topping up or paying',
              ),
              busy: _busy,
              onTap: _selectRevolutPay,
            ),
          ],
        ),
      ),
    );
  }
}

class _OptionCard extends StatelessWidget {
  const _OptionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.busy = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final typo = context.typo;
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: busy ? null : onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Icon(icon, color: AppColors.primary, size: 32),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style:
                            typo.bodyBold.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text(subtitle,
                        style:
                            typo.sm.copyWith(color: AppColors.textSecondary)),
                  ],
                ),
              ),
              if (busy)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Icon(Icons.chevron_right_rounded,
                    color: AppColors.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}
