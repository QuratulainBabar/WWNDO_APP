import 'package:flutter/material.dart';
import 'dart:async';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../l10n/app_localizations.dart';

import '../../core/api/api_exception.dart';
import '../../core/config/demo_mode.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/back_header.dart';
import '../../core/widgets/back_link.dart';
import '../../core/layout/responsive.dart';
import '../../core/platform/platform_ui.dart';
import '../../data/models/app_notification.dart';
import '../../data/models/wallet_role.dart';
import '../../data/notification_service.dart';
import '../../data/services/notification_repository.dart';
import '../../providers/auth_provider.dart';
import '../../providers/notification_realtime_provider.dart';

class RoleNotificationsScreen extends StatefulWidget {
  const RoleNotificationsScreen({
    super.key,
    required this.role,
    this.useBackLink = false,
    this.fallbackRoute,
  });

  final WalletRole role;
  final bool useBackLink;
  final String? fallbackRoute;

  @override
  State<RoleNotificationsScreen> createState() =>
      _RoleNotificationsScreenState();
}

class _RoleNotificationsScreenState extends State<RoleNotificationsScreen>
    with WidgetsBindingObserver {
  bool _loading = true;
  bool _markingAll = false;
  bool _clearingAll = false;
  String? _error;
  List<AppNotification> _apiNotifications = const [];
  String? _lastMatchedLocation;
  Timer? _pollTimer;
  VoidCallback? _realtimeListener;
  NotificationRealtimeProvider? _realtimeProvider;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _attachRealtimeListener();
    });
    _pollTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (!mounted) return;
      _load(silent: _apiNotifications.isNotEmpty);
    });
  }

  void _attachRealtimeListener() {
    final realtime = context.read<NotificationRealtimeProvider>();
    _realtimeProvider = realtime;

    _realtimeListener ??= () {
      final incoming = realtime.consumeIncoming();
      if (!mounted || incoming.isEmpty) return;
      setState(() {
        for (final notification in incoming.reversed) {
          _apiNotifications.removeWhere((item) => item.id == notification.id);
          _apiNotifications.insert(0, notification);
        }
        _trimInbox();
      });
    };
    realtime.addListener(_realtimeListener!);
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    if (_realtimeListener != null) {
      _realtimeProvider?.removeListener(_realtimeListener!);
    }
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _load(silent: true);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final location = GoRouterState.of(context).matchedLocation;
    final isAlerts = location.contains('notifications');
    if (isAlerts && _lastMatchedLocation != location) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load(silent: _apiNotifications.isNotEmpty);
      });
    }
    _lastMatchedLocation = location;
  }

  void _trimInbox() {
    final keep = NotificationService.inboxLimit;
    if (_apiNotifications.length > keep) {
      _apiNotifications = _apiNotifications.take(keep).toList();
    }
  }

  NotificationRepository _repo() {
    final auth = context.read<AuthProvider>();
    final demoMode = context.read<DemoModeProvider>();
    return NotificationRepository(
      apiClient: auth.repository.apiClient,
      demoMode: demoMode,
    );
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    try {
      final list = await _repo().list(role: widget.role);
      if (!mounted) return;
      setState(() {
        _apiNotifications = list;
        _trimInbox();
        _loading = false;
        _error = null;
      });
      final auth = context.read<AuthProvider>();
      final demoMode = context.read<DemoModeProvider>();
      unawaited(
        context.read<NotificationRealtimeProvider>().refreshUnread(
              role: widget.role,
              authRepository: auth.repository,
              demoMode: demoMode,
            ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Unable to load notifications.';
      });
    }
  }

  Future<void> _markRead(AppNotification n) async {
    if (!n.unread) return;

    setState(() {
      _apiNotifications = _apiNotifications
          .map((item) => item.id == n.id ? item.markRead() : item)
          .toList();
    });
    final realtime = context.read<NotificationRealtimeProvider>();
    realtime.setUnreadCount((realtime.unreadCount - 1).clamp(0, 999));

    try {
      await _repo().markRead(role: widget.role, id: n.id);
      if (!mounted) return;
      final auth = context.read<AuthProvider>();
      final demoMode = context.read<DemoModeProvider>();
      unawaited(
        realtime.refreshUnread(
          role: widget.role,
          authRepository: auth.repository,
          demoMode: demoMode,
        ),
      );
    } catch (_) {}
  }

  Future<void> _markAllRead() async {
    final unread = _apiNotifications.where((n) => n.unread).toList();
    if (unread.isEmpty || _markingAll || _clearingAll) return;

    setState(() {
      _markingAll = true;
      _apiNotifications =
          _apiNotifications.map((item) => item.markRead()).toList();
    });
    context.read<NotificationRealtimeProvider>().setUnreadCount(0);

    try {
      await _repo().markAllRead(role: widget.role);
    } catch (_) {
      if (mounted) await _load(silent: true);
    } finally {
      if (mounted) setState(() => _markingAll = false);
    }
  }

  Future<void> _clearAll() async {
    if (_apiNotifications.isEmpty || _clearingAll || _markingAll) return;

    setState(() {
      _clearingAll = true;
      _apiNotifications = const [];
    });
    context.read<NotificationRealtimeProvider>().setUnreadCount(0);

    try {
      await _repo().clearAll(role: widget.role);
    } catch (_) {
      if (mounted) await _load(silent: true);
    } finally {
      if (mounted) setState(() => _clearingAll = false);
    }
  }

  int get _unreadCount =>
      _apiNotifications.where((n) => n.unread).length;

  @override
  Widget build(BuildContext context) {
    final typo = context.typo;
    final role = widget.role;
    final backRoute = widget.fallbackRoute ??
        switch (role) {
          WalletRole.receiver => '/receiver-home',
          WalletRole.traveler => '/traveler-home',
          WalletRole.sender => '/home',
        };

    final pagePad = context.pagePadding;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: widget.useBackLink
          ? null
          : BackHeader(title: context.tr('Notifications'), fallbackRoute: backRoute),
      body: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(pagePad.left, pagePad.top, pagePad.right, 0),
          child: RefreshIndicator(
            color: AppColors.primary,
            onRefresh: () => _load(),
            child: CustomScrollView(
              physics: AlwaysScrollableScrollPhysics(
                parent: PlatformUi.scrollPhysics,
              ),
              slivers: [
                SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (widget.useBackLink) ...[
                        BackLink(onTap: () => context.go(backRoute)),
                        const SizedBox(height: 12),
                      ],
                      _InboxHeader(
                        unreadCount: _unreadCount,
                        showTitle: widget.useBackLink,
                        busy: _markingAll || _clearingAll,
                        canMarkAllRead: _unreadCount > 0,
                        canClearAll: _apiNotifications.isNotEmpty,
                        onMarkAllRead: _markAllRead,
                        onClearAll: _clearAll,
                      ),
                      const SizedBox(height: 16),
                    ],
                  ),
                ),
                ..._buildSlivers(context, typo),
                SliverToBoxAdapter(
                  child: SizedBox(height: pagePad.bottom + bottomInset),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildSlivers(BuildContext context, AppTypography typo) {
    if (_loading && _apiNotifications.isEmpty) {
      return [
        const SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: AppColors.primary,
              ),
            ),
          ),
        ),
      ];
    }

    if (_error != null && _apiNotifications.isEmpty) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: _EmptyState(
            icon: Icons.wifi_off_rounded,
            title: 'Couldn’t load alerts',
            subtitle: _error!,
            actionLabel: context.tr('Retry'),
            onAction: () => _load(),
          ),
        ),
      ];
    }

    if (_apiNotifications.isEmpty) {
      return [
        SliverFillEmpty(
          child: _EmptyState(
            icon: Icons.notifications_none_rounded,
            title: context.l10n.youreAllCaughtUp,
            subtitle: context.l10n.alertsEmptySubtitle,
          ),
        ),
      ];
    }

    final unread = _apiNotifications.where((n) => n.unread).toList();
    final read = _apiNotifications.where((n) => !n.unread).toList();

    return [
      if (unread.isNotEmpty) ...[
        SliverToBoxAdapter(
          child: _SectionLabel(
            label: context.l10n.sectionNew,
            count: unread.length,
          ),
        ),
        SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, index) => _NotificationTile(
              notification: unread[index],
              role: widget.role,
              onOpen: () => _markRead(unread[index]),
            ),
            childCount: unread.length,
          ),
        ),
      ],
      if (read.isNotEmpty) ...[
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.only(top: unread.isEmpty ? 0 : 8),
            child: _SectionLabel(label: context.l10n.sectionEarlier),
          ),
        ),
        SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, index) => _NotificationTile(
              notification: read[index],
              role: widget.role,
              onOpen: () => _markRead(read[index]),
            ),
            childCount: read.length,
          ),
        ),
      ],
      const SliverToBoxAdapter(child: SizedBox(height: 24)),
    ];
  }
}

/// Full-viewport empty / error placeholder inside a CustomScrollView.
class SliverFillEmpty extends StatelessWidget {
  const SliverFillEmpty({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SliverFillRemaining(
      hasScrollBody: false,
      child: child,
    );
  }
}

class _InboxHeader extends StatelessWidget {
  const _InboxHeader({
    required this.unreadCount,
    required this.showTitle,
    required this.busy,
    required this.canMarkAllRead,
    required this.canClearAll,
    required this.onMarkAllRead,
    required this.onClearAll,
  });

  final int unreadCount;
  final bool showTitle;
  final bool busy;
  final bool canMarkAllRead;
  final bool canClearAll;
  final VoidCallback onMarkAllRead;
  final VoidCallback onClearAll;

  @override
  Widget build(BuildContext context) {
    final typo = context.typo;
    final l10n = context.l10n;

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppColors.primary.withValues(alpha: 0.10),
            AppColors.kycBackground,
          ],
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.12)),
      ),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(
              Icons.notifications_active_rounded,
              color: AppColors.primary,
              size: 26,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (showTitle)
                  Text(
                    context.tr('Notifications'),
                    style: typo.h2.copyWith(fontWeight: FontWeight.w800),
                  )
                else
                  Text(
                    l10n.yourAlerts,
                    style: typo.bodyBold.copyWith(fontWeight: FontWeight.w700),
                  ),
                const SizedBox(height: 2),
                Text(
                  unreadCount > 0
                      ? (unreadCount == 1
                          ? l10n.unreadUpdatesOne(unreadCount)
                          : l10n.unreadUpdatesMany(unreadCount))
                      : l10n.noUnreadAlerts,
                  style: typo.sm.copyWith(color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
          PopupMenuButton<_InboxMenuAction>(
            enabled: !busy,
            tooltip: context.tr('More'),
            padding: EdgeInsets.zero,
            offset: const Offset(0, 40),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            color: AppColors.surface,
            elevation: 6,
            icon: Icon(
              Icons.more_vert_rounded,
              color: busy
                  ? AppColors.textDisabled
                  : AppColors.textSecondary,
            ),
            onSelected: (action) {
              switch (action) {
                case _InboxMenuAction.markAllRead:
                  onMarkAllRead();
                case _InboxMenuAction.clearAll:
                  onClearAll();
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                value: _InboxMenuAction.markAllRead,
                enabled: canMarkAllRead,
                child: Row(
                  children: [
                    Icon(
                      Icons.done_all_rounded,
                      size: 20,
                      color: canMarkAllRead
                          ? AppColors.textPrimary
                          : AppColors.textDisabled,
                    ),
                    const SizedBox(width: 12),
                    Text(
                      l10n.markAllRead,
                      style: typo.sm.copyWith(
                        fontWeight: FontWeight.w600,
                        color: canMarkAllRead
                            ? AppColors.textPrimary
                            : AppColors.textDisabled,
                      ),
                    ),
                  ],
                ),
              ),
              PopupMenuItem(
                value: _InboxMenuAction.clearAll,
                enabled: canClearAll,
                child: Row(
                  children: [
                    Icon(
                      Icons.delete_outline_rounded,
                      size: 20,
                      color: canClearAll
                          ? AppColors.textPrimary
                          : AppColors.textDisabled,
                    ),
                    const SizedBox(width: 12),
                    Text(
                      l10n.clearAllNotifications,
                      style: typo.sm.copyWith(
                        fontWeight: FontWeight.w600,
                        color: canClearAll
                            ? AppColors.textPrimary
                            : AppColors.textDisabled,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

enum _InboxMenuAction { markAllRead, clearAll }

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.label, this.count});

  final String label;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final typo = context.typo;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10, top: 4),
      child: Row(
        children: [
          Text(
            label.toUpperCase(),
            style: typo.caption.copyWith(
              letterSpacing: 0.8,
              fontWeight: FontWeight.w800,
              color: AppColors.textSecondary,
            ),
          ),
          if (count != null) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '$count',
                style: typo.caption.copyWith(
                  color: AppColors.primary,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final typo = context.typo;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 42, color: AppColors.primary),
            ),
            const SizedBox(height: 18),
            Text(
              title,
              textAlign: TextAlign.center,
              style: typo.h3.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: typo.sm.copyWith(
                color: AppColors.textSecondary,
                height: 1.45,
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 16),
              TextButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}

class _NotificationTile extends StatefulWidget {
  const _NotificationTile({
    required this.notification,
    required this.role,
    required this.onOpen,
  });

  final AppNotification notification;
  final WalletRole role;
  final VoidCallback onOpen;

  @override
  State<_NotificationTile> createState() => _NotificationTileState();
}

class _NotificationTileState extends State<_NotificationTile> {
  bool _expanded = false;

  static bool _isShellTabRoute(String route) {
    const shellRoutes = {
      '/home',
      '/track',
      '/sender-chats',
      '/profile',
      '/traveler-home',
      '/traveler-trips',
      '/traveler-chats',
      '/traveler-profile',
      '/receiver-home',
      '/receiver-shipments',
      '/receiver-chats',
      '/receiver-notifications',
      '/receiver-profile',
      '/discover-travelers',
    };
    final path = Uri.tryParse(route)?.path ?? route;
    return shellRoutes.contains(path);
  }

  static bool _showsTypeChip(AppNotification n) {
    if (n.type == AppNotificationType.tripAvailable) return false;
    if (n.type == AppNotificationType.matching) return false;
    if (n.title == 'Receiver accepted') return false;
    final route = n.route ?? '';
    if (route.startsWith('/discover-trips')) return false;
    return true;
  }

  static String _displayTitle(AppNotification n) {
    final route = n.route ?? '';
    if (route.startsWith('/discover-trips') ||
        n.type == AppNotificationType.tripAvailable ||
        n.title == 'New traveler trip on your routes') {
      return 'New Traveler Trip Available';
    }
    if (n.type == AppNotificationType.counterOffer) {
      final lower = n.title.toLowerCase();
      if (lower.contains('accepted')) return n.title;
      if (lower.contains('updated')) return 'Counter offer updated';
      if (lower.contains('new') || lower.contains('sent')) {
        return 'New counter offer';
      }
    }
    return n.title;
  }

  static bool _isTripAvailableNotification(AppNotification n) {
    final route = n.route ?? '';
    return n.type == AppNotificationType.tripAvailable ||
        route.startsWith('/discover-trips') ||
        n.title == 'New traveler trip on your routes' ||
        n.title == 'New Traveler Trip Available';
  }

  static ({String subtitle, String? routeLabel}) _tripBodyParts(
    AppNotification n,
  ) {
    final raw = n.body.trim();
    final lines = raw
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();

    if (lines.length >= 2 &&
        !lines.first.contains('(') &&
        !lines.first.contains('TR-')) {
      return (subtitle: lines.first, routeLabel: lines[1]);
    }

    final legacy = RegExp(
      r'^(.+? posted a (?:city-to-city|country-to-country) trip)'
      r'(?:\s+TR-\d+)?'
      r'\s*\(([^)]+)\)',
      caseSensitive: false,
    ).firstMatch(raw);
    if (legacy != null) {
      return (
        subtitle: legacy.group(1)!.trim(),
        routeLabel: legacy.group(2)!.trim(),
      );
    }

    return (subtitle: raw, routeLabel: null);
  }

  static String _displayBody(AppNotification n) {
    if (n.type == AppNotificationType.parcelRequest ||
        n.title == 'Incoming Parcel Request') {
      return 'A sender wants to send a parcel through you. '
          'Please review the request and accept or decline it.';
    }
    return n.body;
  }

  static ({IconData icon, Color color}) _visualFor(AppNotification n) {
    if (_isTripAvailableNotification(n) ||
        n.title.toLowerCase().contains('matching traveler')) {
      return (icon: Icons.flight_takeoff_rounded, color: AppColors.transit);
    }
    return switch (n.type) {
      AppNotificationType.parcelRequest => (
          icon: Icons.inventory_2_rounded,
          color: AppColors.primary,
        ),
      AppNotificationType.senderRequest => (
          icon: Icons.person_add_alt_1_rounded,
          color: AppColors.primary,
        ),
      AppNotificationType.counterOffer => (
          icon: Icons.local_offer_rounded,
          color: AppColors.warning,
        ),
      AppNotificationType.bid ||
      AppNotificationType.bidAccepted ||
      AppNotificationType.offerAccepted => (
          icon: Icons.check_circle_rounded,
          color: AppColors.success,
        ),
      AppNotificationType.deliveryStatus => (
          icon: Icons.local_shipping_rounded,
          color: AppColors.primary,
        ),
      AppNotificationType.nfcPrompt => (
          icon: Icons.nfc_rounded,
          color: AppColors.darkNavy,
        ),
      AppNotificationType.receiverPayment => (
          icon: Icons.account_balance_wallet_rounded,
          color: AppColors.success,
        ),
      AppNotificationType.platformFee => (
          icon: Icons.payments_rounded,
          color: AppColors.success,
        ),
      AppNotificationType.cancellation => (
          icon: Icons.cancel_rounded,
          color: AppColors.danger,
        ),
      AppNotificationType.reviewReceived => (
          icon: Icons.star_rounded,
          color: AppColors.warning,
        ),
      AppNotificationType.kycUpdate => (
          icon: Icons.verified_user_rounded,
          color: AppColors.primary,
        ),
      AppNotificationType.profilePhotoApproved => (
          icon: Icons.photo_camera_rounded,
          color: AppColors.success,
        ),
      AppNotificationType.profilePhotoRejected => (
          icon: Icons.photo_camera_rounded,
          color: AppColors.danger,
        ),
      AppNotificationType.otp => (
          icon: Icons.lock_rounded,
          color: AppColors.secondary,
        ),
      AppNotificationType.matching || AppNotificationType.tripAvailable => (
          icon: Icons.flight_takeoff_rounded,
          color: AppColors.transit,
        ),
      AppNotificationType.general => (
          icon: Icons.notifications_rounded,
          color: AppColors.primary,
        ),
    };
  }

  void _toggleDetails() {
    setState(() => _expanded = !_expanded);
  }

  void _open(BuildContext context) {
    widget.onOpen();
    final n = widget.notification;
    final role = widget.role;
    final rawRoute = n.route?.trim();

    if ((n.type == AppNotificationType.counterOffer ||
            n.type == AppNotificationType.offerAccepted) &&
        role == WalletRole.sender) {
      final path = Uri.tryParse(rawRoute ?? '')?.path ?? rawRoute ?? '';
      if (path.startsWith('/sender-counter-offer')) {
        context.push(rawRoute!);
        return;
      }
      final shipmentMatch = RegExp(r'^/shipment/([^/?#]+)').firstMatch(path);
      if (shipmentMatch != null) {
        final deliveryId = shipmentMatch.group(1)!;
        context.push('/sender-counter-offer?delivery=$deliveryId');
        return;
      }
      if (rawRoute != null && rawRoute.isNotEmpty) {
        context.push(normalizeNotificationRoute(rawRoute));
      }
      return;
    }

    if (rawRoute == null || rawRoute.isEmpty) return;

    final route = normalizeNotificationRoute(rawRoute);

    if (route.startsWith('/discover-trips/')) {
      context.push(route);
      return;
    }

    if (_isShellTabRoute(route)) {
      context.go(route);
    } else {
      context.push(route);
    }
  }

  @override
  Widget build(BuildContext context) {
    final typo = context.typo;
    final n = widget.notification;
    final isTripAlert = _isTripAvailableNotification(n);
    final tripParts = isTripAlert ? _tripBodyParts(n) : null;
    final visual = _visualFor(n);
    final hasRoute = (n.route ?? '').trim().isNotEmpty;
    final showChip = _showsTypeChip(n);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: n.unread
            ? AppColors.primary.withValues(alpha: 0.06)
            : AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: n.unread
                  ? AppColors.primary.withValues(alpha: 0.22)
                  : AppColors.border,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                onTap: () => _open(context),
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(16),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: visual.color.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Icon(
                              visual.icon,
                              color: visual.color,
                              size: 22,
                            ),
                          ),
                          if (n.unread)
                            Positioned(
                              right: -2,
                              top: -2,
                              child: Container(
                                width: 10,
                                height: 10,
                                decoration: BoxDecoration(
                                  color: AppColors.primary,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: AppColors.surface,
                                    width: 1.5,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              context.tr(_displayTitle(n)),
                              style: typo.bodyBold.copyWith(
                                fontWeight: n.unread
                                    ? FontWeight.w800
                                    : FontWeight.w600,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              context.tr(n.time),
                              style: typo.caption.copyWith(
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (hasRoute) ...[
                        const SizedBox(width: 4),
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Icon(
                            Icons.chevron_right_rounded,
                            color: AppColors.textDisabled,
                            size: 22,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              Divider(
                height: 1,
                thickness: 1,
                indent: 12,
                endIndent: 12,
                color: AppColors.border.withValues(alpha: 0.9),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeInOut,
                alignment: Alignment.topCenter,
                child: _expanded
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (tripParts != null) ...[
                              Text(
                                context.tr(tripParts.subtitle),
                                style: typo.sm.copyWith(
                                  color: AppColors.textSecondary,
                                  height: 1.35,
                                ),
                              ),
                              if (tripParts.routeLabel != null) ...[
                                const SizedBox(height: 2),
                                Text(
                                  tripParts.routeLabel!,
                                  style: typo.sm.copyWith(
                                    color: AppColors.textPrimary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ] else
                              Text(
                                context.tr(_displayBody(n)),
                                style: typo.sm.copyWith(
                                  color: AppColors.textSecondary,
                                  height: 1.4,
                                ),
                              ),
                            if (showChip) ...[
                              const SizedBox(height: 8),
                              _TypeChip(type: n.type),
                            ],
                          ],
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              InkWell(
                onTap: _toggleDetails,
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(16),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          context.tr(
                            _expanded
                                ? 'Hide Notification Details'
                                : 'View Notification Details',
                          ),
                          style: typo.sm.copyWith(
                            color: AppColors.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Icon(
                        _expanded
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        color: AppColors.primary,
                        size: 22,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TypeChip extends StatelessWidget {
  const _TypeChip({required this.type});

  final AppNotificationType type;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final label = switch (type) {
      AppNotificationType.otp => l10n.chipOtp,
      AppNotificationType.kycUpdate => l10n.chipKyc,
      AppNotificationType.profilePhotoApproved ||
      AppNotificationType.profilePhotoRejected => l10n.alert,
      AppNotificationType.bid => l10n.chipBid,
      AppNotificationType.bidAccepted => l10n.chipAccepted,
      AppNotificationType.offerAccepted => l10n.chipOfferAccepted,
      AppNotificationType.counterOffer => l10n.chipCounterOffer,
      AppNotificationType.matching => l10n.categoryDelivery,
      AppNotificationType.tripAvailable => l10n.chipTrip,
      AppNotificationType.parcelRequest => l10n.chipRequest,
      AppNotificationType.senderRequest => l10n.chipRequest,
      AppNotificationType.receiverPayment => l10n.chipPayment,
      AppNotificationType.platformFee => l10n.categoryFee,
      AppNotificationType.nfcPrompt => l10n.chipNfc,
      AppNotificationType.deliveryStatus => l10n.categoryDelivery,
      AppNotificationType.cancellation => l10n.chipCancel,
      AppNotificationType.reviewReceived => l10n.chipReview,
      AppNotificationType.general => l10n.alert,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: context.typo.caption.copyWith(
          color: AppColors.primary,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
