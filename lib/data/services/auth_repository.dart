import '../../core/api/api_client.dart';
import '../../core/api/api_exception.dart';
import '../../core/auth/selected_role.dart';
import '../../core/config/demo_mode.dart';
import '../../core/platform/biometric_prefs.dart';
import '../models/auth_user.dart';
import '../models/otp_channel.dart';
import '../models/password_login_result.dart';
import '../static_data.dart';
import 'demo_auth_service.dart';
import 'delivery_repository.dart';
import 'token_storage.dart';

class AuthRepository {
  AuthRepository({
    TokenStorage? tokenStorage,
    DemoModeProvider? demoMode,
  })  : _tokenStorage = tokenStorage ?? TokenStorage(),
        _demoMode = demoMode {
    _apiClient = ApiClient(
      getAccessToken: _tokenStorage.getAccessToken,
      refreshTokens: refreshSession,
    );
  }

  final TokenStorage _tokenStorage;
  final DemoModeProvider? _demoMode;
  late final ApiClient _apiClient;

  AuthUser? _currentUser;
  AuthUser? get currentUser => _currentUser;

  /// Shared HTTP client for feature repositories (KYC, etc.).
  ApiClient get apiClient => _apiClient;

  TokenStorage get tokenStorage => _tokenStorage;

  bool get _isDemoMode => _demoMode?.enabled ?? false;

  /// Keep role when a subsequent `/auth/*` payload omits it.
  AuthUser _preserveLocalUserFields(AuthUser user) {
    var next = user;
    if (!next.hasRole && _currentUser != null && _currentUser!.hasRole) {
      next = next.copyWith(role: _currentUser!.role);
    }
    return next;
  }

  Future<void> init() async {
    _currentUser = await _tokenStorage.getUser();
    // Warm token cache from disk so authenticated calls (KYC, etc.) work.
    await Future.wait([
      _tokenStorage.getAccessToken(),
      _tokenStorage.getRefreshToken(),
    ]);

    final access = await _tokenStorage.getAccessToken();
    final refreshToken = await _tokenStorage.getRefreshToken();
    final isDemoToken = access == DemoAuthService.accessTokenForDetect ||
        refreshToken == DemoAuthService.refreshTokenForDetect;

    // Real API session left demo_mode_enabled=true in prefs → fake local
    // deliveries with no Alerts/email. Force API mode when tokens are real.
    if (_isDemoMode && !isDemoToken && refreshToken != null && refreshToken.isNotEmpty) {
      await _demoMode?.setEnabled(false);
    }

    if (_isDemoMode) return;

    // Explicit logout + biometric: require Face ID / Fingerprint before restore.
    // Do NOT treat a missing access token alone as soft-lock (common after OS kill).
    final softLocked = await BiometricPrefs.isSessionSoftLocked();
    if (softLocked && await BiometricPrefs.isLoginEnabled()) {
      _currentUser = null;
      return;
    }

    if (refreshToken == null || refreshToken.isEmpty) {
      if (access == null || access.isEmpty) {
        _currentUser = null;
      }
      return;
    }

    try {
      await refreshSession();
      await BiometricPrefs.setSessionSoftLocked(false);
    } on ApiException catch (e) {
      final invalid = e.statusCode == 401 ||
          e.code == 'INVALID_REFRESH_TOKEN' ||
          e.code == 'UNAUTHORIZED';
      if (invalid) {
        await _tokenStorage.clear();
        _currentUser = null;
        await BiometricPrefs.setSessionSoftLocked(false);
        return;
      }
      // Network / server blip: keep cached user so closing the app does not
      // force a full login. API calls will retry refresh later.
      _currentUser ??= await _tokenStorage.getUser();
    } catch (_) {
      _currentUser ??= await _tokenStorage.getUser();
    }
  }

  /// Ensures a usable access token exists (refreshes when needed).
  Future<bool> ensureAuthenticated() async {
    if (_isDemoMode) return _currentUser != null;

    final access = await _tokenStorage.getAccessToken();
    if (access != null && access.isNotEmpty) return true;

    try {
      return await refreshSession();
    } on ApiException {
      return false;
    }
  }

  Future<AuthUser> signInAsDemo() async {
    _currentUser = await DemoAuthService.signInAsDemo(_tokenStorage);
    return _currentUser!;
  }

  Future<AuthUser> register({
    required String name,
    required String email,
    required String phone,
    required String dialCode,
    required String phoneNumber,
    required String password,
    required String countryCode,
    required bool acceptedTerms,
  }) async {
    if (_isDemoMode) {
      _currentUser = await DemoAuthService.register(
        storage: _tokenStorage,
        name: name,
        email: email,
        phone: phone,
        countryCode: countryCode,
      );
      return _currentUser!;
    }

    final data = await _apiClient.post(
      '/auth/register',
      body: {
        'name': name,
        'email': email,
        'dialCode': dialCode,
        'phoneNumber': phoneNumber,
        'phone': phone,
        'password': password,
        'countryCode': countryCode,
        'acceptedTerms': acceptedTerms,
      },
    );

    return _persistAuthResponse(data);
  }

  Future<PasswordLoginResult> login({
    required String email,
    required String password,
  }) async {
    if (_isDemoMode) {
      _currentUser = await DemoAuthService.login(
        storage: _tokenStorage,
        email: email,
        password: password,
      );
      return PasswordLoginResult.authenticated(_currentUser!);
    }

    final data = await _apiClient.post(
      '/auth/login',
      body: {
        'email': email.trim(),
        'password': password.replaceAll(RegExp(r'[\r\n]'), '').trim(),
      },
    );

    if (data['requiresLoginOtp'] == true) {
      return PasswordLoginResult.needsOtp(
        email: (data['email'] as String?)?.trim().isNotEmpty == true
            ? (data['email'] as String).trim()
            : email.trim(),
      );
    }

    final user = await _persistAuthResponse(data);
    return PasswordLoginResult.authenticated(user);
  }

  /// Always hits the real backend so Gmail SMTP runs (same as signup / forgot-password).
  /// Demo mode must not short-circuit this — local OTP never sends email.
  Future<void> sendPasswordLoginOtp({
    required String email,
    required String password,
  }) async {
    await _apiClient.post(
      '/auth/login/password-otp/send',
      body: {
        'email': email.trim(),
        'password': password.replaceAll(RegExp(r'[\r\n]'), '').trim(),
      },
    );
  }

  /// Completes login only after the emailed OTP is verified on the server.
  Future<AuthUser> completePasswordLoginOtp({
    required String email,
    required String password,
    required String code,
  }) async {
    final data = await _apiClient.post(
      '/auth/login/password-otp/verify',
      body: {
        'email': email.trim(),
        'password': password.replaceAll(RegExp(r'[\r\n]'), '').trim(),
        'code': code.trim(),
      },
    );

    return _persistAuthResponse(data);
  }

  /// Whether the current session must complete the weekly login email OTP.
  /// Fails closed (returns required=true) when the status call fails so biometric
  /// unlock cannot bypass the 7-day gate.
  Future<WeeklyLoginOtpStatus> getWeeklyLoginOtpStatus() async {
    if (_isDemoMode) {
      return const WeeklyLoginOtpStatus(required: false);
    }
    if (_currentUser == null) {
      return const WeeklyLoginOtpStatus(required: true);
    }
    try {
      final data = await _apiClient.get(
        '/auth/login-otp/status',
        authenticated: true,
      );
      final email = (data['email'] as String?)?.trim();
      return WeeklyLoginOtpStatus(
        required: data['required'] == true,
        email: (email != null && email.isNotEmpty)
            ? email
            : _currentUser?.email,
      );
    } catch (_) {
      return WeeklyLoginOtpStatus(
        required: true,
        email: _currentUser?.email,
      );
    }
  }

  /// Convenience: true when weekly email OTP is required for this session.
  Future<bool> isWeeklyLoginOtpRequired() async {
    final status = await getWeeklyLoginOtpStatus();
    return status.required;
  }

  /// Sends weekly login OTP for an already-authenticated session (biometric path).
  Future<void> sendAuthenticatedLoginOtp() async {
    await _apiClient.post(
      '/auth/login-otp/send',
      authenticated: true,
    );
  }

  /// Verifies weekly login OTP for an already-authenticated session.
  Future<AuthUser> verifyAuthenticatedLoginOtp({required String code}) async {
    final data = await _apiClient.post(
      '/auth/login-otp/verify',
      body: {'code': code.trim()},
      authenticated: true,
    );
    final userJson = data['user'] as Map<String, dynamic>?;
    if (userJson != null) {
      var user = AuthUser.fromJson(userJson);
      user = _preserveLocalUserFields(user);
      _currentUser = user;
      await _tokenStorage.saveUser(user);
      return user;
    }
    return _currentUser!;
  }

  Future<AuthUser> _persistAuthResponse(Map<String, dynamic> data) async {
    var user = AuthUser.fromJson(data['user'] as Map<String, dynamic>);
    final accessToken = data['accessToken'] as String;
    final refreshToken = data['refreshToken'] as String;

    // Restore locally cached role if the API user has none yet.
    if (!user.hasRole) {
      final cached = await SelectedRoleStore.loadForUser(
        userId: user.id,
        email: user.email,
      );
      if (cached != null) {
        user = user.copyWith(role: SelectedRoleStore.apiValue(cached));
      }
    } else {
      final parsed = SelectedRoleStore.roleFromUser(user);
      if (parsed != null) {
        await SelectedRoleStore.saveForUser(
          userId: user.id,
          email: user.email,
          role: parsed,
        );
      }
    }

    user = _preserveLocalUserFields(user);
    await _tokenStorage.saveSession(
      accessToken: accessToken,
      refreshToken: refreshToken,
      user: user,
    );
    _currentUser = user;
    await BiometricPrefs.setSessionSoftLocked(false);
    // Real API session — never leave demo mode on (blocks Alerts/email/API lists).
    if (_demoMode?.enabled == true) {
      await _demoMode!.setEnabled(false);
    }
    return user;
  }

  Future<bool> refreshSession() async {
    if (_isDemoMode) {
      return DemoAuthService.refreshSession(
        storage: _tokenStorage,
        currentUser: _currentUser,
      );
    }

    final refreshToken = await _tokenStorage.getRefreshToken();
    if (refreshToken == null) return false;

    final data = await _apiClient.post(
      '/auth/refresh',
      body: {'refreshToken': refreshToken},
    );

    await _persistAuthResponse(data);
    return true;
  }

  Future<void> logout({bool forceFull = false}) async {
    final biometricEnabled =
        !forceFull && await BiometricPrefs.isLoginEnabled();

    if (_isDemoMode) {
      if (biometricEnabled) {
        await _tokenStorage.lockForBiometric();
        await BiometricPrefs.setSessionSoftLocked(true);
        _currentUser = null;
        DeliveryRepository.clearSessionCreated();
        return;
      }
      await DemoAuthService.logout(_tokenStorage);
      await BiometricPrefs.setSessionSoftLocked(false);
      _currentUser = null;
      DeliveryRepository.clearSessionCreated();
      return;
    }

    // Soft lock: keep refresh token so biometric unlock can restore the session.
    if (biometricEnabled) {
      await _tokenStorage.lockForBiometric();
      await BiometricPrefs.setSessionSoftLocked(true);
      _currentUser = null;
      DeliveryRepository.clearSessionCreated();
      return;
    }

    final refreshToken = await _tokenStorage.getRefreshToken();
    await _tokenStorage.clear();
    await BiometricPrefs.setSessionSoftLocked(false);
    _currentUser = null;
    DeliveryRepository.clearSessionCreated();

    if (refreshToken == null) return;

    try {
      await _apiClient
          .post(
            '/auth/logout',
            body: {'refreshToken': refreshToken},
          )
          .timeout(const Duration(seconds: 4));
    } catch (_) {
      // Local session is already cleared; server revoke is best-effort.
    }
  }

  /// Whether a biometric unlock can restore a prior session.
  Future<bool> canUnlockWithBiometric() async {
    if (!await BiometricPrefs.isLoginEnabled()) return false;
    final refresh = await _tokenStorage.getRefreshToken();
    return refresh != null && refresh.isNotEmpty;
  }

  Future<AuthUser> fetchProfile() async {
    if (_isDemoMode) {
      _currentUser ??= StaticData.demoAuthUser;
      return _currentUser!;
    }

    final data = await _apiClient.get('/auth/me', authenticated: true);
    final user = _preserveLocalUserFields(
      AuthUser.fromJson(data['user'] as Map<String, dynamic>),
    );
    _currentUser = user;
    try {
      await _tokenStorage.saveUser(user);
    } catch (_) {}
    return user;
  }

  Future<AuthUser> updateProfile({
    required String name,
    required String email,
    required String phone,
    required String dialCode,
    required String phoneNumber,
    required String countryCode,
  }) async {
    final user = _currentUser;
    if (user == null) {
      throw const ApiException(message: 'Not signed in', code: 'UNAUTHORIZED');
    }

    if (_isDemoMode) {
      await DemoAuthService.simulateNetworkDelay();
      final updated = user.copyWith(
        name: name.trim(),
        email: email.trim(),
        phone: phone.trim(),
        dialCode: dialCode,
        phoneNumber: phoneNumber,
        countryCode: countryCode,
      );
      _currentUser = updated;
      try {
        await _tokenStorage.saveUser(updated);
      } catch (_) {}
      return updated;
    }

    final data = await _apiClient.patch(
      '/auth/profile',
      authenticated: true,
      body: {
        'name': name.trim(),
        'email': email.trim(),
        'dialCode': dialCode,
        'phoneNumber': phoneNumber,
        'phone': phone.trim(),
        'countryCode': countryCode,
      },
    );

    final updated = _preserveLocalUserFields(
      AuthUser.fromJson(data['user'] as Map<String, dynamic>),
    );
    _currentUser = updated;
    try {
      await _tokenStorage.saveUser(updated);
    } catch (_) {}
    return updated;
  }

  Future<void> sendPasswordResetOtp({
    required String contact,
    required OtpChannel channel,
  }) async {
    if (_isDemoMode) {
      await DemoAuthService.sendPasswordResetOtp(contact: contact, channel: channel);
      return;
    }

    await _apiClient.post(
      '/auth/forgot-password',
      body: {
        'contact': contact,
        'method': channel.apiMethod,
      },
    );
  }

  Future<String> verifyPasswordResetOtp({
    required String contact,
    required OtpChannel channel,
    required String code,
  }) async {
    if (_isDemoMode) {
      return DemoAuthService.verifyPasswordResetOtp(
        contact: contact,
        channel: channel,
        code: code,
      );
    }

    final data = await _apiClient.post(
      '/auth/verify-otp',
      body: {
        'contact': contact,
        'method': channel.apiMethod,
        'code': code,
      },
    );

    return data['resetToken'] as String;
  }

  Future<void> sendLoginOtp({
    required String contact,
    required OtpChannel channel,
  }) async {
    if (_isDemoMode) {
      await DemoAuthService.sendLoginOtp(contact: contact, channel: channel);
      return;
    }

    await _apiClient.post(
      '/auth/login/otp/send',
      body: {
        'contact': contact,
        'method': channel.apiMethod,
      },
    );
  }

  Future<AuthUser> verifyLoginOtp({
    required String contact,
    required OtpChannel channel,
    required String code,
  }) async {
    if (_isDemoMode) {
      _currentUser = await DemoAuthService.verifyLoginOtp(
        storage: _tokenStorage,
        contact: contact,
        channel: channel,
        code: code,
      );
      return _currentUser!;
    }

    final data = await _apiClient.post(
      '/auth/login/otp/verify',
      body: {
        'contact': contact,
        'method': channel.apiMethod,
        'code': code,
      },
    );

    return _persistAuthResponse(data);
  }

  Future<void> sendCrossVerificationOtp({required OtpChannel channel}) async {
    final user = _currentUser;
    if (user == null) {
      throw const ApiException(message: 'Not signed in', code: 'UNAUTHORIZED');
    }

    if (_isDemoMode) {
      await DemoAuthService.sendCrossVerificationOtp(user: user, channel: channel);
      return;
    }

    if (channel == OtpChannel.email) {
      await _apiClient.post(
        '/auth/verify-email/send',
        authenticated: true,
      );
      return;
    }

    await _apiClient.post(
      '/auth/verify-contact/send',
      authenticated: true,
      body: {'method': channel.apiMethod},
    );
  }

  Future<AuthUser> verifyCrossVerificationOtp({
    required OtpChannel channel,
    required String code,
  }) async {
    final user = _currentUser;
    if (user == null) {
      throw const ApiException(message: 'Not signed in', code: 'UNAUTHORIZED');
    }

    if (_isDemoMode) {
      _currentUser = await DemoAuthService.verifyCrossVerificationOtp(
        storage: _tokenStorage,
        user: user,
        channel: channel,
        code: code,
      );
      return _currentUser!;
    }

    final data = channel == OtpChannel.email
        ? await _apiClient.post(
            '/auth/verify-email/verify',
            authenticated: true,
            body: {'code': code},
          )
        : await _apiClient.post(
            '/auth/verify-contact/verify',
            authenticated: true,
            body: {
              'method': channel.apiMethod,
              'code': code,
            },
          );

    final updated = _preserveLocalUserFields(
      AuthUser.fromJson(data['user'] as Map<String, dynamic>),
    );
    _currentUser = updated;
    await _tokenStorage.saveUser(updated);
    return updated;
  }

  Future<AuthUser> setRole(String role) async {
    final user = _currentUser;
    if (user == null) {
      throw const ApiException(message: 'Not signed in', code: 'UNAUTHORIZED');
    }

    if (_isDemoMode) {
      _currentUser = await DemoAuthService.setRole(
        storage: _tokenStorage,
        user: user,
        role: role,
      );
      return _currentUser!;
    }

    final data = await _apiClient.post(
      '/auth/role',
      authenticated: true,
      body: {'role': role},
    );

    final updated = _preserveLocalUserFields(
      AuthUser.fromJson(data['user'] as Map<String, dynamic>),
    );
    _currentUser = updated;
    try {
      await _tokenStorage.saveUser(updated);
    } catch (_) {
      // In-memory user is enough to continue onboarding on web.
    }
    final parsed = SelectedRoleStore.tryParse(updated.role ?? role);
    if (parsed != null) {
      await SelectedRoleStore.saveForUser(
        userId: updated.id,
        email: updated.email,
        role: parsed,
      );
    }
    return updated;
  }

  Future<void> updateCurrentUser(AuthUser user) async {
    _currentUser = user;
    await _tokenStorage.saveUser(user);
  }

  Future<AuthUser> submitKycForReview() async {
    return _updateKycStatus('submitted');
  }

  Future<AuthUser> approveKyc() async {
    return _updateKycStatus('approved');
  }

  Future<AuthUser> rejectKyc() async {
    return _updateKycStatus('rejected');
  }

  Future<AuthUser> resetKycForRetry() async {
    return _updateKycStatus('pending');
  }

  Future<AuthUser> _updateKycStatus(String kycStatus) async {
    final user = _currentUser;
    if (user == null) {
      throw const ApiException(message: 'Not signed in', code: 'UNAUTHORIZED');
    }

    if (_isDemoMode) {
      await DemoAuthService.simulateNetworkDelay();
    }

    final updated = user.copyWith(
      kycStatus: kycStatus,
      isVerified: kycStatus == 'approved',
    );
    await updateCurrentUser(updated);
    return updated;
  }

  Future<void> resetPassword({
    required String resetToken,
    required String password,
  }) async {
    if (_isDemoMode) {
      await DemoAuthService.resetPassword();
      return;
    }

    await _apiClient.post(
      '/auth/reset-password',
      body: {
        'resetToken': resetToken,
        'password': password,
      },
    );
  }

  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    if (_isDemoMode) {
      await DemoAuthService.changePassword(
        currentPassword: currentPassword,
        newPassword: newPassword,
      );
      return;
    }

    await _apiClient.post(
      '/auth/change-password',
      authenticated: true,
      body: {
        'currentPassword': currentPassword,
        'newPassword': newPassword,
      },
    );
  }

  Future<void> verifyPassword(String password) async {
    if (_isDemoMode) {
      await DemoAuthService.verifyPassword(password);
      return;
    }

    await _apiClient.post(
      '/auth/verify-password',
      authenticated: true,
      body: {'password': password},
    );
  }

  Future<void> registerFcmToken(
    String token, {
    String platform = 'unknown',
    String? preferredLanguage,
  }) async {
    if (_isDemoMode) return;
    await _apiClient.post(
      '/auth/devices/fcm-token',
      authenticated: true,
      body: {
        'token': token,
        'platform': platform,
        if (preferredLanguage != null && preferredLanguage.isNotEmpty)
          'preferredLanguage': preferredLanguage,
      },
    );
  }

  Future<void> updatePreferredLanguage(String preferredLanguage) async {
    if (_isDemoMode) return;
    await _apiClient.patch(
      '/auth/preferred-language',
      authenticated: true,
      body: {'preferredLanguage': preferredLanguage},
    );
  }

  Future<List<Map<String, dynamic>>> getSecurityLogs() async {
    if (_isDemoMode) {
      return StaticData.securityLogs
          .map(
            (l) => {
              'action': l.action,
              'device': l.device,
              'location': l.location,
              'timestamp': l.timestamp.toIso8601String(),
            },
          )
          .toList();
    }
    final data = await _apiClient.get('/auth/security-logs', authenticated: true);
    final list = data['logs'];
    if (list is! List) return const [];
    return list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<AvatarUploadResult> uploadAvatar(
    String filePath, {
    bool applyImmediately = false,
  }) async {
    if (_isDemoMode) {
      return _applyDemoAvatarUpload(applyImmediately: applyImmediately);
    }
    final data = await _apiClient.postMultipart(
      '/auth/profile/avatar',
      fields: {
        if (applyImmediately) 'applyImmediately': 'true',
      },
      files: [MultipartFilePart(field: 'avatar', filePath: filePath)],
      authenticated: true,
    );
    return _applyAvatarResponse(data);
  }

  Future<AvatarUploadResult> uploadAvatarBytes(
    List<int> bytes, {
    String filename = 'avatar.png',
    bool applyImmediately = false,
  }) async {
    if (_isDemoMode) {
      return _applyDemoAvatarUpload(applyImmediately: applyImmediately);
    }
    final data = await _apiClient.postMultipart(
      '/auth/profile/avatar',
      fields: {
        if (applyImmediately) 'applyImmediately': 'true',
      },
      files: [
        MultipartFilePart(
          field: 'avatar',
          bytes: bytes,
          filename: filename,
        ),
      ],
      authenticated: true,
    );
    return _applyAvatarResponse(data);
  }

  Future<AvatarUploadResult> _applyDemoAvatarUpload({
    required bool applyImmediately,
  }) async {
    // Demo mirrors backend: Edit Profile is always pending; signup can go live.
    final goLive =
        applyImmediately && (_currentUser?.avatarUrl ?? '').trim().isEmpty;
    if (_currentUser != null) {
      final updated = goLive
          ? _currentUser!.copyWith(
              clearPendingAvatarUrl: true,
              avatarReviewStatus: 'none',
            )
          : _currentUser!.copyWith(
              pendingAvatarUrl: 'demo-pending',
              avatarReviewStatus: 'pending',
            );
      _currentUser = updated;
      await _tokenStorage.saveUser(updated);
    }
    return AvatarUploadResult(
      pendingApproval: !goLive,
      avatarReviewStatus: goLive ? 'none' : 'pending',
      pendingAvatarUrl: goLive ? null : 'demo-pending',
      avatarUrl: _currentUser?.avatarUrl,
    );
  }

  Future<AvatarUploadResult> _applyAvatarResponse(
    Map<String, dynamic> data,
  ) async {
    final userMap = data['user'] is Map
        ? Map<String, dynamic>.from(data['user'] as Map)
        : null;
    final avatarUrl = _nonEmptyString(data['avatarUrl']) ??
        (userMap != null ? _nonEmptyString(userMap['avatarUrl']) : null);
    final pendingAvatarUrl = _nonEmptyString(data['pendingAvatarUrl']) ??
        (userMap != null ? _nonEmptyString(userMap['pendingAvatarUrl']) : null);
    final avatarReviewStatus = _nonEmptyString(data['avatarReviewStatus']) ??
        (userMap != null
            ? _nonEmptyString(userMap['avatarReviewStatus'])
            : null);
    final pendingApproval = data['pendingApproval'] == true ||
        (avatarReviewStatus?.toLowerCase() == 'pending') ||
        (pendingAvatarUrl != null && pendingAvatarUrl.isNotEmpty);

    if (_currentUser != null) {
      final updated = _currentUser!.copyWith(
        avatarUrl: avatarUrl ?? _currentUser!.avatarUrl,
        pendingAvatarUrl: pendingAvatarUrl,
        clearPendingAvatarUrl: !pendingApproval,
        avatarReviewStatus: avatarReviewStatus ??
            (pendingApproval ? 'pending' : _currentUser!.avatarReviewStatus),
      );
      _currentUser = updated;
      await _tokenStorage.saveUser(updated);
    }

    return AvatarUploadResult(
      avatarUrl: avatarUrl ?? _currentUser?.avatarUrl,
      pendingAvatarUrl: pendingAvatarUrl,
      avatarReviewStatus: avatarReviewStatus ??
          (pendingApproval ? 'pending' : _currentUser?.avatarReviewStatus),
      pendingApproval: pendingApproval,
    );
  }

  static String? _nonEmptyString(Object? value) {
    final text = value?.toString().trim();
    if (text == null || text.isEmpty) return null;
    return text;
  }

  Future<void> deleteAvatar() async {
    if (_isDemoMode) {
      if (_currentUser != null) {
        final updated = _currentUser!.copyWith(
          clearAvatarUrl: true,
          clearPendingAvatarUrl: true,
          avatarReviewStatus: 'none',
        );
        _currentUser = updated;
        await _tokenStorage.saveUser(updated);
      }
      return;
    }

    await _apiClient.delete('/auth/profile/avatar', authenticated: true);
    if (_currentUser == null) return;

    final updated = _currentUser!.copyWith(
      clearAvatarUrl: true,
      clearPendingAvatarUrl: true,
      avatarReviewStatus: 'none',
    );
    _currentUser = updated;
    await _tokenStorage.saveUser(updated);
  }

  /// Permanently deletes the signed-in account on the backend, then clears
  /// local tokens and session. Does not deactivate or suspend.
  Future<void> deleteAccount() async {
    final user = _currentUser;
    if (user == null) {
      throw const ApiException(
        message: 'Not signed in',
        code: 'UNAUTHORIZED',
      );
    }

    if (_isDemoMode) {
      await SelectedRoleStore.clearForUser(
        userId: user.id,
        email: user.email,
      );
      await logout(forceFull: true);
      return;
    }

    try {
      await _apiClient.delete('/auth/me', authenticated: true);
    } on ApiException catch (e) {
      if (e.statusCode == 404 || e.code == 'NOT_FOUND') {
        throw const ApiException(
          message:
              'Account deletion is not available on the server yet. Your account was not deleted.',
          code: 'NOT_FOUND',
          statusCode: 404,
        );
      }
      rethrow;
    }
    await SelectedRoleStore.clearForUser(
      userId: user.id,
      email: user.email,
    );
    await logout(forceFull: true);
  }
}

/// Result of `POST /auth/profile/avatar`.
class AvatarUploadResult {
  const AvatarUploadResult({
    this.avatarUrl,
    this.pendingAvatarUrl,
    this.avatarReviewStatus,
    required this.pendingApproval,
  });

  /// Live (approved) avatar URL after the upload.
  final String? avatarUrl;

  /// Pending URL when Admin review is required.
  final String? pendingAvatarUrl;

  /// none | pending | approved | rejected
  final String? avatarReviewStatus;

  /// True when the upload did not replace the live avatar yet.
  final bool pendingApproval;
}
