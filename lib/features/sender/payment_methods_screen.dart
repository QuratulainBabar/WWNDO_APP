import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/config/demo_mode.dart';
import '../../core/layout/responsive.dart';
import '../../core/platform/platform_ui.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/back_header.dart';
import '../../data/services/wallet_repository.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/auth_provider.dart';

/// Result returned when the sender picks a payment method and taps Continue.
class PaymentMethodResult {
  const PaymentMethodResult({
    required this.method,
    this.paymentMethodId,
  });

  /// 'wallet', 'saved_card', or 'stripe_new' (open Payment Sheet).
  final String method;

  /// Stripe PaymentMethod id when method == 'saved_card'.
  final String? paymentMethodId;
}

class PaymentMethodsScreen extends StatefulWidget {
  const PaymentMethodsScreen({
    super.key,
    required this.totalCents,
    required this.walletAvailableCents,
    required this.walletEnabled,
    required this.stripeEnabled,
  });

  final int totalCents;
  final int walletAvailableCents;
  final bool walletEnabled;
  final bool stripeEnabled;

  @override
  State<PaymentMethodsScreen> createState() => _PaymentMethodsScreenState();
}

class _PaymentMethodsScreenState extends State<PaymentMethodsScreen> {
  List<Map<String, dynamic>> _cards = [];
  bool _loading = true;
  String? _selectedCardId;
  String _selectedMethod = 'wallet'; // 'wallet' | 'saved_card'

  @override
  void initState() {
    super.initState();
    _loadCards();
  }

  WalletRepository _walletRepo() {
    final auth = context.read<AuthProvider>();
    return WalletRepository(
      apiClient: auth.repository.apiClient,
      demoMode: context.read<DemoModeProvider>(),
    );
  }

  Future<void> _loadCards() async {
    setState(() => _loading = true);
    try {
      final cards = await _walletRepo().listSavedCards();
      if (!mounted) return;
      setState(() {
        _cards = cards;
        _loading = false;
        // Auto-select first card if wallet can't cover total and cards exist.
        if (widget.walletAvailableCents < widget.totalCents &&
            cards.isNotEmpty) {
          _selectedMethod = 'saved_card';
          _selectedCardId = cards.first['id'] as String?;
        }
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _addPaymentMethod() async {
    final added = await context.push<bool>('/add-payment-method');
    if (added == true && mounted) {
      await _loadCards();
    }
  }

  void _selectWallet() {
    setState(() {
      _selectedMethod = 'wallet';
      _selectedCardId = null;
    });
  }

  void _selectCard(String cardId) {
    setState(() {
      _selectedMethod = 'saved_card';
      _selectedCardId = cardId;
    });
  }

  void _continue() {
    if (_selectedMethod == 'wallet') {
      context.pop(const PaymentMethodResult(method: 'wallet'));
    } else if (_selectedMethod == 'saved_card' && _selectedCardId != null) {
      context.pop(PaymentMethodResult(
        method: 'saved_card',
        paymentMethodId: _selectedCardId,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final typo = context.typo;
    final totalStr = '\$${(widget.totalCents / 100).toStringAsFixed(2)}';
    final walletStr =
        '\$${(widget.walletAvailableCents / 100).toStringAsFixed(2)}';
    final walletCovers = widget.walletAvailableCents >= widget.totalCents;
    final canContinue = _selectedMethod == 'wallet' ||
        (_selectedMethod == 'saved_card' && _selectedCardId != null);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: BackHeader(title: context.tr('Payment Methods')),
      body: SingleChildScrollView(
        physics: PlatformUi.scrollPhysics,
        padding: context.pagePadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.walletEnabled) ...[
              Text(
                context.tr('Wallet'),
                style: typo.h3.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              _MethodTile(
                leading: const Icon(Icons.account_balance_wallet_rounded,
                    color: AppColors.primary),
                title: context.tr('Pay from wallet'),
                subtitle: 'Available: $walletStr',
                selected: _selectedMethod == 'wallet',
                onTap: _selectWallet,
              ),
              if (!walletCovers)
                Padding(
                  padding: const EdgeInsets.only(top: 4, left: 4),
                  child: Text(
                    context.tr('Insufficient balance for $totalStr'),
                    style: typo.sm.copyWith(color: AppColors.danger),
                  ),
                ),
              const SizedBox(height: 20),
            ],

            Text(
              context.tr('Your Cards'),
              style: typo.h3.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),

            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: CircularProgressIndicator()),
              )
            else ...[
              if (_cards.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    context.tr('No saved cards yet.'),
                    style: typo.sm.copyWith(color: AppColors.textSecondary),
                  ),
                ),
              for (final card in _cards) ...[
                _SavedCardTile(
                  card: card,
                  selected: _selectedMethod == 'saved_card' &&
                      _selectedCardId == card['id'],
                  onTap: () => _selectCard(card['id'] as String),
                ),
                const SizedBox(height: 8),
              ],
            ],

            const SizedBox(height: 8),
            GestureDetector(
              onTap: _addPaymentMethod,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border:
                      Border.all(color: AppColors.border, style: BorderStyle.solid),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.add_rounded, color: AppColors.primary),
                    const SizedBox(width: 8),
                    Text(
                      context.tr('Add Payment Method'),
                      style: typo.bodyBold.copyWith(
                        color: AppColors.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 28),
            AppButton(
              label: context.tr('Continue'),
              onPressed: canContinue ? _continue : null,
            ),
          ],
        ),
      ),
    );
  }
}

class _MethodTile extends StatelessWidget {
  const _MethodTile({
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final Widget leading;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final typo = context.typo;
    final borderColor = selected ? AppColors.primary : AppColors.border;
    final bg = selected
        ? AppColors.primary.withValues(alpha: 0.06)
        : AppColors.surface;

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: borderColor, width: selected ? 1.5 : 1),
          ),
          child: Row(
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked
                    : Icons.radio_button_off,
                color: selected ? AppColors.primary : AppColors.textSecondary,
              ),
              const SizedBox(width: 12),
              leading,
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: typo.bodyBold
                            .copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(subtitle,
                        style: typo.sm
                            .copyWith(color: AppColors.textSecondary)),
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

class _SavedCardTile extends StatelessWidget {
  const _SavedCardTile({
    required this.card,
    required this.selected,
    required this.onTap,
  });

  final Map<String, dynamic> card;
  final bool selected;
  final VoidCallback onTap;

  IconData _brandIcon(String brand) {
    switch (brand.toLowerCase()) {
      case 'visa':
        return Icons.credit_card;
      case 'mastercard':
        return Icons.credit_card;
      case 'amex':
        return Icons.credit_card;
      default:
        return Icons.credit_card;
    }
  }

  @override
  Widget build(BuildContext context) {
    final typo = context.typo;
    final brand = card['brand'] as String? ?? 'card';
    final last4 = card['last4'] as String? ?? '****';
    final expMonth = card['expMonth'];
    final expYear = card['expYear'];
    final expiry = expMonth != null && expYear != null
        ? 'Exp ${expMonth.toString().padLeft(2, '0')}/${expYear.toString().substring(expYear.toString().length - 2)}'
        : '';
    final borderColor = selected ? AppColors.primary : AppColors.border;
    final bg = selected
        ? AppColors.primary.withValues(alpha: 0.06)
        : AppColors.surface;

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: borderColor, width: selected ? 1.5 : 1),
          ),
          child: Row(
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked
                    : Icons.radio_button_off,
                color: selected ? AppColors.primary : AppColors.textSecondary,
              ),
              const SizedBox(width: 12),
              Icon(_brandIcon(brand), color: AppColors.primary, size: 28),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${brand[0].toUpperCase()}${brand.substring(1)}  ••••  $last4',
                      style: typo.bodyBold.copyWith(fontWeight: FontWeight.w700),
                    ),
                    if (expiry.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          expiry,
                          style: typo.sm.copyWith(color: AppColors.textSecondary),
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
