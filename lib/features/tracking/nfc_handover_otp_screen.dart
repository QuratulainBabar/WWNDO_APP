import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/api/api_exception.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/app_toast.dart';
import '../../core/widgets/otp_code_field.dart';
import '../../data/models/wallet_role.dart';
import '../../data/services/fulfillment_repository.dart';
import '../../data/wallet_gate.dart';
import '../../l10n/app_localizations.dart';
import '../../providers/auth_provider.dart';

/// Post-NFC Handover Verification OTP (collection or delivery).
/// Both parties see the same backend OTP, enter it, and confirm separately.
class NfcHandoverOtpScreen extends StatefulWidget {
  const NfcHandoverOtpScreen({
    super.key,
    required this.shipmentId,
    required this.checkpoint,
    required this.isTraveler,
    this.initialOtpCode,
    this.initialExpiresAt,
  });

  final String shipmentId;
  final int checkpoint;
  final bool isTraveler;
  final String? initialOtpCode;
  final DateTime? initialExpiresAt;

  @override
  State<NfcHandoverOtpScreen> createState() => _NfcHandoverOtpScreenState();
}

class _NfcHandoverOtpScreenState extends State<NfcHandoverOtpScreen> {
  final _otpController = TextEditingController();
  final _otpFocus = FocusNode();

  bool _loading = true;
  bool _submitting = false;
  bool _youConfirmed = false;
  bool _peerConfirmed = false;
  bool _expired = false;
  String? _otpCode;
  String? _statusMessage;
  DateTime? _expiresAt;
  Timer? _peerPoll;
  Timer? _codePoll;
  Timer? _countdown;

  bool get _isCheckpoint2 => widget.checkpoint == 2;
  String get _handoverType => _isCheckpoint2 ? 'delivery' : 'collection';
  bool get _hasDisplayCode => (_otpCode ?? '').length == 6;

  @override
  void initState() {
    super.initState();
    _otpCode = widget.initialOtpCode;
    _expiresAt = widget.initialExpiresAt;
    if (_hasDisplayCode) {
      _loading = false;
      _startCountdown();
    }
    unawaited(_loadSession());
  }

  @override
  void dispose() {
    _peerPoll?.cancel();
    _codePoll?.cancel();
    _countdown?.cancel();
    _otpController.dispose();
    _otpFocus.dispose();
    super.dispose();
  }

  FulfillmentRepository _repo() {
    final auth = context.read<AuthProvider>();
    return FulfillmentRepository(apiClient: auth.repository.apiClient);
  }

  Future<void> _loadSession({bool showLoader = true}) async {
    if (showLoader && !_hasDisplayCode && mounted) {
      setState(() {
        _loading = true;
        _statusMessage = null;
      });
    }
    try {
      final session = await _repo().getHandoverOtp(
        deliveryId: widget.shipmentId,
        handoverType: _handoverType,
      );
      if (!mounted) return;
      _applySession(session);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _statusMessage = e.message;
      });
      // Keep retrying until the shared OTP is available on this device.
      if (!_hasDisplayCode) _startCodePoll();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _statusMessage = e.toString();
      });
      if (!_hasDisplayCode) _startCodePoll();
    }
  }

  void _applySession(Map<String, dynamic> session) {
    final code = session['otpCode']?.toString();
    final expiresRaw = session['expiresAt'];
    DateTime? expiresAt;
    if (expiresRaw != null) {
      expiresAt = DateTime.tryParse(expiresRaw.toString())?.toLocal();
    }
    final status = session['status']?.toString() ?? 'pending';
    final youConfirmed = session['youConfirmed'] == true;
    final peerConfirmed = session['peerConfirmed'] == true;
    final both =
        session['bothConfirmed'] == true || (youConfirmed && peerConfirmed);
    final handoverComplete =
        session['handoverComplete'] == true || status == 'verified';

    setState(() {
      _loading = false;
      if (code != null && code.length == 6) _otpCode = code;
      if (expiresAt != null) _expiresAt = expiresAt;
      _youConfirmed = youConfirmed;
      _peerConfirmed = peerConfirmed;
      _expired = status == 'expired' ||
          (expiresAt != null && expiresAt.isBefore(DateTime.now()));
      _statusMessage = !_hasDisplayCode
          ? 'Loading verification code…'
          : (_youConfirmed && !_peerConfirmed
              ? 'Waiting for the other party to confirm…'
              : null);
    });
    _startCountdown();

    if (!_hasDisplayCode && !handoverComplete) {
      _startCodePoll();
    } else {
      _codePoll?.cancel();
    }

    if (_youConfirmed && !handoverComplete) {
      _startPeerPoll();
    }
    if (handoverComplete || (both && status == 'verified')) {
      unawaited(_goToSuccess());
    }
  }

  void _startCodePoll() {
    if (_codePoll != null) return;
    _codePoll = Timer.periodic(const Duration(milliseconds: 800), (_) {
      if (!mounted || _hasDisplayCode) {
        _codePoll?.cancel();
        _codePoll = null;
        return;
      }
      unawaited(_loadSession(showLoader: false));
    });
  }

  void _startCountdown() {
    _countdown?.cancel();
    if (_expiresAt == null) return;
    _countdown = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final left = _expiresAt!.difference(DateTime.now());
      if (left.inSeconds <= 0) {
        setState(() => _expired = true);
        _countdown?.cancel();
      } else {
        setState(() {});
      }
    });
  }

  void _startPeerPoll() {
    _peerPoll?.cancel();
    _peerPoll = Timer.periodic(const Duration(milliseconds: 900), (_) {
      unawaited(_pollPeer());
    });
    unawaited(_pollPeer());
  }

  Future<void> _pollPeer() async {
    if (!mounted || !_youConfirmed) return;
    try {
      final session = await _repo().getHandoverOtp(
        deliveryId: widget.shipmentId,
        handoverType: _handoverType,
      );
      if (!mounted) return;
      final peer = session['peerConfirmed'] == true;
      final both = session['bothConfirmed'] == true;
      final status = session['status']?.toString();
      final complete = session['handoverComplete'] == true ||
          status == 'verified' ||
          both;
      final code = session['otpCode']?.toString();
      setState(() {
        _peerConfirmed = peer;
        if (code != null && code.length == 6) _otpCode = code;
        if (peer) {
          _statusMessage = 'Peer confirmed. Completing handover…';
        }
      });
      if (complete) {
        _peerPoll?.cancel();
        await _goToSuccess();
      }
    } catch (_) {
      // Keep polling.
    }
  }

  Future<void> _resend() async {
    setState(() {
      _submitting = true;
      _statusMessage = null;
      _expired = false;
      _youConfirmed = false;
      _peerConfirmed = false;
      _otpController.clear();
    });
    try {
      final session = await _repo().resendHandoverOtp(
        deliveryId: widget.shipmentId,
        handoverType: _handoverType,
      );
      if (!mounted) return;
      _applySession(session);
      AppToast.success(context, context.tr('New OTP generated'));
    } on ApiException catch (e) {
      if (!mounted) return;
      AppToast.error(context, e.message);
    } catch (e) {
      if (!mounted) return;
      AppToast.error(context, e.toString());
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _confirm() async {
    final code = _otpController.text.trim();
    if (code.length != 6) {
      AppToast.error(context, context.tr('Enter the 6-digit OTP'));
      return;
    }
    if (!_hasDisplayCode) {
      AppToast.error(
        context,
        context.tr('Verification code is still loading. Please wait.'),
      );
      return;
    }
    if (_expired) {
      AppToast.error(context, context.tr('OTP expired. Please resend.'));
      return;
    }
    setState(() {
      _submitting = true;
      _statusMessage = null;
    });
    try {
      final result = await _repo().confirmHandoverOtp(
        deliveryId: widget.shipmentId,
        handoverType: _handoverType,
        code: code,
      );
      if (!mounted) return;
      final you = result['youConfirmed'] == true;
      final peer = result['peerConfirmed'] == true;
      final both = result['bothConfirmed'] == true;
      final complete = result['handoverComplete'] == true;
      setState(() {
        _youConfirmed = you;
        _peerConfirmed = peer;
        _submitting = false;
        _statusMessage = you && !peer
            ? 'OTP accepted. Waiting for the other party…'
            : null;
      });
      if (complete || both) {
        await _goToSuccess();
        return;
      }
      if (you) _startPeerPoll();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      if (e.code == 'OTP_EXPIRED' || e.code == 'OTP_LOCKED') {
        setState(() => _expired = true);
      }
      AppToast.error(context, e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      AppToast.error(context, e.toString());
    }
  }

  Future<void> _goToSuccess() async {
    _peerPoll?.cancel();
    _codePoll?.cancel();
    _countdown?.cancel();
    if (!mounted) return;

    if (_isCheckpoint2) {
      await WalletGate.refreshRoles(context, [
        WalletRole.sender,
        WalletRole.traveler,
        WalletRole.receiver,
      ]);
      if (!mounted) return;
      if (widget.isTraveler) {
        context.pushReplacement(
          '/traveler-nfc-success',
          extra: {'shipmentId': widget.shipmentId, 'waitingForPeer': false},
        );
      } else {
        context.pushReplacement(
          '/receiver-nfc-success',
          extra: {'shipmentId': widget.shipmentId, 'waitingForPeer': false},
        );
      }
      return;
    }

    context.pushReplacement(
      '/nfc-confirm/success',
      extra: {
        'shipmentId': widget.shipmentId,
        'isTraveler': widget.isTraveler,
        'waitingForPeer': false,
      },
    );
  }

  String get _remainingLabel {
    if (_expiresAt == null) return '--:--';
    final left = _expiresAt!.difference(DateTime.now());
    if (left.isNegative) return '00:00';
    final m = left.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = left.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final typo = context.typo;
    final title = _isCheckpoint2
        ? context.tr('Delivery Verification')
        : context.tr('Handover Verification');
    final subtitle = _isCheckpoint2
        ? context.tr(
            'Enter the same OTP on both phones to confirm delivery.',
          )
        : context.tr(
            'Enter the same OTP on both phones to confirm collection.',
          );

    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [AppColors.nfcGradientStart, AppColors.primary],
          ),
        ),
        child: SafeArea(
          child: _loading && !_hasDisplayCode
              ? const Center(
                  child: CircularProgressIndicator(color: Colors.white),
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: Column(
                    children: [
                      const SizedBox(height: 12),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: IconButton(
                          onPressed: () => context.pop(),
                          icon: const Icon(
                            Icons.arrow_back_ios_new_rounded,
                            color: Colors.white,
                            size: 20,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Icon(
                        Icons.verified_user_outlined,
                        color: Colors.white.withValues(alpha: 0.95),
                        size: 42,
                      ),
                      const SizedBox(height: 18),
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: typo.nfcTitle.copyWith(fontSize: 26),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        subtitle,
                        textAlign: TextAlign.center,
                        style: typo.nfcBody,
                      ),
                      const SizedBox(height: 18),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.28),
                          ),
                        ),
                        child: Text(
                          context.tr(
                            'Trip / Delivery ID: ${widget.shipmentId}',
                          ),
                          textAlign: TextAlign.center,
                          style: typo.bodyBold.copyWith(
                            color: Colors.white,
                            fontSize: 15,
                          ),
                        ),
                      ),
                      const SizedBox(height: 28),
                      Text(
                        context.tr('Your Verification Code'),
                        style: typo.sm.copyWith(color: Colors.white70),
                      ),
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          vertical: 18,
                          horizontal: 16,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Text(
                          _hasDisplayCode ? _otpCode! : '------',
                          textAlign: TextAlign.center,
                          style: typo.nfcTitle.copyWith(
                            fontSize: 36,
                            letterSpacing: 8,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        context.tr('Same OTP for both users'),
                        style: typo.caption.copyWith(
                          color: Colors.white.withValues(alpha: 0.75),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _expired
                            ? context.tr('OTP expired')
                            : context.tr('Expires in $_remainingLabel'),
                        style: typo.sm.copyWith(
                          color: _expired
                              ? const Color(0xFFFFB4B4)
                              : Colors.white70,
                        ),
                      ),
                      const SizedBox(height: 28),
                      if (!_youConfirmed) ...[
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            context.tr('Enter OTP to confirm'),
                            style: typo.sm.copyWith(color: Colors.white70),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Theme(
                          data: Theme.of(context).copyWith(
                            inputDecorationTheme:
                                const InputDecorationTheme(
                              fillColor: Colors.white,
                            ),
                          ),
                          child: OtpCodeField(
                            controller: _otpController,
                            focusNode: _otpFocus,
                          ),
                        ),
                        const SizedBox(height: 20),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            onPressed: _submitting ||
                                    _expired ||
                                    !_hasDisplayCode
                                ? null
                                : _confirm,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: AppColors.primary,
                              disabledBackgroundColor:
                                  Colors.white.withValues(alpha: 0.45),
                              padding: const EdgeInsets.symmetric(
                                vertical: 14,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: _submitting
                                ? const SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.4,
                                    ),
                                  )
                                : Text(
                                    context.tr('Confirm'),
                                    style: typo.button.copyWith(
                                      color: AppColors.primary,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                          ),
                        ),
                      ] else ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            children: [
                              Icon(
                                _peerConfirmed
                                    ? Icons.check_circle_rounded
                                    : Icons.hourglass_top_rounded,
                                color: Colors.white,
                                size: 36,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                _peerConfirmed
                                    ? context.tr('OTP Verified!')
                                    : context.tr(
                                        'Waiting for peer confirmation',
                                      ),
                                textAlign: TextAlign.center,
                                style: typo.bodyBold.copyWith(
                                  color: Colors.white,
                                ),
                              ),
                              if (_statusMessage != null) ...[
                                const SizedBox(height: 6),
                                Text(
                                  context.tr(_statusMessage!),
                                  textAlign: TextAlign.center,
                                  style: typo.sm.copyWith(
                                    color: Colors.white70,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      TextButton(
                        onPressed: _submitting ? null : _resend,
                        child: Text(
                          context.tr('Resend OTP'),
                          style: typo.button.copyWith(color: Colors.white),
                        ),
                      ),
                      if (_statusMessage != null && !_youConfirmed) ...[
                        const SizedBox(height: 8),
                        Text(
                          context.tr(_statusMessage!),
                          textAlign: TextAlign.center,
                          style: typo.sm.copyWith(color: Colors.white70),
                        ),
                      ],
                      const SizedBox(height: 20),
                      OutlinedButton(
                        onPressed: () => context.pop(),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          backgroundColor:
                              Colors.white.withValues(alpha: 0.1),
                          side: BorderSide(
                            color: Colors.white.withValues(alpha: 0.38),
                            width: 1.5,
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 44,
                            vertical: 14,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        child: Text(
                          context.tr('Cancel'),
                          style: typo.button.copyWith(
                            color: Colors.white,
                            fontSize: 14,
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}
