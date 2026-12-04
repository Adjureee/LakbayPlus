import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/lakbay_motion.dart';
import '../../models/travel_models.dart';
import '../../theme/lakbay_theme.dart';
import '../lakbay_image.dart';

/// Editorial Davao Region photography carousel sourced dynamically from the live
/// Lakbay catalog. Supports both compact card mode (`fullBleed: false`) and
/// full-screen edge-to-edge background mode (`fullBleed: true`) with subtle
/// Ken Burns drift and swipe/auto-advance.
class DavaoHeroCarousel extends StatefulWidget {
  final List<ExploreTrip> places;
  final double height;
  final bool fullBleed;
  final String? fallbackAssetPath;
  final ValueChanged<ExploreTrip>? onSlideChanged;
  final PageController? controller;

  const DavaoHeroCarousel({
    super.key,
    required this.places,
    this.height = 230,
    this.fullBleed = false,
    this.fallbackAssetPath,
    this.onSlideChanged,
    this.controller,
  });

  /// Orders iconic Davao scenic nature/beach/highland photos first so onboarding
  /// opens with flagship regional imagery rather than civic/office interiors.
  static List<ExploreTrip> orderedSlides(List<ExploreTrip> places) {
    final withRemote = places.where((p) => p.hasRemoteThumbnail).toList();
    final pool = withRemote.isNotEmpty ? withRemote : places;
    int score(ExploreTrip p) {
      final text = '${p.title} ${p.tag ?? ''} ${p.regionName}'.toLowerCase();
      var s = 0;
      if (text.contains('city hall') || text.contains('hall')) s -= 4;
      if (text.contains('samal') || text.contains('dahican') || text.contains('eden')) s += 4;
      if (text.contains('apo') || text.contains('beach') || text.contains('island') || text.contains('waterfall') || text.contains('nature')) {
        s += 3;
      }
      if (text.contains('resort') || text.contains('mountain') || text.contains('highland')) s += 2;
      return s;
    }

    final ranked = [...pool]..sort((a, b) => score(b).compareTo(score(a)));
    return ranked.take(6).toList();
  }

  @override
  State<DavaoHeroCarousel> createState() => _DavaoHeroCarouselState();
}

class _DavaoHeroCarouselState extends State<DavaoHeroCarousel>
    with SingleTickerProviderStateMixin {
  late final PageController _pageController =
      widget.controller ?? PageController();
  late final bool _ownsController = widget.controller == null;
  late final AnimationController _kenBurns;
  Timer? _autoAdvance;
  int _index = 0;

  List<ExploreTrip> get _slides => DavaoHeroCarousel.orderedSlides(widget.places);

  @override
  void initState() {
    super.initState();
    _kenBurns = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _autoAdvance?.cancel();
    final reduced = LakbayMotion.reduced(context);
    if (!reduced) {
      if (!_kenBurns.isAnimating) {
        _kenBurns.repeat(reverse: true);
      }
      if (_slides.length > 1) {
        _autoAdvance = Timer.periodic(const Duration(seconds: 5), (_) {
          if (!mounted || !_pageController.hasClients) return;
          final next = (_index + 1) % _slides.length;
          _pageController.animateToPage(
            next,
            duration: const Duration(milliseconds: 650),
            curve: LakbayMotion.enter,
          );
        });
      }
    } else {
      _kenBurns.stop();
      _kenBurns.value = 0.0;
    }
  }

  @override
  void dispose() {
    _autoAdvance?.cancel();
    _kenBurns.dispose();
    if (_ownsController) {
      _pageController.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final slides = _slides;

    if (widget.fullBleed) {
      if (slides.isEmpty) {
        if (widget.fallbackAssetPath != null &&
            widget.fallbackAssetPath!.isNotEmpty) {
          return Image.asset(
            widget.fallbackAssetPath!,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => Container(
              color: LakbayColors.tealDeep,
            ),
          );
        }
        return Container(color: LakbayColors.tealDeep);
      }

      return PageView.builder(
        controller: _pageController,
        itemCount: slides.length,
        onPageChanged: (i) {
          setState(() => _index = i);
          widget.onSlideChanged?.call(slides[i]);
        },
        itemBuilder: (_, i) {
          final place = slides[i];
          return AnimatedBuilder(
            animation: _kenBurns,
            builder: (_, child) {
              final scale = 1.0 + (_kenBurns.value * 0.06);
              return Transform.scale(scale: scale, child: child);
            },
            child: LakbayNetworkOrAssetImage(
              networkUrl: place.hasRemoteThumbnail ? place.thumbnailUrl : null,
              assetPath: place.localAssetPath.isNotEmpty
                  ? place.localAssetPath
                  : (widget.fallbackAssetPath ?? ''),
              category: place.tag,
              fit: BoxFit.cover,
            ),
          );
        },
      );
    }

    if (slides.isEmpty) {
      return Container(
        height: widget.height,
        decoration: BoxDecoration(
          color: LakbayColors.tealDeep,
          borderRadius: BorderRadius.circular(20),
        ),
        alignment: Alignment.center,
        child: const Text(
          'Loading Davao Region destinations...',
          style: TextStyle(
            color: Colors.white70,
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: SizedBox(
        height: widget.height,
        width: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            PageView.builder(
              controller: _pageController,
              itemCount: slides.length,
              onPageChanged: (i) {
                setState(() => _index = i);
                widget.onSlideChanged?.call(slides[i]);
              },
              itemBuilder: (_, i) {
                final place = slides[i];
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    LakbayNetworkOrAssetImage(
                      networkUrl:
                          place.hasRemoteThumbnail ? place.thumbnailUrl : null,
                      assetPath: place.localAssetPath,
                      category: place.tag,
                    ),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Color(0x000D2E32),
                            Color(0xCC0D2E32),
                          ],
                          stops: [0.45, 1.0],
                        ),
                      ),
                    ),
                    Positioned(
                      left: 14,
                      right: 14,
                      bottom: 28,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            place.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: 'FigGrotesk',
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 16,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${place.municipalityLabel} · ${place.tag ?? "Davao Region"}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.88),
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
            if (slides.length > 1)
              Positioned(
                left: 14,
                bottom: 10,
                child: Row(
                  children: [
                    for (var i = 0; i < slides.length; i++)
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        margin: const EdgeInsets.only(right: 5),
                        height: 4,
                        width: i == _index ? 18 : 6,
                        decoration: BoxDecoration(
                          color: i == _index
                              ? LakbayColors.cocoaOrange
                              : Colors.white.withValues(alpha: 0.48),
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
