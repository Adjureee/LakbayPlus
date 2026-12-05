import 'package:flutter/material.dart';

import '../../models/travel_models.dart';
import '../lakbay_image.dart';
import '../min_tap_height.dart';

/// One real photo for the trip: the cover, or a stop's place in the Lakbay
/// catalog. Nothing is generated or borrowed from elsewhere.
class TripPhoto {
  final String? networkUrl;
  final String assetPath;
  final String caption;

  const TripPhoto({
    required this.networkUrl,
    required this.assetPath,
    required this.caption,
  });

  String get _identity => (networkUrl?.isNotEmpty ?? false) ? networkUrl! : assetPath;

  /// The cover first, then each stop's catalog photo once, in trip order.
  /// [placeForStop] is the repository's catalog match by stop title (it may
  /// return null for a stop that is not in the catalog).
  static List<TripPhoto> collect(
    ItineraryTrip trip,
    ExploreTrip? Function(String title) placeForStop,
  ) {
    final seen = <String>{};
    final photos = <TripPhoto>[];
    void add(TripPhoto p) {
      if (p._identity.isEmpty || !seen.add(p._identity)) return;
      photos.add(p);
    }

    add(TripPhoto(
      networkUrl: trip.remoteImageUrl,
      assetPath: trip.heroAsset,
      caption: trip.title,
    ));
    for (final day in trip.days) {
      for (final stop in day.stops) {
        final place = placeForStop(stop.title);
        if (place == null) continue;
        add(TripPhoto(
          networkUrl: place.hasRemoteThumbnail ? place.thumbnailUrl : null,
          assetPath: place.localAssetPath,
          caption: stop.title,
        ));
      }
    }
    return photos;
  }
}

/// The two-way switch on the trip cover: browse the trip's photos, or open the
/// route map full screen. The map opens in its own screen (it needs the room),
/// so this is a pair of buttons rather than an in-place swap.
class TripHeroModePill extends StatelessWidget {
  final VoidCallback onPhotos;
  final VoidCallback onFullScreen;

  const TripHeroModePill({
    super.key,
    required this.onPhotos,
    required this.onFullScreen,
  });

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _seg(const ValueKey('hero-photos'), Icons.photo_library_outlined, 'Photos', onPhotos),
          Container(width: 1, height: 16, color: Colors.white24),
          _seg(const ValueKey('hero-fullscreen'), Icons.fullscreen_rounded, 'Full screen', onFullScreen),
        ],
      ),
    );
  }

  Widget _seg(Key key, IconData icon, String label, VoidCallback onTap) {
    return InkWell(
      key: key,
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: MinTapHeight(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: Colors.white),
              const SizedBox(width: 4),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Swipeable full-screen photos with a position counter and the place name.
Future<void> showTripPhotos(BuildContext context, List<TripPhoto> photos) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.94),
    builder: (_) => _TripPhotosViewer(photos: photos),
  );
}

class _TripPhotosViewer extends StatefulWidget {
  final List<TripPhoto> photos;
  const _TripPhotosViewer({required this.photos});

  @override
  State<_TripPhotosViewer> createState() => _TripPhotosViewerState();
}

class _TripPhotosViewerState extends State<_TripPhotosViewer> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final photos = widget.photos;
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: EdgeInsets.zero,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      photos.isEmpty ? 'No photos yet' : photos[_index].caption,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  if (photos.length > 1)
                    Text(
                      '${_index + 1} / ${photos.length}',
                      key: const ValueKey('trip-photo-counter'),
                      style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                    ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                  ),
                ],
              ),
              Expanded(
                child: PageView.builder(
                  itemCount: photos.length,
                  onPageChanged: (i) => setState(() => _index = i),
                  itemBuilder: (_, i) => ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: InteractiveViewer(
                      child: LakbayNetworkOrAssetImage(
                        networkUrl: photos[i].networkUrl,
                        assetPath: photos[i].assetPath,
                        fit: BoxFit.contain,
                      ),
                    ),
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
