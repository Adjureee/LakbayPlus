import 'package:flutter/material.dart';
import 'screens/auth_screen.dart';
import 'screens/explore_screen.dart';
import 'screens/friends_screen.dart';
import 'screens/home_chat_screen.dart';
import 'screens/memories_screen.dart';
import 'screens/my_trips_screen.dart';
import 'screens/onboarding_screen.dart';
import 'screens/post_auth_setup_screen.dart';
import 'screens/profile_screen.dart';
import 'core/lakbay_motion.dart';
import 'services/firebase_analytics_setup.dart';
import 'services/firebase_push.dart';
import 'services/notification_routing.dart';
import 'screens/trip_detail_screen.dart';
import 'services/travel_repository.dart';
import 'theme/lakbay_theme.dart';
import 'widgets/brand/lakbay_compass_mark.dart';
import 'widgets/brand/lakbay_launch_splash.dart';
import 'widgets/min_tap_height.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Push notifications through Firebase; a quiet no-op when Firebase is not set up.
  final pushService = await FirebasePush.create();
  // Anonymous usage counts and crash reports; off in debug builds and when the
  // traveler turns it off in Settings.
  final analytics = await FirebaseAnalyticsSetup.create();
  runApp(
    LakbayTravelApp(
      showLaunchSplash: true,
      repository: TravelRepository(
        pushService: pushService,
        analytics: analytics,
      ),
    ),
  );
}

class LakbayTravelApp extends StatefulWidget {
  final TravelRepository? repository;
  final bool showLaunchSplash;

  const LakbayTravelApp({
    super.key,
    this.repository,
    this.showLaunchSplash = false,
  });

  @override
  State<LakbayTravelApp> createState() => _LakbayTravelAppState();
}

class _LakbayTravelAppState extends State<LakbayTravelApp>
    with WidgetsBindingObserver {
  late TravelRepository _repo = widget.repository ?? TravelRepository();
  late bool _ownsRepo = widget.repository == null;
  late bool _splashDone = !widget.showLaunchSplash;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!_repo.isInitialized) {
      _repo.initialize();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final inForeground = state == AppLifecycleState.resumed;
    _repo.setAppForegroundState(inForeground);
    // Pick up admin edits, notifications, and completed AI jobs on return.
    if (inForeground && _repo.isInitialized) {
      _repo.refreshCatalogIfStale();
      _repo.refreshNotifications();
      _repo.recoverCompletedAiRuns();
    }
  }

  @override
  void didUpdateWidget(covariant LakbayTravelApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.repository != oldWidget.repository) {
      if (_ownsRepo) {
        _repo.dispose();
      }
      _repo = widget.repository ?? TravelRepository();
      _ownsRepo = widget.repository == null;
      if (!_repo.isInitialized) {
        _repo.initialize();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_ownsRepo) {
      _repo.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _repo,
      builder: (context, _) {
        return MaterialApp(
          title: 'Lakbay+ — AI Travel Planner',
          debugShowCheckedModeBanner: false,
          theme: LakbayTheme.lightTheme,
          home: (!_repo.isInitialized || !_splashDone)
              ? LakbayLaunchSplash(
                  onFinished: () {
                    if (mounted && !_splashDone) {
                      setState(() => _splashDone = true);
                    }
                  },
                )
              : (!_repo.hasCompletedOnboarding
                  ? OnboardingScreen(repo: _repo)
                  : (!(_repo.isSignedIn || _repo.isGuestBrowsing)
                      ? AuthScreen(repo: _repo, initialRegisterMode: false)
                      : (_repo.needsPostAuthSetup
                          ? PostAuthSetupScreen(
                              repo: _repo,
                              onFinished: _repo.completePostAuthSetup,
                            )
                          : MainNavigationShell(repo: _repo)))),
        );
      },
    );
  }
}

class MainNavigationShell extends StatefulWidget {
  final TravelRepository repo;

  const MainNavigationShell({super.key, required this.repo});

  @override
  State<MainNavigationShell> createState() => _MainNavigationShellState();
}

class _MainNavigationShellState extends State<MainNavigationShell> {
  /// Tabs the traveler has opened. The others are not built until opened, so
  /// the first screen appears sooner and the other four are not rebuilt on
  /// every change. Once opened a tab stays alive, keeping its scroll and state.
  final Set<int> _opened = {};

  @override
  void initState() {
    super.initState();
    widget.repo.startNotificationPolling();
    widget.repo.pushOpenRequest.addListener(_openTappedPush);
    // Sync social/notifications/completed AI runs after mount, and handle any launch push.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _openTappedPush();
      if (widget.repo.isSignedIn) {
        widget.repo.refreshNotifications();
        widget.repo.refreshFriends();
        widget.repo.recoverCompletedAiRuns();
      }
    });
  }

  @override
  void dispose() {
    widget.repo.pushOpenRequest.removeListener(_openTappedPush);
    widget.repo.stopNotificationPolling();
    super.dispose();
  }

  Future<void> _openTappedPush() async {
    final request = widget.repo.pushOpenRequest.value;
    if (request == null || !mounted) return;
    widget.repo.pushOpenRequest.value = null;
    if (request.notificationId != null) {
      widget.repo.markNotificationRead(request.notificationId!);
    }
    // Invitations are known only after the list is refreshed.
    await widget.repo.refreshNotifications();
    final target = await resolveNotificationTarget(
      widget.repo,
      eventType: request.eventType,
      tripId: request.tripId,
      actorUserId: request.actorUserId,
      entityType: request.entityType,
      entityId: request.entityId,
    );
    if (!mounted || target == null) return;
    if (target.openAiChat) {
      if (target.aiRunId != null) {
        await widget.repo.hydrateAiRunById(target.aiRunId!);
      }
      widget.repo.setActiveNavIndex(2);
      return;
    }
    if (target.openFriends) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => FriendsScreen(
            repo: widget.repo,
            initialTab: request.eventType == 'friend_request' ? 1 : 0,
            initialProfileUserId: target.profileUserId,
          ),
        ),
      );
      return;
    }
    if (target.showInvitations || target.trip == null) {
      widget.repo.setActiveNavIndex(0);
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TripDetailScreen(
          trip: target.trip!,
          repo: widget.repo,
          initialManagementSheet: target.sheet,
        ),
      ),
    );
  }
  @override
  Widget build(BuildContext context) {
    final selectedIndex = widget.repo.activeNavIndex;
    _opened.add(selectedIndex);
    Widget tab(int index, Widget Function() build) =>
        _opened.contains(index) ? build() : const SizedBox.shrink();
    final pages = [
      tab(0, () => MyTripsScreen(repo: widget.repo)),
      tab(1, () => ExploreScreen(repo: widget.repo)),
      tab(2, () => HomeChatScreen(repo: widget.repo)),
      tab(3, () => MemoriesScreen(repo: widget.repo)),
      tab(4, () => ProfileScreen(repo: widget.repo)),
    ];

    final memoriesCount = widget.repo.memories.length;
    final initials = widget.repo.profile.initials;

    return PopScope(
      canPop: selectedIndex == 2,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && selectedIndex != 2) {
          widget.repo.setActiveNavIndex(2);
        }
      },
      child: Scaffold(
        extendBody: true,
        body: widget.repo.isOffline
            ? Column(
                children: [
                  Material(
                    color: LakbayColors.tealDeep,
                    child: SafeArea(
                      bottom: false,
                      child: InkWell(
                        onTap: () => widget.repo.refreshFromApi(),
                        // The whole banner retries, so it is a full-size tap target.
                        child: const MinTapHeight(
                          child: Padding(
                          padding: EdgeInsets.symmetric(horizontal: 14),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.cloud_off_rounded,
                                size: 15,
                                color: Colors.white,
                              ),
                              SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  'You are offline · Showing saved data · Tap to retry',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    // The body's own context: it carries the bottom nav's
                    // height in its padding, which pages use to stay above it.
                    child: Builder(
                      builder: (bodyContext) => MediaQuery.removePadding(
                        context: bodyContext,
                        removeTop: true,
                        child: FadeThroughIndexedStack(
                          index: selectedIndex,
                          children: pages,
                        ),
                      ),
                    ),
                  ),
                ],
              )
            : FadeThroughIndexedStack(
                index: selectedIndex,
                children: pages,
              ),
      bottomNavigationBar: ListenableBuilder(
        listenable: Listenable.merge([widget.repo, widget.repo.chatNavHidden]),
        builder: (context, child) {
          final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
          final chatHidden = widget.repo.chatNavHidden.value;
          final fullScreenMap =
              selectedIndex == 1 && widget.repo.discoverMapFullScreen;
          final hidden =
              keyboardOpen || (chatHidden && selectedIndex == 2) || fullScreenMap;
          final reduce = MediaQuery.disableAnimationsOf(context);
          return IgnorePointer(
            ignoring: hidden,
            child: AnimatedAlign(
              alignment: Alignment.topCenter,
              heightFactor: hidden ? 0.0 : 1.0,
              duration: reduce ? Duration.zero : const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              child: AnimatedSlide(
                offset: hidden ? const Offset(0, 1.4) : Offset.zero,
                duration:
                    reduce ? Duration.zero : const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                child: AnimatedOpacity(
                  opacity: hidden ? 0 : 1,
                  duration:
                      reduce ? Duration.zero : const Duration(milliseconds: 160),
                  child: child,
                ),
              ),
            ),
          );
        },
        // The bar has a fixed height, so its labels follow the phone's text
        // size only up to 1.25x (larger text is kept for everything else).
        child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.25,
        child: SafeArea(
        minimum: const EdgeInsets.fromLTRB(14, 0, 14, 8),
        child: SizedBox(
          height: 76,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.bottomCenter,
            children: [
              Container(
                height: 60,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.96),
                  borderRadius: BorderRadius.circular(32),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.12),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _NavItem(
                      icon: Icons.map_outlined,
                      selectedIcon: Icons.map,
                      label: 'Trips',
                      selected: selectedIndex == 0,
                      onTap: () => widget.repo.setActiveNavIndex(0),
                    ),
                    _NavItem(
                      icon: Icons.explore_outlined,
                      selectedIcon: Icons.explore,
                      label: 'Discover',
                      selected: selectedIndex == 1,
                      onTap: () => widget.repo.setActiveNavIndex(1),
                    ),
                    // Spacer for center elevated S✦ Chat button
                    const SizedBox(width: 62),
                    _NavItem(
                      icon: Icons.photo_library_outlined,
                      selectedIcon: Icons.photo_library,
                      label: 'Memories',
                      badgeCount: memoriesCount,
                      selected: selectedIndex == 3,
                      onTap: () => widget.repo.setActiveNavIndex(3),
                    ),
                    _ProfileNavItem(
                      initials: initials,
                      selected: selectedIndex == 4,
                      onTap: () => widget.repo.setActiveNavIndex(4),
                    ),
                  ],
                ),
              ),
              Positioned(
                top: 0,
                child: GestureDetector(
                  onTap: () => widget.repo.setActiveNavIndex(2),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 54,
                        height: 54,
                        decoration: BoxDecoration(
                          // White so the teal logo stays readable; the ring shows
                          // whether the Chat tab is selected.
                          color: Colors.white,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: selectedIndex == 2
                                ? LakbayColors.tealDeep
                                : LakbayColors.primary,
                            width: 3,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.2),
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        alignment: Alignment.center,
                        child: const LakbayCompassMark(size: 20),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Chat',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: selectedIndex == 2
                              ? FontWeight.w800
                              : FontWeight.w600,
                          color: selectedIndex == 2
                              ? LakbayColors.tealDeep
                              : LakbayColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 4),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      ),
      ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final int badgeCount;
  final VoidCallback onTap;

  const _NavItem({
    required this.icon,
    IconData? selectedIcon,
    required this.label,
    required this.selected,
    this.badgeCount = 0,
    required this.onTap,
  }) : selectedIcon = selectedIcon ?? icon;

  @override
  Widget build(BuildContext context) {
    // Selected: filled icon and bold label in the brand colour. Others:
    // outline icon at 60% so the current tab reads without a background pill.
    final color = selected
        ? LakbayColors.primaryDark
        : LakbayColors.tealDeep.withValues(
            alpha: LakbayContrast.unselectedTabAlpha,
          );
    // Tabs share the row equally, so labels can never push the bar wider than
    // a small screen, and each tap area stays at least 48 dp tall.
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        excludeSemantics: true,
        child: GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        alignment: Alignment.center,
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Badge(
              isLabelVisible: badgeCount > 0,
              label: Text('$badgeCount'),
              backgroundColor: LakbayColors.primary,
              child: Icon(
                selected ? selectedIcon : icon,
                size: 22,
                color: color,
              ),
            ),
            const SizedBox(height: 2),
            // One line that shrinks to fit, so a long label on a narrow phone
            // never wraps and pushes the bar taller.
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
      ),
      ),
    );
  }
}

class _ProfileNavItem extends StatelessWidget {
  final String initials;
  final bool selected;
  final VoidCallback onTap;

  const _ProfileNavItem({
    required this.initials,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    // Tabs share the row equally, so labels can never push the bar wider than
    // a small screen, and each tap area stays at least 48 dp tall.
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: 'Profile',
        excludeSemantics: true,
        child: GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        alignment: Alignment.center,
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircleAvatar(
              radius: 11,
              backgroundColor: selected
                  ? LakbayColors.primary
                  : LakbayColors.canvasBg,
              child: Text(
                initials.length > 3 ? initials.substring(0, 3) : initials,
                style: TextStyle(
                  fontSize: 8.5,
                  fontWeight: FontWeight.w800,
                  color: selected ? Colors.white : LakbayColors.tealDeep,
                ),
              ),
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
              'Profile',
              maxLines: 1,
              style: TextStyle(
                fontSize: 11,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: selected
                    ? LakbayColors.primaryDark
                    : LakbayColors.tealDeep.withValues(
                        alpha: LakbayContrast.unselectedTabAlpha,
                      ),
              ),
            ),
            ),
          ],
        ),
      ),
      ),
      ),
    );
  }
}
