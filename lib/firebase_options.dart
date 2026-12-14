import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// Firebase client config for project `wwngo-21cc7`.
/// Must match `android/app/google-services.json` and
/// `ios/Runner/GoogleService-Info.plist`.
class DefaultFirebaseOptions {
  static bool get isConfigured {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      return _iosApiKey.isNotEmpty &&
          _iosAppId.isNotEmpty &&
          _messagingSenderId.isNotEmpty;
    }
    return _androidApiKey.isNotEmpty &&
        _androidAppId.isNotEmpty &&
        _messagingSenderId.isNotEmpty;
  }

  static const String _messagingSenderId = '166422952774';
  static const String projectId = 'wwngo-21cc7';
  static const String _storageBucket = 'wwngo-21cc7.firebasestorage.app';

  // From android/app/google-services.json
  static const String _androidApiKey =
      'AIzaSyB4vUIk8b3rJGuTetkRtmhzyoAiExak6bs';
  static const String _androidAppId =
      '1:166422952774:android:390a93467eff075925c347';

  // From ios/Runner/GoogleService-Info.plist
  static const String _iosApiKey = 'AIzaSyDVsA0JDKLTUhZgWd9J0aeCmVJMClGuDUc';
  static const String _iosAppId =
      '1:166422952774:ios:c4e81bae3aa1c8ea25c347';

  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      throw UnsupportedError('Firebase is not configured for web.');
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        return ios;
      default:
        throw UnsupportedError(
          'Firebase push is only configured for Android and iOS.',
        );
    }
  }

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: _androidApiKey,
    appId: _androidAppId,
    messagingSenderId: _messagingSenderId,
    projectId: projectId,
    storageBucket: _storageBucket,
  );

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: _iosApiKey,
    appId: _iosAppId,
    messagingSenderId: _messagingSenderId,
    projectId: projectId,
    iosBundleId: 'com.wwngo.app',
    storageBucket: _storageBucket,
  );
}
