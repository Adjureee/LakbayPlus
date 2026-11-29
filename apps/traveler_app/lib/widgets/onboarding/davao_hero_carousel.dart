import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/lakbay_motion.dart';
import '../../models/travel_models.dart';
import '../../theme/lakbay_theme.dart';
import '../lakbay_image.dart';

/// Smooth, swipeable carousel of real Davao Region destinations sourced
/// dynamically from the live Lakbay catalog.
class DavaoHeroCarousel extends StatefulWidget {
  final List<ExploreTrip> places;
  final double height;

  const DavaoHeroCarousel({
    super.key,
    required this.places,
    this.height = 230,
  });

  @override
  State<DavaoHeroCarousel> createState() => _DavaoHeroCarouselState();
}

class _DavaoHeroCarouselState extends State<DavaoHeroCarousel> {
  final PageController _pageController = PageController();
  Timer? _autoAdvance;
  int _index = 0;

  List<ExploreTrip> get _slides {
    final withRemote = widget.places.where((p) => p.hasRemoteThumbnail).take(6).toList();
    if (withRemote.isNotEmpty) return withRemote;
    return widget.places.take(6).toList();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _autoAdvance?.cancel();
    if (!LakbayMotion.reduced(context) && _slides.length > 1) {
      _autoAdvance = Timer.periodic(const Duration(seconds: 4), (_) {
        if (!mounted || !_pageController.hasClients) return;
        final next = (_index + 1) % _slides.length;
        _pageController.animateToPage(
          next,
          duration: LakbayMotion.page,
          curve: LakbayMotion.enter,
        );
      });
    }
  }

  @override
  void dispose() {
    _autoAdvance?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final slides = _slides;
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
              onPageChanged: (i) => setState(() => _index = i),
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
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < slides.length; i++)
                      AnimatedContainer(
                        duration: LakbayMotion.quick,
                        margin: const EdgeInsets.only(right: 5),
                        width: i == _index ? 18 : 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: i == _index
                              ? LakbayColors.cocoaOrange
                              : Colors.white.withValues(alpha: 0.45),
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
