import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/config/demo_mode.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/app_floating_bottom_nav.dart';
import '../../core/widgets/app_svg_icon.dart';
import '../../data/models/wallet_role.dart';
import '../../providers/auth_provider.dart';
import '../../providers/chat_realtime_provider.dart';
import '../../providers/currency_provider.dart';
import '../../providers/notification_realtime_provider.dart';
import '../../l10n/app_localizations.dart';

class TravelerShell extends StatefulWidget {
  const TravelerShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  State<TravelerShell> createState() => _TravelerShellState();
}

class _TravelerShellState extends State<TravelerShell>
    with WidgetsBindingObserver {
  Timer? _fallbackPollTimer;
  VoidCallback? _realtimeListener;
  NotificationRealtimeProvider? _realtimeProvider;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _applyTravelerCurrencyDisplay();
      _startRealtime();
      _refreshUnread();
    });
    _fallbackPollTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (!mounted) return;
      final realtime = context.read<NotificationRealtimeProvider>();
      if (!realtime.isConnected) _refreshUnread();
    });
  }

  @override
  void dispose() {
    _fallbackPollTimer?.cancel();
    final realtime = _realtimeProvider;
    if (_realtimeListener != null && realtime != null) {
      realtime.removeListener(_realtimeListener!);
    }
    realtime?.stop();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _applyTravelerCurrencyDisplay();
      _startRealtime();
      _refreshUnread();
    }
  }

  void _applyTravelerCurrencyDisplay() {
    final countryCode = context.read<AuthProvider>().user?.countryCode;
    unawaited(
      context.read<CurrencyProvider>().applyTravelerCountryDisplay(countryCode),
    );
  }

  void _startRealtime() {
    final auth = context.read<AuthProvider>();
    final demoMode = context.read<DemoModeProvider>();
    final realtime = context.read<NotificationRealtimeProvider>();
    _realtimeProvider = realtime;

    if (_realtimeListener == null) {
      _realtimeListener = () {
        if (mounted) setState(() {});
      };
      realtime.addListener(_realtimeListener!);
    }

    realtime.start(
      role: WalletRole.traveler,
      authRepository: auth.repository,
      demoMode: demoMode,
    );
    context.read<ChatRealtimeProvider>().start(
          getAccessToken: auth.repository.tokenStorage.getAccessToken,
          userId: auth.repository.currentUser?.id,
          demoMode: demoMode.enabled,
        );
  }

  Future<void> _refreshUnread() async {
    final demoMode = context.read<DemoModeProvider>();
    final auth = context.read<AuthProvider>();
    final realtime =
        _realtimeProvider ?? context.read<NotificationRealtimeProvider>();
    await realtime.refreshUnread(
      role: WalletRole.traveler,
      authRepository: auth.repository,
      demoMode: demoMode,
    );
    await realtime.refreshChatUnread(
      authRepository: auth.repository,
      demoMode: demoMode,
      threadType: WalletRole.traveler.chatInboxThreadType,
    );
  }

  int get _unreadAlerts =>
      context.watch<NotificationRealtimeProvider>().unreadCount;

  int get _unreadChats =>
      context.watch<NotificationRealtimeProvider>().chatUnreadCount;

  void _goBranch(int index) {
    widget.navigationShell.goBranch(
      index,
      // Stay on current page when re-tapping the active tab.
      // When switching tabs, keep the branch state so My Trips opens instantly.
      initialLocation: index == widget.navigationShell.currentIndex,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      extendBody: true,
      backgroundColor: AppColors.background,
      body: AppFloatingBottomNav.paddedBody(child: widget.navigationShell),
      bottomNavigationBar: AppFloatingBottomNav(
        currentIndex: widget.navigationShell.currentIndex,
        items: [
          AppFloatingBottomNavItem(
            iconAsset: AppIcons.home,
            label: l10n.home,
            onTap: () => _goBranch(0),
          ),
          AppFloatingBottomNavItem(
            iconAsset: AppIcons.trips,
            label: l10n.trip,
            onTap: () => _goBranch(1),
          ),
          AppFloatingBottomNavItem(
            icon: Icons.notifications_outlined,
            label: l10n.alert,
            badge: _unreadAlerts,
            onTap: () => _goBranch(2),
          ),
          AppFloatingBottomNavItem(
            iconAsset: AppIcons.chat,
            label: l10n.chat,
            badge: _unreadChats,
            onTap: () => _goBranch(3),
          ),
          AppFloatingBottomNavItem(
            iconAsset: AppIcons.profile,
            label: l10n.profile,
            onTap: () => _goBranch(4),
          ),
        ],
      ),
    );
  }
}
