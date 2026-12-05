import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../models/travel_models.dart';
import '../services/travel_repository.dart';
import '../theme/lakbay_theme.dart';
import '../widgets/onboarding/animated_ai_chat_showcase.dart';
import '../widgets/onboarding/davao_hero_carousel.dart';
import '../widgets/onboarding/kinetic_headline.dart';
import '../widgets/onboarding_preferences.dart';
import '../widgets/origin_picker_sheet.dart';
import 'yes_ai_onboarding_flow.dart';
import 'auth_screen.dart';

class OnboardingScreen extends StatefulWidget {
  final TravelRepository repo;

  const OnboardingScreen({super.key, required this.repo});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen>
    with SingleTickerProviderStateMixin {
  int _stepIndex = 0; // 0: Welcome, 1: Trip Decision, 2: Social Proof, 3: Brief, 4: Preferences, 5: Location
  bool _hasUpcomingTrip = true;
  bool _inYesAiFlow = false;
  bool _requestingLocation = false;
  bool _locationBlocked = false;
  bool _locationServiceDisabled = false;
  String? _locationFeedback;
  bool _requestingNotifications = false;
  bool _notificationsGranted = false;
  String? _notificationsFeedback;
  ExploreTrip? _activeHeroPlace;
  int _activeHeroIndex = 0;
  late final AnimationController _pulseController;

  static const int _totalSteps = 6;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (disableAnimations) {
      if (_pulseController.isAnimating) {
        _pulseController.stop();
      }
      _pulseController.value = 0.0;
    } else if (!_pulseController.isAnimating) {
      _pulseController.repeat();
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  /// The steps this traveler actually walks through after the welcome splash. Someone with a
  /// trip coming up goes from the decision straight to preferences, so counting every step
  /// would read "Step 4 of 5" right after step 1.
  List<int> get _stepPath => _hasUpcomingTrip ? const [1, 4, 5] : const [1, 2, 3, 4, 5];

  int get _stepNumber {
    final at = _stepPath.indexOf(_stepIndex);
    return at < 0 ? _stepIndex : at + 1;
  }

  void _nextStep() {
    if (_stepIndex == 1 && _hasUpcomingTrip) {
      // Ask what they enjoy, then the starting location, BEFORE the AI chat.
      setState(() => _stepIndex = 4);
      return;
    }
    if (_stepIndex < _totalSteps - 1) {
      setState(() => _stepIndex++);
    } else {
      _completeLocationStep();
    }
  }

  void _prevStep() {
    if (_stepIndex == 4 && _hasUpcomingTrip) {
      setState(() => _stepIndex = 1);
      return;
    }
    if (_stepIndex > 0) {
      setState(() => _stepIndex--);
    }
  }

  void _completeLocationStep() {
    if (_hasUpcomingTrip) {
      setState(() => _inYesAiFlow = true);
    } else {
      _proceedToAuthOrComplete();
    }
  }

  /// The header "Skip": leave the setup questions and go into the app. Someone who is not
  /// signed in browses as a guest instead of hitting an account form they did not ask for;
  /// they can still sign in from Profile or when they save a trip.
  void _skipOnboarding() {
    widget.repo.setLocationSharingEnabled(false);
    if (widget.repo.isSignedIn) {
      widget.repo.completeOnboarding();
    } else {
      widget.repo.continueAsGuest();
    }
  }

  void _proceedToAuthOrComplete() {
    if (widget.repo.isSignedIn) {
      widget.repo.completeOnboarding();
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (navCtx) => AuthScreen(
          repo: widget.repo,
          initialRegisterMode: true,
          onAuthenticated: () {
            widget.repo.completeOnboarding();
            Navigator.of(navCtx).popUntil((route) => route.isFirst);
          },
        ),
      ),
    );
  }

  Future<void> _handleShareLocationAndContinue() async {
    if (_requestingLocation) return;
    setState(() {
      _requestingLocation = true;
      _locationFeedback = null;
      _locationBlocked = false;
      _locationServiceDisabled = false;
    });
    final result = await widget.repo.requestAndSaveCurrentLocation();
    if (!mounted) return;
    setState(() => _requestingLocation = false);
    if (result.granted) {
      _completeLocationStep();
    } else {
      final blocked = result.isPermanentlyDenied || result.isServiceDisabled;
      setState(() {
        _locationBlocked = blocked;
        _locationServiceDisabled = result.isServiceDisabled;
        _locationFeedback = blocked
            ? '${result.statusMessage} Open app settings to allow access, or choose your starting place below.'
            : '${result.statusMessage} Choose a starting place below, or continue without location.';
      });
    }
  }

  Future<void> _handleEnableNotifications() async {
    if (_requestingNotifications) return;
    setState(() {
      _requestingNotifications = true;
      _notificationsFeedback = null;
    });
    final token = await widget.repo.pushService.fetchToken();
    if (!mounted) return;
    final granted = token != null && token.isNotEmpty;
    widget.repo.setNotificationsEnabled(granted);
    setState(() {
      _requestingNotifications = false;
      _notificationsGranted = granted;
      _notificationsFeedback = granted
          ? 'Alerts enabled for invites & budget updates.'
          : 'Notifications stay off — you can enable them anytime in Settings.';
    });
  }

  void _showSignInSheet() {
    Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (navCtx) => AuthScreen(
          repo: widget.repo,
          initialRegisterMode: false,
          onAuthenticated: () {
            Navigator.of(navCtx).pop(true);
            widget.repo.completeOnboarding();
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_inYesAiFlow) {
      return YesAiOnboardingFlow(
        repo: widget.repo,
        onBackToDecision: () => setState(() => _inYesAiFlow = false),
      );
    }
    if (_stepIndex == 0) {
      return _buildWelcomeSplash(context);
    }

    return Scaffold(
      backgroundColor: LakbayColors.canvasBg,
      body: SafeArea(
        child: Column(
          children: [
            // Header: Back arrow + progress bar + Skip
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 16, 8),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Back',
                    onPressed: _prevStep,
                    style: IconButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    icon: const Icon(
                      Icons.chevron_left_rounded,
                      size: 28,
                      color: LakbayColors.tealDeep,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Semantics(
                      label: 'Step $_stepNumber of ${_stepPath.length}',
                      excludeSemantics: true,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: LinearProgressIndicator(
                          value: _stepNumber / _stepPath.length,
                          minHeight: 6,
                          backgroundColor:
                              LakbayColors.primaryLight.withValues(alpha: 0.45),
                          valueColor: const AlwaysStoppedAnimation<Color>(
                            LakbayColors.primary,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  TextButton(
                    onPressed: _skipOnboarding,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    child: const Text(
                      'Skip',
                      style: TextStyle(
                        color: LakbayColors.tealDeep,
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                child: switch (_stepIndex) {
                  1 => _buildTripDecisionStep(context),
                  2 => _buildSocialProofStep(context),
                  3 => _buildBriefMockupStep(context),
                  4 => OnboardingPreferencesStep(
                      key: const ValueKey('step_preferences'),
                      repo: widget.repo,
                      onContinue: _nextStep,
                    ),
                  _ => _buildLocationShareStep(context),
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Step 0: Hero Welcome Splash (Image 4)
  Widget _buildWelcomeSplash(BuildContext context) {
    final backdrop = widget.repo.currentBackdrop;

    final heroSlides = DavaoHeroCarousel.orderedSlides(widget.repo.allTrips);
    final activePlace = _activeHeroPlace ?? heroSlides.firstOrNull;

    return Scaffold(
      backgroundColor: LakbayColors.tealDeep,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Full-bleed edge-to-edge Davao photography carousel as the background
          DavaoHeroCarousel(
            places: widget.repo.allTrips,
            fullBleed: true,
            fallbackAssetPath: backdrop.localAssetPath,
            onSlideChanged: (place) {
              final idx = heroSlides.indexWhere((p) => p.id == place.id);
              setState(() {
                _activeHeroPlace = place;
                if (idx >= 0) _activeHeroIndex = idx;
              });
            },
          ),
          // Editorial Deep Teal scrim: open photography above, crisp legibility below
          IgnorePointer(
            child: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Color(0x6B0D2E32),
                    Color(0x120D2E32),
                    Color(0xB80D2E32),
                    Color(0xF50D2E32),
                  ],
                  stops: [0.0, 0.36, 0.68, 0.96],
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                ),
              ),
            ),
          ),
          // Top wordmark (ignores pointer so background carousel stays swipeable)
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: EdgeInsets.only(top: 16),
                  child: Center(
                    child: LakbayBrandWordmark(fontSize: 30, lightText: true),
                  ),
                ),
              ),
            ),
          ),
          // Bottom editorial headline & primary actions (middle stays swipeable)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (activePlace != null) ...[
                      Row(
                        children: [
                          const Icon(
                            Icons.place_outlined,
                            size: 14,
                            color: LakbayColors.cocoaOrange,
                          ),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Text(
                              '${activePlace.title} · ${activePlace.municipalityLabel}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.92),
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.1,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (heroSlides.length > 1) ...[
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            for (var i = 0; i < heroSlides.length; i++)
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 220),
                                margin: const EdgeInsets.only(right: 5),
                                height: 3,
                                width: i == _activeHeroIndex ? 22 : 7,
                                decoration: BoxDecoration(
                                  color: i == _activeHeroIndex
                                      ? LakbayColors.cocoaOrange
                                      : Colors.white.withValues(alpha: 0.36),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 16),
                    ],
                    const KineticHeadline(),
                    const SizedBox(height: 12),
                    const Wrap(
                      spacing: 14,
                      runSpacing: 6,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.verified_outlined,
                              size: 15,
                              color: LakbayColors.primaryLight,
                            ),
                            SizedBox(width: 5),
                            Text(
                              'Verified Davao catalog',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.route_outlined,
                              size: 15,
                              color: LakbayColors.primaryLight,
                            ),
                            SizedBox(width: 5),
                            Text(
                              'Road & ferry routes',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: _nextStep,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: LakbayColors.cocoaOrange,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          minimumSize: const Size.fromHeight(50),
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(30),
                          ),
                        ),
                        child: const Text(
                          'Get started',
                          style: TextStyle(
                            fontFamily: 'FigGrotesk',
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Center(
                      child: TextButton(
                        onPressed: _showSignInSheet,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        child: RichText(
                          text: TextSpan(
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.85),
                              fontSize: 13.5,
                            ),
                            children: const [
                              TextSpan(text: 'Already used Lakbay+? '),
                              TextSpan(
                                text: 'Sign in',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                  decoration: TextDecoration.underline,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // Step 1: "Do you have a trip coming up?" (Image 2)
  Widget _buildTripDecisionStep(BuildContext context) {
    return Padding(
      key: const ValueKey('step_1'),
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
      child: Column(
        children: [
          const Text(
            'Do you have a trip\ncoming up?',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: 'FigGrotesk',
              fontSize: 28,
              fontWeight: FontWeight.w800,
              color: LakbayColors.tealDeep,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            "Tell me where you're at and I'll skip the\nquestions you don't need.",
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14.5,
              color: LakbayColors.textSecondary,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 28),
          _DecisionOptionCard(
            icon: Icons.beach_access_rounded,
            title: 'Yes',
            subtitle: "I'm ready to plan",
            selected: _hasUpcomingTrip,
            onTap: () {
              setState(() => _hasUpcomingTrip = true);
            },
          ),
          const SizedBox(height: 14),
          _DecisionOptionCard(
            icon: Icons.explore_outlined,
            title: 'No',
            subtitle: 'Just looking for now',
            selected: !_hasUpcomingTrip,
            onTap: () {
              setState(() => _hasUpcomingTrip = false);
            },
          ),
          const Spacer(),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _nextStep,
              style: ElevatedButton.styleFrom(
                backgroundColor: LakbayColors.primaryLight,
                foregroundColor: LakbayColors.tealDeep,
                elevation: 0,
                minimumSize: const Size.fromHeight(50),
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(30),
                ),
              ),
              child: const Text(
                'Continue',
                style: TextStyle(
                  fontFamily: 'FigGrotesk',
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // Step 2: "You're in good company." (Image 3)
  Widget _buildSocialProofStep(BuildContext context) {
    return Stack(
      key: const ValueKey('step_2'),
      children: [
        ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 100),
          children: [
            const Text(
              "You're in good company.",
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'FigGrotesk',
                fontSize: 27,
                fontWeight: FontWeight.w800,
                color: LakbayColors.tealDeep,
              ),
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: LakbayColors.surfaceWhite,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: LakbayColors.cardBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${widget.repo.allTrips.length} Davao Region places',
                    style: const TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: LakbayColors.tealDeep,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Curated across Davao City, Samal Island, Mati, Buda, Tagum, and Davao del Sur — with honest known vs. estimated costs and real road & ferry routing.',
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.45,
                      color: LakbayColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],
        ),
        Positioned(
          left: 20,
          right: 20,
          bottom: 20,
          child: ElevatedButton(
            onPressed: _nextStep,
            style: ElevatedButton.styleFrom(
              backgroundColor: LakbayColors.primaryLight,
              foregroundColor: LakbayColors.tealDeep,
              elevation: 2,
              minimumSize: const Size.fromHeight(50),
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(30),
              ),
            ),
            child: const Text(
              'Continue',
              style: TextStyle(
                fontFamily: 'FigGrotesk',
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
      ],
    );
  }

  // Step 3: "Good. Tell me the brief." Animated AI Chat Showcase
  Widget _buildBriefMockupStep(BuildContext context) {
    return Padding(
      key: const ValueKey('step_3'),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  const Text(
                    'Good. Tell me the brief.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                      color: LakbayColors.tealDeep,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    "Say it like you'd say it to a friend: who, where, when, what matters. I draft the first plan from verified Davao stops.",
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: LakbayColors.textSecondary,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 16),
                  AnimatedAiChatShowcase(
                    catalogPlaces: widget.repo.allTrips,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _nextStep,
              style: ElevatedButton.styleFrom(
                backgroundColor: LakbayColors.primary,
                foregroundColor: Colors.white,
                elevation: 0,
                minimumSize: const Size.fromHeight(50),
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(30),
                ),
              ),
              child: const Text(
                "Let's go",
                style: TextStyle(
                  fontFamily: 'FigGrotesk',
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // Step 4: "First, share your location" (Image 5)
  Widget _buildLocationShareStep(BuildContext context) {
    return Padding(
      key: const ValueKey('step_5'),
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 18),
      child: Column(
        children: [
          const Text(
            'First, share your location',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: 'FigGrotesk',
              fontSize: 27,
              fontWeight: FontWeight.w800,
              color: LakbayColors.tealDeep,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Your starting point helps Lakbay AI calculate travel time and route your stops.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              color: LakbayColors.textSecondary,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 18),
          Expanded(
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: const Color(0xFFE9F2EE),
                borderRadius: BorderRadius.circular(26),
                border: Border.all(color: LakbayColors.cardBorder),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CustomPaint(
                    painter: _DavaoRadarMapPainter(),
                  ),
                  // Locating pill at top-left
                  Positioned(
                    top: 14,
                    left: 14,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.94),
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.08),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircleAvatar(
                            radius: 4,
                            backgroundColor: widget.repo.hasOrigin
                                ? LakbayColors.tealDeep
                                : LakbayColors.primary,
                          ),
                          const SizedBox(width: 6),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 210),
                            child: Text(
                              _requestingLocation
                                  ? 'Requesting permission…'
                                  : (widget.repo.hasOrigin
                                      ? widget.repo.effectiveOriginLabel
                                      : 'Starting place not set'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: LakbayColors.tealDeep,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  // Pulsing Radar Rings + Center Pin
                  AnimatedBuilder(
                    animation: _pulseController,
                    builder: (context, _) {
                      final t = _pulseController.value;
                      return Stack(
                        alignment: Alignment.center,
                        children: [
                          for (final phase in [0.0, 0.33, 0.66])
                            _buildRadarRing((t + phase) % 1.0),
                          Container(
                            width: 46,
                            height: 46,
                            decoration: BoxDecoration(
                              color: LakbayColors.primary,
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 3),
                              boxShadow: [
                                BoxShadow(
                                  color: LakbayColors.primary
                                      .withValues(alpha: 0.35),
                                  blurRadius: 12,
                                ),
                              ],
                            ),
                            child: const Icon(
                              Icons.location_on_outlined,
                              color: Colors.white,
                              size: 24,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
          if (_locationFeedback != null) ...[
            const SizedBox(height: 12),
            Text(
              _locationFeedback!,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12.5,
                color: LakbayColors.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: LakbayColors.cardBorder),
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: _notificationsGranted
                        ? LakbayColors.successGreen.withValues(alpha: 0.12)
                        : LakbayColors.primarySoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    _notificationsGranted
                        ? Icons.notifications_active_rounded
                        : Icons.notifications_outlined,
                    size: 20,
                    color: _notificationsGranted
                        ? LakbayColors.successGreen
                        : LakbayColors.primary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Trip alerts & invites',
                        style: TextStyle(
                          fontFamily: 'FigGrotesk',
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: LakbayColors.tealDeep,
                        ),
                      ),
                      Text(
                        _notificationsFeedback ??
                            'Get notified about group invites and budget reminders.',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: LakbayColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (_notificationsGranted)
                  const Icon(
                    Icons.check_circle_rounded,
                    color: LakbayColors.successGreen,
                    size: 22,
                  )
                else
                  TextButton(
                    onPressed: _requestingNotifications
                        ? null
                        : _handleEnableNotifications,
                    style: TextButton.styleFrom(
                      foregroundColor: LakbayColors.primary,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                    ),
                    child: _requestingNotifications
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text(
                            'Enable',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed:
                  _requestingLocation ? null : _handleShareLocationAndContinue,
              style: ElevatedButton.styleFrom(
                backgroundColor: LakbayColors.primaryLight,
                foregroundColor: LakbayColors.tealDeep,
                elevation: 0,
                minimumSize: const Size.fromHeight(50),
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(30),
                ),
              ),
              child: _requestingLocation
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        color: LakbayColors.tealDeep,
                      ),
                    )
                  : Text(
                      _locationFeedback != null
                          ? 'Try location again'
                          : 'Allow location',
                      style: const TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
            ),
          ),
          if (_locationBlocked) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => widget.repo.openLocationAppSettings(
                openLocationMenu: _locationServiceDisabled,
              ),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(44),
                foregroundColor: LakbayColors.tealDeep,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
              ),
              icon: const Icon(Icons.settings_applications_outlined, size: 18),
              label: const Text(
                'Open app settings',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () async {
              if (!widget.repo.hasUserLocation) {
                widget.repo.setLocationSharingEnabled(false);
              }
              final picked = await showOriginPickerSheet(context, widget.repo);
              if (picked == true && mounted) {
                _completeLocationStep();
              }
            },
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(44),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
            ),
            icon: const Icon(Icons.search_rounded, size: 18),
            label: const Text(
              "Not now, I'll choose a starting place",
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: 4),
          TextButton(
            onPressed: () {
              if (!widget.repo.hasUserLocation) {
                widget.repo.setLocationSharingEnabled(false);
              }
              _completeLocationStep();
            },
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
            ),
            child: const Text(
              'Continue without location',
              style: TextStyle(
                color: LakbayColors.textSecondary,
                fontWeight: FontWeight.w600,
                fontSize: 14,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRadarRing(double progress) {
    final size = 56 + (progress * 190);
    final opacity = (1.0 - progress).clamp(0.0, 1.0) * 0.28;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: LakbayColors.primary.withValues(alpha: opacity),
      ),
    );
  }
}

class _DecisionOptionCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  const _DecisionOptionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: selected ? LakbayColors.primarySoft : Colors.white,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: selected
                ? LakbayColors.primary
                : LakbayColors.cardBorder,
            width: selected ? 2 : 1,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: LakbayColors.primaryLight.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, color: LakbayColors.primaryDark, size: 24),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: LakbayColors.tealDeep,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 13.5,
                      color: LakbayColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              selected
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
              color: selected
                  ? LakbayColors.primary
                  : LakbayColors.cardBorder,
              size: 26,
            ),
          ],
        ),
      ),
    );
  }
}

class _DavaoRadarMapPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    // Soft Davao Gulf coastline + road grid
    final gulfPaint = Paint()..color = const Color(0xFFD5EAF2);
    final roadPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.75)
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke;
    final minorRoadPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.45)
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;

    // Gulf water on right/bottom
    final gulfPath = Path()
      ..moveTo(size.width * 0.58, 0)
      ..quadraticBezierTo(
        size.width * 0.48,
        size.height * 0.45,
        size.width * 0.72,
        size.height,
      )
      ..lineTo(size.width, size.height)
      ..lineTo(size.width, 0)
      ..close();
    canvas.drawPath(gulfPath, gulfPaint);

    // Subtle map street grid
    for (var i = 1; i < 9; i++) {
      final y = size.height * (i / 9);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), minorRoadPaint);
      final x = size.width * (i / 9);
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), minorRoadPaint);
    }

    // Coastal Davao highway curve
    final highway = Path()
      ..moveTo(size.width * 0.1, size.height * 0.85)
      ..quadraticBezierTo(
        size.width * 0.45,
        size.height * 0.52,
        size.width * 0.55,
        size.height * 0.08,
      );
    canvas.drawPath(highway, roadPaint);

    // Destination region landmarks
    final labels = [
      ('REGION XI', Offset(size.width * 0.18, size.height * 0.42)),
      ('PACIFIC COAST', Offset(size.width * 0.72, size.height * 0.24)),
      ('SAMAL', Offset(size.width * 0.76, size.height * 0.36)),
      ('DAVAO GULF', Offset(size.width * 0.70, size.height * 0.78)),
    ];

    for (final (text, pos) in labels) {
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.8,
            color: LakbayColors.tealDeep.withValues(alpha: 0.45),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, pos - Offset(tp.width / 2, math.max(0, tp.height / 2)));
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
