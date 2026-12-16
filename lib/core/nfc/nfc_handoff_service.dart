import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:nfc_manager/nfc_manager.dart';

/// Hardware proximity handoff helper (phone ↔ phone).
///
/// Paths:
/// - **Android↔Android:** HCE traveler + reader NFC (unchanged)
/// - **iPhone↔iPhone:** Nearby Interaction (UWB)
/// - **Android↔iPhone:** BLE close-range (opposite-OS ads only)
///
/// HCE is **not** torn down when the emulator side detects SELECT — that was
/// dropping the RF link before the reader finished, so one phone reached OTP
/// while the other timed out.
///
/// Simulated taps remain opt-in only (dev/web) — never a silent timeout fallback.
class NfcHandoffService {
  NfcHandoffService._();

  static const Duration defaultTimeout = Duration(seconds: 60);

  static const _channel = MethodChannel('com.wwngo.app/nfc_hce');
  static const _events = EventChannel('com.wwngo.app/nfc_hce_events');

  /// iPhone↔iPhone only (Nearby Interaction).
  static const _iosChannel = MethodChannel('com.wwngo.app/ios_proximity');
  static const _iosEvents = EventChannel('com.wwngo.app/ios_proximity_events');

  /// Android↔iPhone only (BLE). Ignores same-OS peers.
  static const _crossChannel = MethodChannel('com.wwngo.app/cross_proximity');
  static const _crossEvents =
      EventChannel('com.wwngo.app/cross_proximity_events');

  static bool _stopRequested = false;
  static bool _hceHeld = false;

  static Future<bool> isAvailable() async {
    if (kIsWeb) return false;
    try {
      if (Platform.isIOS) {
        final ni = await _iosChannel.invokeMethod<bool>('isSupported');
        if (ni == true) return true;
        final cross = await _crossChannel.invokeMethod<bool>('isSupported');
        if (cross == true) return true;
      }
      if (Platform.isAndroid) {
        final cross = await _crossChannel.invokeMethod<bool>('isSupported');
        if (cross == true) return true;
      }
      if (!(Platform.isAndroid || Platform.isIOS)) return false;
      final availability = await NfcManager.instance.checkAvailability();
      return availability == NfcAvailability.enabled;
    } catch (_) {
      return false;
    }
  }

  /// Waits for a genuine peer proximity interaction.
  ///
  /// [sessionToken] must match on both phones (delivery id + checkpoint).
  /// [asEmulator] true = this phone hosts HCE (traveler on Android only).
  static Future<String> waitForTap({
    required String sessionToken,
    Duration timeout = defaultTimeout,
    bool asEmulator = false,
    @Deprecated('Use asEmulator') bool emulateFirst = false,
    bool allowSimulate = false,
    void Function(String status)? onStatus,
  }) async {
    _stopRequested = false;
    final token = _normalizeToken(sessionToken);
    if (token.isEmpty) {
      throw StateError('NFC session token is missing.');
    }

    try {
      late final String id;
      if (Platform.isIOS) {
        onStatus?.call('Hold phones almost touching…');
        // Race: iPhone↔iPhone (UWB) + Android↔iPhone (BLE).
        id = await _firstSuccess([
          _waitAsIosProximity(token, timeout, onStatus),
          _waitAsCrossPlatform(token, timeout, onStatus),
        ]);
      } else if (Platform.isAndroid) {
        final emulate = asEmulator || emulateFirst;
        final nfcAvailable = await _androidNfcAvailable();
        final crossAvailable =
            await _crossChannel.invokeMethod<bool>('isSupported') == true;

        if (!nfcAvailable && !crossAvailable) {
          if (!allowSimulate) {
            throw StateError(
              'NFC/Bluetooth not available. Hold phones close to complete handoff.',
            );
          }
          onStatus?.call('Confirming secure tap…');
          return 'sim-${DateTime.now().millisecondsSinceEpoch}';
        }

        onStatus?.call('Hold phones almost touching…');
        final futures = <Future<String>>[];
        if (nfcAvailable) {
          futures.add(
            emulate
                ? _waitAsEmulator(token, timeout, onStatus)
                : _waitAsReader(token, timeout, onStatus),
          );
        }
        if (crossAvailable) {
          futures.add(_waitAsCrossPlatform(token, timeout, onStatus));
        }
        id = await _firstSuccess(futures);
      } else {
        throw StateError('Handoff is only supported on Android and iPhone.');
      }

      // Cross-path win does not need HCE held for an NFC peer.
      if (id.startsWith('xplat-')) {
        _hceHeld = false;
        try {
          if (Platform.isAndroid) {
            await _channel.invokeMethod('stopEmulation');
            await _channel.invokeMethod('stopReader');
          }
        } catch (_) {}
      }
      return id;
    } catch (e) {
      await stop();
      if (allowSimulate) {
        onStatus?.call('Handoff failed — using simulated tap');
        return 'sim-${DateTime.now().millisecondsSinceEpoch}';
      }
      rethrow;
    } finally {
      // Stop BLE / iOS NI extras; HCE may stay held for Android NFC peer.
      await _stopCrossOnly();
      try {
        if (!kIsWeb && Platform.isIOS) {
          await _iosChannel.invokeMethod('stop');
        }
      } catch (_) {}
    }
  }

  static Future<bool> _androidNfcAvailable() async {
    try {
      final availability = await NfcManager.instance.checkAvailability();
      return availability == NfcAvailability.enabled;
    } catch (_) {
      return false;
    }
  }

  /// First future to succeed wins; if all fail, last error is thrown.
  static Future<String> _firstSuccess(List<Future<String>> futures) {
    if (futures.isEmpty) {
      return Future.error(StateError('No handoff path available.'));
    }
    final done = Completer<String>();
    var remaining = futures.length;
    Object? lastError;

    for (final f in futures) {
      f.then((value) {
        if (!done.isCompleted) done.complete(value);
      }, onError: (Object e, StackTrace _) {
        lastError = e;
        remaining--;
        if (remaining == 0 && !done.isCompleted) {
          done.completeError(lastError ?? e);
        }
      });
    }
    return done.future;
  }

  /// Android↔iPhone BLE. Native side ignores same-OS advertisements.
  static Future<String> _waitAsCrossPlatform(
    String token,
    Duration timeout,
    void Function(String status)? onStatus,
  ) async {
    final completer = Completer<String>();
    StreamSubscription? sub;
    Timer? timer;

    try {
      final supported =
          await _crossChannel.invokeMethod<bool>('isSupported');
      if (supported != true) {
        throw StateError('Cross-platform Bluetooth handoff is not available.');
      }

      sub = _crossEvents.receiveBroadcastStream().listen((event) {
        if (completer.isCompleted) return;
        final raw = event?.toString() ?? '';
        if (raw.startsWith('error:')) {
          // Soft BLE errors — keep waiting; never show raw advertise codes.
          final msg = raw.substring(6);
          if (msg.toLowerCase().contains('advertise failed')) return;
          if (msg.toLowerCase().contains('permission') ||
              msg.toLowerCase().contains('turn on bluetooth') ||
              msg.toLowerCase().contains('unavailable')) {
            onStatus?.call(msg);
          }
          return;
        }
        if (!raw.startsWith('peer:')) return;
        final payload = raw.substring(5);
        if (payload.isEmpty || _tokensMatch(payload, token)) {
          completer.complete(
            'xplat-${(payload.isEmpty ? token : payload).hashCode.toRadixString(16)}',
          );
        }
      }, onError: (e) {
        if (!completer.isCompleted) completer.completeError(e);
      });

      await _crossChannel.invokeMethod('start', {'sessionToken': token});

      timer = Timer(timeout, () {
        if (!completer.isCompleted) {
          completer.completeError(
            TimeoutException(
              'No Android–iPhone handoff detected. Hold phones almost touching and retry.',
            ),
          );
        }
      });

      return await completer.future;
    } finally {
      timer?.cancel();
      await sub?.cancel();
      await _stopCrossOnly();
    }
  }

  /// iPhone↔iPhone close-range handoff via native Nearby Interaction.
  static Future<String> _waitAsIosProximity(
    String token,
    Duration timeout,
    void Function(String status)? onStatus,
  ) async {
    final completer = Completer<String>();
    StreamSubscription? sub;
    Timer? timer;

    try {
      final supported = await _iosChannel.invokeMethod<bool>('isSupported');
      if (supported != true) {
        throw StateError(
          'iPhone-to-iPhone handoff needs iPhone 11 or newer (UWB).',
        );
      }

      sub = _iosEvents.receiveBroadcastStream().listen((event) {
        if (completer.isCompleted) return;
        final raw = event?.toString() ?? '';
        if (raw.startsWith('error:')) {
          completer.completeError(StateError(raw.substring(6)));
          return;
        }
        if (!raw.startsWith('peer:')) return;
        final payload = raw.substring(5);
        if (payload.isEmpty || _tokensMatch(payload, token)) {
          completer.complete(
            'ios-${(payload.isEmpty ? token : payload).hashCode.toRadixString(16)}',
          );
        }
      }, onError: (e) {
        if (!completer.isCompleted) completer.completeError(e);
      });

      await _iosChannel.invokeMethod('start', {'sessionToken': token});

      timer = Timer(timeout, () {
        if (!completer.isCompleted) {
          completer.completeError(
            TimeoutException(
              'No nearby iPhone detected. Hold phones almost touching and retry.',
            ),
          );
        }
      });

      return await completer.future;
    } finally {
      timer?.cancel();
      await sub?.cancel();
      try {
        await _iosChannel.invokeMethod('stop');
      } catch (_) {}
    }
  }

  /// Emulator: stay in HCE until SELECT from the peer reader, but keep HCE
  /// active afterward so the reader can finish APDUs and confirm.
  static Future<String> _waitAsEmulator(
    String token,
    Duration timeout,
    void Function(String status)? onStatus,
  ) async {
    final completer = Completer<String>();
    StreamSubscription? sub;
    Timer? timer;

    try {
      await _channel.invokeMethod('stopReader');
      await _channel.invokeMethod('startEmulation', {'payload': token});
      _hceHeld = true;

      sub = _events.receiveBroadcastStream().listen((event) {
        if (completer.isCompleted) return;
        if (event == 'tapped') {
          // Do NOT stop HCE here — reader still needs the link.
          completer.complete('hce-$token');
        }
      }, onError: (e) {
        if (!completer.isCompleted) {
          completer.completeError(e);
        }
      });

      timer = Timer(timeout, () {
        if (!completer.isCompleted) {
          completer.completeError(
            TimeoutException(
              'No NFC tap detected. Keep phones almost touching and retry.',
            ),
          );
        }
      });

      return await completer.future;
    } finally {
      timer?.cancel();
      await sub?.cancel();
      // Leave HCE running on success; stop() clears it after backend confirm.
      if (_stopRequested || !_hceHeld) {
        try {
          await _channel.invokeMethod('stopEmulation');
        } catch (_) {}
        _hceHeld = false;
      }
    }
  }

  /// Reader: continuous native reader mode until WWNGO peer AID is selected.
  static Future<String> _waitAsReader(
    String token,
    Duration timeout,
    void Function(String status)? onStatus,
  ) async {
    final completer = Completer<String>();
    StreamSubscription? sub;
    Timer? timer;

    try {
      if (Platform.isAndroid) {
        await _channel.invokeMethod('stopEmulation');
        final ok = await _channel.invokeMethod<bool>('startReader');
        if (ok != true) {
          throw StateError(
            'NFC reader could not start. Enable NFC and try again.',
          );
        }

        sub = _events.receiveBroadcastStream().listen((event) {
          if (completer.isCompleted) return;
          final raw = event?.toString() ?? '';
          if (!raw.startsWith('peer:')) return;
          final payload = raw.substring(5);
          if (payload.isEmpty || _tokensMatch(payload, token)) {
            completer.complete(
              'rd-${(payload.isEmpty ? token : payload).hashCode.toRadixString(16)}',
            );
          }
        }, onError: (e) {
          if (!completer.isCompleted) completer.completeError(e);
        });
      } else {
        await NfcManager.instance.startSession(
          pollingOptions: {NfcPollingOption.iso14443},
          onDiscovered: (tag) async {
            if (completer.isCompleted) return;
            completer.complete('ios-${token.hashCode.toRadixString(16)}');
            try {
              await NfcManager.instance.stopSession();
            } catch (_) {}
          },
          alertMessageIos: 'Hold near the other phone',
          invalidateAfterFirstReadIos: false,
        );
      }

      timer = Timer(timeout, () {
        if (!completer.isCompleted) {
          completer.completeError(
            TimeoutException(
              'No NFC tap detected. Keep phones almost touching and retry.',
            ),
          );
        }
      });

      return await completer.future;
    } finally {
      timer?.cancel();
      await sub?.cancel();
      try {
        if (Platform.isAndroid) {
          await _channel.invokeMethod('stopReader');
        } else {
          await NfcManager.instance.stopSession();
        }
      } catch (_) {}
    }
  }

  static String _normalizeToken(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return '';
    return t.startsWith('wwngo:') ? t : 'wwngo:$t';
  }

  static bool _tokensMatch(String payload, String expected) {
    final a = _normalizeToken(payload);
    final b = _normalizeToken(expected);
    if (a.isEmpty || b.isEmpty) return false;
    final aParts = a.split(':');
    final bParts = b.split(':');
    if (aParts.length >= 3 && bParts.length >= 3) {
      return aParts[0] == bParts[0] &&
          aParts[1] == bParts[1] &&
          aParts[2] == bParts[2];
    }
    return a == b || a.contains(b) || b.contains(a);
  }

  static Future<void> _stopCrossOnly() async {
    try {
      if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
        await _crossChannel.invokeMethod('stop');
      }
    } catch (_) {}
  }

  static Future<void> stop() async {
    _stopRequested = true;
    _hceHeld = false;
    try {
      if (!kIsWeb && Platform.isAndroid) {
        await _channel.invokeMethod('stopEmulation');
        await _channel.invokeMethod('stopReader');
      }
    } catch (_) {}
    try {
      if (!kIsWeb && Platform.isIOS) {
        await _iosChannel.invokeMethod('stop');
      }
    } catch (_) {}
    await _stopCrossOnly();
    try {
      await NfcManager.instance.stopSession();
    } catch (_) {}
  }
}
