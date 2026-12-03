import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/config/demo_mode.dart';
import '../core/widgets/app_toast.dart';
import '../providers/auth_provider.dart';
import '../providers/wallet_provider.dart';
import 'models/wallet_role.dart';
import 'parcel_creation_wallet_validation.dart';
import 'platform_fees.dart';
import 'wallet_service.dart';

/// Refreshes wallet balances from the API (live mode) before enforcing minimums.
abstract final class WalletGate {
  static Future<bool> ensureMinimum(
    BuildContext context,
    WalletRole role,
    double minimumUsd,
    String message,
  ) async {
    final demo = context.read<DemoModeProvider>().enabled;
    if (!demo) {
      try {
        await context.read<WalletProvider>().refresh(role, silent: true);
      } catch (_) {
        // Validation still uses the last synced WalletService cache.
      }
    }

    if (WalletService.availableUsd(role) >= minimumUsd) return true;
    if (!context.mounted) return false;
    AppToast.error(context, message);
    return false;
  }

  /// Balance check only — never deducts document/object platform fees.
  static Future<bool> ensureParcelCreation(
    BuildContext context, {
    String category = 'documents',
    bool paysReceiverFee = false,
  }) =>
      ensureMinimum(
        context,
        WalletRole.sender,
        PlatformFees.minWalletForSenderCreate(
          category: category,
          paysReceiverFee: paysReceiverFee,
        ),
        ParcelCreationWalletValidation.insufficientBalanceMessage,
      );

  /// Traveler trip gate: Europe €5 / non-Europe $5 (USD wallet check via backend).
  static Future<bool> ensureTravelerTripCreation(BuildContext context) async {
    final countryCode = context.read<AuthProvider>().user?.countryCode;
    final presentment = PlatformFees.travelerFeeForCountry(countryCode);

    var minUsd = presentment.amountMajor;
    try {
      if (!context.read<DemoModeProvider>().enabled) {
        final data =
            await context.read<WalletProvider>().fetchTravelerFee();
        final usdCents = data['usdCents'] ?? data['minWalletUsdCents'];
        if (usdCents is num && usdCents > 0) {
          minUsd = usdCents / 100.0;
        }
      }
    } catch (_) {
      // Fall back to presentment major amount when fee endpoint is unavailable.
    }

    if (!context.mounted) return false;
    return ensureMinimum(
      context,
      WalletRole.traveler,
      minUsd,
      'Minimum ${presentment.label} wallet balance is required to create a trip.',
    );
  }

  static Future<bool> ensureReceiverAccept(
    BuildContext context, {
    required String category,
    required bool paysReceiverFee,
    double platformFeeUsd = 0,
  }) {
    final minimum = platformFeeUsd > 0 ? platformFeeUsd : 0.0;
    if (minimum <= 0) return Future.value(true);
    return ensureMinimum(
      context,
      WalletRole.receiver,
      minimum,
      'You need at least ${WalletService.formatMajor(minimum)} in your wallet to accept (includes platform fee).',
    );
  }

  static Future<void> refreshRoles(
    BuildContext context,
    Iterable<WalletRole> roles,
  ) async {
    if (context.read<DemoModeProvider>().enabled) return;
    try {
      // Always pull full history so available balance and recent fee rows stay
      // in sync after Pay Now / platform-fee charges.
      await context.read<WalletProvider>().refresh(
            roles.isEmpty ? null : roles.first,
            silent: true,
            includeFullHistory: true,
          );
    } catch (_) {}
  }
}
