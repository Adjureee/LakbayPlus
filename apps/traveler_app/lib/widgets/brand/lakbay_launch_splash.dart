import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../core/lakbay_motion.dart';
import '../../theme/lakbay_theme.dart';

/// Branded APK launch splash on pure #FFFFFF.
///
/// Plays the muted Lakbay intro clip (`assets/brand/lakbay_intro.mp4`) while
/// app initialization runs concurrently, then crossfades smoothly into the
/// destination screen. Automatically falls back to the static `lakbay_logo.png`
/// mark under reduced motion, on web, or when video playback is unavailable
/// (e.g., headless widget tests).
class LakbayLaunchSplash extends StatefulWidget {
  final VoidCallback? onFinished;

  const LakbayLaunchSplash({super.key, this.onFinished});

  @override
  State<LakbayLaunchSplash> createState() => _LakbayLaunchSplashState();
}

class _LakbayLaunchSplashState extends State<LakbayLaunchSplash> {
  static const String _videoAsset = 'assets/brand/lakbay_intro.mp4';
  static const String _logoAsset = 'assets/brand/lakbay_logo.png';

  VideoPlayerController? _videoController;
  Timer? _fallbackTimer;
  bool _videoReady = false;
  bool _useStaticFallback = false;
  bool _started = false;
  bool _notified = false;
  bool _fadingOut = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;

    final reduced = LakbayMotion.reduced(context);
    if (reduced) {
      _useStaticFallback = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_notified && mounted) {
          _notified = true;
          widget.onFinished?.call();
        }
      });
      return;
    }
    final isWidgetTest =
        WidgetsBinding.instance.runtimeType.toString().contains('Test');
    if (kIsWeb || isWidgetTest) {
      _useStaticFallback = true;
      _scheduleFinish(const Duration(milliseconds: 1100));
      return;
    }
    _initVideo();
  }

  Future<void> _initVideo() async {
    // Safety timeout so launch never stalls if platform codec fails or hangs.
    _fallbackTimer = Timer(const Duration(milliseconds: 4500), _beginExit);
    try {
      final controller = VideoPlayerController.asset(_videoAsset);
      _videoController = controller;
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      await controller.setVolume(0.0);
      await controller.setLooping(false);
      controller.addListener(_onVideoTick);
      setState(() => _videoReady = true);
      await controller.play();
    } catch (_) {
      if (!mounted) return;
      setState(() => _useStaticFallback = true);
      _scheduleFinish(const Duration(milliseconds: 900));
    }
  }

  void _onVideoTick() {
    final c = _videoController;
    if (c == null || !c.value.isInitialized) return;
    final dur = c.value.duration;
    if (dur > Duration.zero &&
        c.value.position >= dur - const Duration(milliseconds: 80)) {
      _beginExit();
    }
  }

  void _scheduleFinish(Duration delay) {
    _fallbackTimer?.cancel();
    _fallbackTimer = Timer(delay, _beginExit);
  }

  void _beginExit() {
    if (_notified) return;
    _notified = true;
    _fallbackTimer?.cancel();
    final cb = widget.onFinished;
    if (cb == null) return;
    if (!mounted) return;
    setState(() => _fadingOut = true);
    Future<void>.delayed(const Duration(milliseconds: 180), () {
      if (mounted) cb();
    });
  }

  @override
  void dispose() {
    _fallbackTimer?.cancel();
    _videoController?.removeListener(_onVideoTick);
    _videoController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: AnimatedOpacity(
        opacity: _fadingOut ? 0.0 : 1.0,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        child: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                child: (_videoReady &&
                        !_useStaticFallback &&
                        _videoController != null &&
                        _videoController!.value.isInitialized)
                    ? AspectRatio(
                        key: const ValueKey('lakbay-launch-video'),
                        aspectRatio: _videoController!.value.aspectRatio > 0
                            ? _videoController!.value.aspectRatio
                            : 1.0,
                        child: VideoPlayer(_videoController!),
                      )
                    : _useStaticFallback
                        ? Column(
                            key: const ValueKey('lakbay-launch-vehicle'),
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Image.asset(
                                _logoAsset,
                                width: 112,
                                height: 112,
                                fit: BoxFit.contain,
                                errorBuilder: (_, _, _) => const Icon(
                                  Icons.explore_rounded,
                                  size: 64,
                                  color: LakbayColors.primary,
                                ),
                              ),
                              const SizedBox(height: 14),
                              const FittedBox(
                                fit: BoxFit.scaleDown,
                                child: LakbayBrandWordmark(
                                  fontSize: 28,
                                  lightText: false,
                                  showTagline: true,
                                ),
                              ),
                            ],
                          )
                        : const SizedBox.shrink(
                            key: ValueKey('lakbay-launch-loading-canvas'),
                          ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
