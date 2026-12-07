import 'package:flutter/material.dart';
import 'dart:async';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../core/auth/selected_role.dart';
import '../../core/config/demo_mode.dart';
import '../../core/theme/app_typography.dart';
import '../../core/theme/app_colors.dart';
import '../../core/layout/responsive.dart';
import '../../core/widgets/app_badge.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_floating_bottom_nav.dart';
import '../../core/widgets/app_svg_icon.dart';
import '../../core/widgets/screen_body.dart';
import '../../core/widgets/stacked_route_endpoints.dart';
import '../../core/widgets/wallet_card.dart';
import '../../data/delivery_status_mapper.dart';
import '../../data/models/created_delivery.dart';
import '../../data/models/wallet_role.dart';
import '../../data/platform_fees.dart';
import '../../core/auth/auth_verification_guard.dart';
import '../../core/auth/kyc_verification_guard.dart';
import '../../core/auth/post_auth_navigation.dart';
import '../../providers/auth_provider.dart';
import '../../providers/chat_realtime_provider.dart';
import '../../providers/currency_provider.dart';
import '../../providers/notification_realtime_provider.dart';
import '../../providers/sender_deliveries_provider.dart';
import '../../providers/wallet_provider.dart';
import '../../l10n/app_localizations.dart';
import '../sender/sender_delivery_status.dart';

class MainShell extends StatefulWidget {
  const MainShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Sender shell: restore preferred currency (clear traveler €/$ override).
      unawaited(context.read<CurrencyProvider>().clearTravelerCountryDisplay());
      _ensureSenderChatRealtime();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      _ensureSenderChatRealtime();
    }
  }

  /// Keep the sender socket alive for every shell tab (not only Home).
  /// Traveler/receiver already do this from their shells; without it, traveler
  /// → sender messages only show after a manual refresh.
  void _ensureSenderChatRealtime() {
    final auth = context.read<AuthProvider>();
    final demoMode = context.read<DemoModeProvider>();
    context.read<ChatRealtimeProvider>().start(
          getAccessToken: auth.repository.tokenStorage.getAccessToken,
          userId: auth.repository.currentUser?.id,
          demoMode: demoMode.enabled,
        );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final unreadChats =
        context.watch<NotificationRealtimeProvider>().chatUnreadCount;
    final unreadAlerts =
        context.watch<NotificationRealtimeProvider>().unreadCount;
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
            onTap: () =>
                widget.navigationShell.goBranch(0, initialLocation: true),
          ),
          AppFloatingBottomNavItem(
            iconAsset: AppIcons.track,
            label: l10n.track,
            onTap: () =>
                widget.navigationShell.goBranch(1, initialLocation: true),
          ),
          AppFloatingBottomNavItem(
            iconAsset: AppIcons.notification,
            label: l10n.alert,
            badge: unreadAlerts,
            onTap: () =>
                widget.navigationShell.goBranch(2, initialLocation: true),
          ),
          AppFloatingBottomNavItem(
            iconAsset: AppIcons.chat,
            label: l10n.chat,
            badge: unreadChats,
            onTap: () =>
                widget.navigationShell.goBranch(3, initialLocation: true),
          ),
          AppFloatingBottomNavItem(
            iconAsset: AppIcons.profile,
            label: l10n.profile,
            onTap: () =>
                widget.navigationShell.goBranch(4, initialLocation: true),
          ),
        ],
      ),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  String? _lastMatchedLocation;
  Timer? _notificationPollTimer;
  VoidCallback? _realtimeListener;
  NotificationRealtimeProvider? _realtimeProvider;
  int _lastDeliveryUpdateTick = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (!PostAuthNavigation.ensureMarketplaceAccessAllowed(context)) return;
      await context.read<AuthProvider>().refreshUser();
      if (!mounted) return;
      if (!PostAuthNavigation.ensureMarketplaceAccessAllowed(context)) return;
      _startNotificationRealtime();
      _attachRealtimeListener();
      _loadUnreadNotifications();
      _loadActiveDeliveries(silent: false);
    });
    _notificationPollTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (!mounted) return;
      _loadUnreadNotifications();
      _loadActiveDeliveries(silent: true);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final location = GoRouterState.of(context).matchedLocation;
    if (location == '/home' && _lastMatchedLocation != '/home') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _loadActiveDeliveries(
            silent: context.read<SenderDeliveriesProvider>().activeDeliveries.isNotEmpty,
          );
          _loadUnreadNotifications();
        }
      });
    }
    _lastMatchedLocation = location;
  }

  @override
  void dispose() {
    _notificationPollTimer?.cancel();
    if (_realtimeListener != null) {
      _realtimeProvider?.removeListener(_realtimeListener!);
    }
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _loadActiveDeliveries(silent: true);
      _startNotificationRealtime();
      _attachRealtimeListener();
      _loadUnreadNotifications();
      context.read<WalletProvider>().refresh(
            WalletRole.sender,
            silent: true,
            includeFullHistory: true,
          );
    }
  }

  void _startNotificationRealtime() {
    final auth = context.read<AuthProvider>();
    final demoMode = context.read<DemoModeProvider>();
    context.read<NotificationRealtimeProvider>().start(
          role: WalletRole.sender,
          authRepository: auth.repository,
          demoMode: demoMode,
        );
    context.read<ChatRealtimeProvider>().start(
          getAccessToken: auth.repository.tokenStorage.getAccessToken,
          userId: auth.repository.currentUser?.id,
          demoMode: demoMode.enabled,
        );
  }

  void _attachRealtimeListener() {
    final realtime = context.read<NotificationRealtimeProvider>();
    if (_realtimeProvider == realtime && _realtimeListener != null) {
      // Do not sync tick forward here — that would drop in-flight create bumps.
      return;
    }
    if (_realtimeListener != null) {
      _realtimeProvider?.removeListener(_realtimeListener!);
    }
    _realtimeProvider = realtime;
    _lastDeliveryUpdateTick = realtime.deliveryUpdateTick;
    _realtimeListener = () {
      if (!mounted) return;
      final tick = realtime.deliveryUpdateTick;
      if (tick != _lastDeliveryUpdateTick) {
        _lastDeliveryUpdateTick = tick;
        _loadActiveDeliveries(
          silent: context.read<SenderDeliveriesProvider>().activeDeliveries.isNotEmpty,
        );
      }
    };
    realtime.addListener(_realtimeListener!);
  }

  Future<void> _loadUnreadNotifications() async {
    final auth = context.read<AuthProvider>();
    final demoMode = context.read<DemoModeProvider>();
    final realtime = context.read<NotificationRealtimeProvider>();
    try {
      await realtime.refreshUnread(
            role: WalletRole.sender,
            authRepository: auth.repository,
            demoMode: demoMode,
          );
      await realtime.refreshChatUnread(
            authRepository: auth.repository,
            demoMode: demoMode,
            threadType: WalletRole.sender.chatInboxThreadType,
          );
    } catch (_) {
      // Badge is non-critical; keep last known count.
    }
  }

  Future<void> _loadActiveDeliveries({bool silent = false}) async {
    final auth = context.read<AuthProvider>();
    final demoMode = context.read<DemoModeProvider>();
    await context.read<SenderDeliveriesProvider>().refresh(
          authRepository: auth.repository,
          demoMode: demoMode,
          silent: silent,
        );
  }

  Future<void> _onPullRefresh() async {
    await Future.wait([
      context.read<AuthProvider>().refreshUser(),
      _loadActiveDeliveries(silent: true),
      _loadUnreadNotifications(),
      context.read<WalletProvider>().refresh(WalletRole.sender, silent: true),
    ]);
  }

  Widget _activeDeliveriesSection(BuildContext context) {
    final typo = context.typo;
    final provider = context.watch<SenderDeliveriesProvider>();
    final activeItems = provider.activeDeliveries;
    final activeLoading = provider.loading;
    final activeError = provider.error;
    final matchingTravelerCounts = provider.matchingTravelerCounts;

    if (activeLoading && activeItems.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: AppColors.primary,
            ),
          ),
        ),
      );
    }

    if (activeError != null && activeItems.isEmpty) {
      return AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              activeError,
              style: typo.sm.copyWith(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => _loadActiveDeliveries(),
              child: Text(context.tr('Retry')),
            ),
          ],
        ),
      );
    }

    if (activeItems.isEmpty) {
      return SizedBox(
        width: double.infinity,
        child: AppCard(
          child: Text(
            context.l10n.noActiveDeliveries,
            style: typo.sm.copyWith(color: AppColors.textSecondary),
          ),
        ),
      );
    }

    return Column(
      children: [
        for (var i = 0; i < activeItems.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          _activeDeliveryCard(
            context,
            activeItems[i],
            matchingTravelerCounts,
            provider,
          ),
        ],
      ],
    );
  }

  Widget _activeDeliveryCard(
    BuildContext context,
    CreatedDelivery delivery,
    Map<String, int> matchingTravelerCounts,
    SenderDeliveriesProvider provider,
  ) {
    final typo = context.typo;
    final status = SenderDeliveryStatus.fromDelivery(
      delivery,
      matchingTravelerCount: SenderDeliveryStatus.countFromMap(
        delivery,
        matchingTravelerCounts,
      ),
      travelerRequests: provider.travelerRequestsFor(delivery),
      postedPhase: provider.postedPhaseFor(delivery),
    );
    final requests = provider.travelerRequestsFor(delivery);
    final idLabel =
        delivery.publicId.isNotEmpty ? delivery.publicId : delivery.id;

    Future<void> openDeliveryDetails() async {
      await context.push(
        DeliveryStatusMapper.senderDetailRouteFor(
          delivery,
          travelerRequests: requests,
        ),
      );
      if (mounted) _loadActiveDeliveries(silent: true);
    }

    return GestureDetector(
      onTap: openDeliveryDetails,
      child: AppCard(
        margin: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    idLabel,
                    style: typo.h3.copyWith(fontWeight: FontWeight.w700),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: openDeliveryDetails,
                  child: AppBadge(
                    label: context.tr(status.label),
                    color: status.color,
                    backgroundColor: status.backgroundColor,
                    semiBold: true,
                    wide: true,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            StackedRouteEndpoints(
              from: delivery.exactDisplayFrom,
              to: delivery.exactDisplayTo,
              fallbackRoute: delivery.exactDisplayRoute,
            ),
            if (requests.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                '${context.l10n.requestedPrefix(requests.map((r) => r.travelerName).join(', '))}'
                ' (${requests.length}/${PlatformFees.maxTravelerRequestsPerDelivery})',
                style: typo.sm.copyWith(color: AppColors.textSecondary),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final typo = context.typo;
    final authUser = context.watch<AuthProvider>().user;
    final firstName = (authUser?.firstName.trim().isNotEmpty ?? false)
        ? authUser!.firstName
        : context.l10n.greetingFallbackName;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: ScreenBody(
        onRefresh: _onPullRefresh,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.l10n.heyUser(firstName),
                        style: typo.h1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        context.tr(
                          SelectedRoleStore.homeRatingSubtitle(
                            authUser,
                            WalletRole.sender,
                          ),
                        ),
                        style: typo.sm,
                      ),
                    ],
                  ),
                ),
                WalletCard(role: WalletRole.sender),
              ],
            ),
            const SizedBox(height: 24),
            GestureDetector(
              onTap: () async {
                if (!AuthVerificationGuard.ensureVerifiedForTransaction(context)) return;
                if (!KycVerificationGuard.ensureKycApproved(context)) return;
                await context.push('/delivery-type');
                if (mounted) _loadActiveDeliveries(silent: true);
              },
              child: Container(
              padding: const EdgeInsets.fromLTRB(18, 16, 12, 16),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.border, width: 1.5),
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 8, offset: const Offset(0, 2))],
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      context.l10n.parcelSearchHint,
                      style: typo.searchHint,
                    ),
                  ),
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: AppColors.primary,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    alignment: Alignment.center,
                    child: Text('→', style: typo.body.copyWith(color: Colors.white, fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),
            ),
            const SizedBox(height: 24),
            Text(
              context.l10n.quickActions,
              style: typo.h3.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            _menuLink(
              context,
              iconAsset: AppIcons.parcel,
              title: context.l10n.createDelivery,
              subtitle: context.l10n.createDeliverySubtitle,
              route: '/delivery-type',
              requireVerification: true,
            ),
            _menuLink(
              context,
              iconAsset: AppIcons.postedParcels,
              title: context.l10n.myPostedDeliveries,
              subtitle: context.l10n.myPostedDeliveriesSubtitle,
              route: '/my-posted-parcels',
            ),
            SizedBox(height: context.blockGap),
            Text(
              context.l10n.activeDeliveriesLower,
              style: typo.h3.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            _activeDeliveriesSection(context),
          ],
        ),
      ),
    );
  }


  Widget _menuLink(
    BuildContext context, {
    String? iconAsset,
    IconData? icon,
    required String title,
    required String subtitle,
    required String route,
    int badge = 0,
    bool refreshUnreadOnReturn = false,
    bool requireVerification = false,
  }) {
    final typo = context.typo;
    return _menuLinkBody(
      context,
      typo: typo,
      iconAsset: iconAsset,
      icon: icon,
      title: title,
      subtitle: subtitle,
      route: route,
      badge: badge,
      refreshUnreadOnReturn: refreshUnreadOnReturn,
      requireVerification: requireVerification,
    );
  }

  Widget _menuLinkBody(
    BuildContext context, {
    required AppTypography typo,
    String? iconAsset,
    IconData? icon,
    required String title,
    required String subtitle,
    required String route,
    int badge = 0,
    bool refreshUnreadOnReturn = false,
    bool requireVerification = false,
  }) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppColors.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: AppColors.border),
        ),
        child: InkWell(
          onTap: () async {
            if (requireVerification && !AuthVerificationGuard.ensureVerifiedForTransaction(context)) {
              return;
            }
            if (requireVerification && !KycVerificationGuard.ensureKycApproved(context)) {
              return;
            }
            await context.push(route);
            if (!mounted) return;
            _loadActiveDeliveries(silent: true);
            if (refreshUnreadOnReturn) _loadUnreadNotifications();
          },
          hoverColor: Colors.transparent,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          splashFactory: NoSplash.splashFactory,
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                if (iconAsset != null)
                  AppSvgIcon(asset: iconAsset, size: 28)
                else
                  Icon(icon, size: 28, color: AppColors.textPrimary),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: typo.bodyBold.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(subtitle, style: typo.sm),
                    ],
                  ),
                ),
                if (badge > 0) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppColors.primary,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '$badge',
                      style: typo.caption.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Icon(Icons.chevron_right_rounded, size: 22, color: AppColors.textSecondary),
              ],
            ),
          ),
        ),
      ),
    );
  }

}
