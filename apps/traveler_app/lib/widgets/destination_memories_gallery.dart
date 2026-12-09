import 'package:flutter/material.dart';

import '../models/travel_models.dart';
import '../services/travel_repository.dart';
import '../theme/lakbay_theme.dart';
import 'lakbay_image.dart';

/// Layla-style "Traveler Memories" section shown on destination detail sheets.
/// Displays only real, privacy-safe public memories from the backend API: a
/// 2×2 mosaic (the fourth tile carries a "+N" badge when more exist) that opens
/// a swipeable full-screen viewer, or an honest empty state when none exist.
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

  /// Photos beyond the four mosaic tiles, shown as "+N" on the last tile.
  static int extraCount(int total) => total > 4 ? total - 4 : 0;

  /// "@handle" when the traveler has a public username, else their display name.
  static String travelerLabel(PublicDestinationMemory m) {
    final u = m.travelerUsername?.trim().replaceFirst(RegExp(r'^@+'), '') ?? '';
    return u.isEmpty ? m.travelerDisplayName : '@$u';
  }

  /// "Mar 5, 2026" from the day the photo was taken, else when it was shared.
  static String dateLabel(PublicDestinationMemory m) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final d = (m.takenAt ?? m.createdAt).toLocal();
    return '${months[d.month - 1]} ${d.day}, ${d.year}';
  }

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

  void _openViewer(List<PublicDestinationMemory> items, int index) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.94),
      builder: (_) => _MemoryViewer(items: items, initialIndex: index),
    );
  }

  Widget _tile(List<PublicDestinationMemory> items, int index) {
    final m = items[index];
    final extra = index == 3 ? DestinationMemoriesGallery.extraCount(items.length) : 0;
    final caption = (m.caption ?? '').trim();
    return Semantics(
      button: true,
      label: caption.isNotEmpty
          ? 'Open photo: $caption'
          : 'Open photo ${index + 1} of ${items.length}',
      child: GestureDetector(
        key: ValueKey('memory-tile-$index'),
        onTap: () => _openViewer(items, index),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Stack(
            fit: StackFit.expand,
            children: [
              LakbayNetworkOrAssetImage(
                networkUrl: m.imageUrl,
                assetPath: 'assets/png/bg_davao_city.png',
                fit: BoxFit.cover,
              ),
              if (extra > 0)
                Container(
                  color: Colors.black.withValues(alpha: 0.5),
                  alignment: Alignment.center,
                  child: Text(
                    '+$extra',
                    style: const TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 1 photo: one wide tile. 2: side by side. 3: one tall tile and two
  /// stacked. 4 or more: a 2×2 grid.
  Widget _mosaic(List<PublicDestinationMemory> items) {
    const gap = 4.0;
    final n = items.length > 4 ? 4 : items.length;
    Widget body;
    if (n == 1) {
      body = _tile(items, 0);
    } else if (n == 2) {
      body = Row(
        children: [
          Expanded(child: _tile(items, 0)),
          const SizedBox(width: gap),
          Expanded(child: _tile(items, 1)),
        ],
      );
    } else if (n == 3) {
      body = Row(
        children: [
          Expanded(child: _tile(items, 0)),
          const SizedBox(width: gap),
          Expanded(
            child: Column(
              children: [
                Expanded(child: _tile(items, 1)),
                const SizedBox(height: gap),
                Expanded(child: _tile(items, 2)),
              ],
            ),
          ),
        ],
      );
    } else {
      body = Column(
        children: [
          Expanded(
            child: Row(
              children: [
                Expanded(child: _tile(items, 0)),
                const SizedBox(width: gap),
                Expanded(child: _tile(items, 1)),
              ],
            ),
          ),
          const SizedBox(height: gap),
          Expanded(
            child: Row(
              children: [
                Expanded(child: _tile(items, 2)),
                const SizedBox(width: gap),
                Expanded(child: _tile(items, 3)),
              ],
            ),
          ),
        ],
      );
    }
    return AspectRatio(
      key: const ValueKey('memories-mosaic'),
      aspectRatio: n == 1 ? 16 / 9 : 4 / 3,
      child: body,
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
        final items = snapshot.data ?? const <PublicDestinationMemory>[];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Expanded(
                  child: Text(
                    'Traveler Memories',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: LakbayColors.tealDeep,
                    ),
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
              _mosaic(items),
          ],
        );
      },
    );
  }
}

/// Full-screen, swipeable viewer: story-style progress segments on top, then
/// who shared it (@username), when, and the caption underneath. Tap the left
/// or right third of the photo to step; swipe also works. Nothing auto-plays.
class _MemoryViewer extends StatefulWidget {
  final List<PublicDestinationMemory> items;
  final int initialIndex;

  const _MemoryViewer({required this.items, required this.initialIndex});

  @override
  State<_MemoryViewer> createState() => _MemoryViewerState();
}

class _MemoryViewerState extends State<_MemoryViewer> {
  late final PageController _pages;
  late int _index;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex;
    _pages = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _step(int delta) {
    final next = _index + delta;
    if (next < 0 || next >= widget.items.length) return;
    _pages.animateToPage(
      next,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.items[_index];
    final caption = m.caption?.trim() ?? '';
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
                key: const ValueKey('memory-progress'),
                children: [
                  for (var i = 0; i < widget.items.length; i++)
                    Expanded(
                      child: Container(
                        height: 3,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          color: i <= _index
                              ? Colors.white
                              : Colors.white.withValues(alpha: 0.3),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: DestinationMemoriesGallery.travelerLabel(m),
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                          TextSpan(
                            text: '  ·  ${DestinationMemoriesGallery.dateLabel(m)}',
                            style: TextStyle(
                              fontWeight: FontWeight.w500,
                              color: Colors.white.withValues(alpha: 0.75),
                            ),
                          ),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'FigGrotesk',
                        fontSize: 14,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                  ),
                ],
              ),
              Expanded(
                child: Stack(
                  children: [
                    PageView.builder(
                      controller: _pages,
                      itemCount: widget.items.length,
                      onPageChanged: (i) => setState(() => _index = i),
                      itemBuilder: (_, i) => ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: InteractiveViewer(
                          child: LakbayNetworkOrAssetImage(
                            networkUrl: widget.items[i].imageUrl,
                            assetPath: 'assets/png/bg_davao_city.png',
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                    ),
                    if (_index > 0)
                      Positioned(
                        left: 0,
                        top: 0,
                        bottom: 0,
                        width: 56,
                        child: GestureDetector(
                          key: const ValueKey('memory-prev'),
                          behavior: HitTestBehavior.translucent,
                          onTap: () => _step(-1),
                        ),
                      ),
                    if (_index < widget.items.length - 1)
                      Positioned(
                        right: 0,
                        top: 0,
                        bottom: 0,
                        width: 56,
                        child: GestureDetector(
                          key: const ValueKey('memory-next'),
                          behavior: HitTestBehavior.translucent,
                          onTap: () => _step(1),
                        ),
                      ),
                  ],
                ),
              ),
              if (caption.isNotEmpty) ...[
                const SizedBox(height: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 96),
                  child: SingleChildScrollView(
                    child: Text(
                      caption,
                      style: const TextStyle(
                        fontSize: 13.5,
                        color: Colors.white,
                        height: 1.4,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
