import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:nfc_manager/nfc_manager.dart';
import 'package:nfc_manager/nfc_manager_android.dart';

/// Hardware NFC handoff helper.
///
/// Approval requires a genuine NFC discovery event from the device radio.
/// Simulated taps are opt-in only (dev/web) and never used as a silent fallback
/// after timeout — that previously allowed remote "matches" with no proximity.
class NfcHandoffService {
  NfcHandoffService._();

  /// How long to keep listening for a physical NFC interaction.
  /// NFC range is centimetres; users need time to bring phones together.
  static const Duration defaultTimeout = Duration(seconds: 45);

  static Future<bool> isAvailable() async {
    if (kIsWeb) return false;
    try {
      if (!(Platform.isAndroid || Platform.isIOS)) return false;
      final availability = await NfcManager.instance.checkAvailability();
      return availability == NfcAvailability.enabled;
    } catch (_) {
      return false;
    }
  }

  /// Waits for an NFC tag / peer discovery, then returns a device id string.
  ///
  /// When [allowSimulate] is false (production path), timeout or session failure
  /// does **not** invent a tap — callers must retry or use an explicit sim path.
  static Future<String> waitForTap({
    Duration timeout = defaultTimeout,
    bool allowSimulate = false,
    void Function(String status)? onStatus,
  }) async {
    final available = await isAvailable();
    if (!available) {
      if (!allowSimulate) {
        throw StateError(
          'NFC is not available. Hold an NFC-capable phone close to complete handoff.',
        );
      }
      onStatus?.call('Confirming secure tap…');
      return 'sim-${DateTime.now().millisecondsSinceEpoch}';
    }

    onStatus?.call('Hold phones together to tap NFC…');
    final completer = Completer<String>();
    Timer? timeoutTimer;

    timeoutTimer = Timer(timeout, () {
      if (!completer.isCompleted) {
        NfcManager.instance.stopSession().catchError((_) {});
        completer.completeError(
          TimeoutException(
            'No NFC tap detected. Keep phones almost touching and retry.',
          ),
        );
      }
    });

    try {
      // iso14443 is the phone NFC reader path; discovery only fires in range.
      await NfcManager.instance.startSession(
        pollingOptions: {NfcPollingOption.iso14443},
        onDiscovered: (NfcTag tag) async {
          if (completer.isCompleted) return;
          final id = _tagId(tag);
          completer.complete(id);
          unawaited(NfcManager.instance.stopSession().catchError((_) {}));
        },
      );
    } catch (e) {
      timeoutTimer.cancel();
      if (allowSimulate) {
        onStatus?.call('NFC session failed — using simulated tap');
        return 'sim-${DateTime.now().millisecondsSinceEpoch}';
      }
      rethrow;
    }

    try {
      final deviceId = await completer.future;
      timeoutTimer.cancel();
      return deviceId;
    } catch (e) {
      timeoutTimer.cancel();
      await NfcManager.instance.stopSession().catchError((_) {});
      // Never silently simulate after a real NFC listen timeout.
      rethrow;
    }
  }

  static String _tagId(NfcTag tag) {
    try {
      final android = NfcTagAndroid.from(tag);
      if (android != null && android.id.isNotEmpty) {
        return android.id
            .map((b) => b.toRadixString(16).padLeft(2, '0'))
            .join();
      }
    } catch (_) {}
    // Discovery still proves RF contact even without a stable Android id.
    return 'nfc-${DateTime.now().millisecondsSinceEpoch}';
  }

  static Future<void> stop() async {
    try {
      await NfcManager.instance.stopSession();
    } catch (_) {}
  }
}
