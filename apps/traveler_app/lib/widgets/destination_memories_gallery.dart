import 'package:flutter/material.dart';

import '../models/travel_models.dart';
import '../services/travel_repository.dart';
import '../theme/lakbay_theme.dart';
import 'lakbay_image.dart';

/// Layla-style "Traveler Memories" gallery shown on destination detail sheets.
/// Displays only real, privacy-safe public memories from the backend API,
/// with full-screen lightbox viewing and an honest empty state when none exist.
class DestinationMemoriesGallery extends StatefulWidget {
  final TravelRepository repo;
  final int destinationId;
  final String destinationName;

  const DestinationMemoriesGallery({
    super.key,
    required this.repo,
    required this.destinationId,
    required this.destinationName,
  });

  @override
  State<DestinationMemoriesGallery> createState() =>
      _DestinationMemoriesGalleryState();
}

class _DestinationMemoriesGalleryState
    extends State<DestinationMemoriesGallery> {
  late Future<List<PublicDestinationMemory>> _future;

  @override
  void initState() {
    super.initState();
    _future = widget.repo.apiCatalog.fetchPublicDestinationMemories(
      widget.destinationId,
    );
  }

  @override
  void didUpdateWidget(covariant DestinationMemoriesGallery oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.destinationId != widget.destinationId) {
      _future = widget.repo.apiCatalog.fetchPublicDestinationMemories(
        widget.destinationId,
      );
    }
  }

  void _openLightbox(BuildContext context, PublicDestinationMemory memory) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.92),
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(16),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      memory.travelerDisplayName,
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
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(ctx).pop(),
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Flexible(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: InteractiveViewer(
                    child: LakbayNetworkOrAssetImage(
                      networkUrl: memory.imageUrl,
                      assetPath: 'assets/png/bg_davao_city.png',
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
              ),
              if (memory.caption != null && memory.caption!.trim().isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  memory.caption!.trim(),
                  style: const TextStyle(
                    fontSize: 13.5,
                    color: Colors.white,
                    height: 1.4,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<PublicDestinationMemory>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: SizedBox(
              height: 24,
              width: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          );
        }
        final items = snapshot.data ?? const [];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Traveler Memories',
                  style: TextStyle(
                    fontFamily: 'FigGrotesk',
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: LakbayColors.tealDeep,
                  ),
                ),
                if (items.isNotEmpty)
                  Text(
                    '${items.length} ${items.length == 1 ? 'photo' : 'photos'}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: LakbayColors.textSecondary,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (items.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: LakbayColors.canvasBg,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: LakbayColors.cardBorder),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: LakbayColors.primarySoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.photo_library_outlined,
                        color: LakbayColors.primary,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'No public traveler photos for ${widget.destinationName} yet. Share a memory from your next trip!',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: LakbayColors.textSecondary,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              SizedBox(
                height: 152,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (context, index) {
                    final m = items[index];
                    return GestureDetector(
                      onTap: () => _openLightbox(context, m),
                      child: Container(
                        width: 132,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: LakbayColors.cardBorder),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            LakbayNetworkOrAssetImage(
                              networkUrl: m.imageUrl,
                              assetPath: 'assets/png/bg_davao_city.png',
                              fit: BoxFit.cover,
                            ),
                            Container(
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [
                                    Color(0x00000000),
                                    Color(0xBB071E26),
                                  ],
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                ),
                              ),
                            ),
                            Positioned(
                              left: 8,
                              right: 8,
                              bottom: 8,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    m.travelerDisplayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                  if (m.caption != null &&
                                      m.caption!.trim().isNotEmpty)
                                    Text(
                                      m.caption!.trim(),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        color: Colors.white
                                            .withValues(alpha: 0.85),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}
