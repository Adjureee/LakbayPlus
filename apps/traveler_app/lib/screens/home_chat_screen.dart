import 'dart:async';
import '../core/lakbay_motion.dart';
import '../core/timeline_labels.dart';
import 'package:animations/animations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import '../services/ai_chat_chip_helper.dart';
import '../services/voice_input_service.dart';
import '../models/timeline_models.dart';
import '../models/travel_models.dart';
import '../services/route_summary.dart';
import '../services/travel_repository.dart';
import '../theme/lakbay_theme.dart';
import '../widgets/chat/lakbay_generating_card.dart';
import '../widgets/chat/trip_summary_card.dart';
import '../widgets/lakbay_image.dart';
import '../widgets/notifications_sheet.dart';
import '../widgets/origin_picker_sheet.dart';
import '../widgets/planner/ai_option_comparison_sheet.dart';
import '../widgets/planner/trip_preflight_sheet.dart';
import '../widgets/timeline_widgets.dart';
import '../widgets/user_avatar.dart';
import 'trip_detail_screen.dart';
import 'trip_route_map_screen.dart';
import '../widgets/min_tap_height.dart';

class HomeChatScreen extends StatefulWidget {
  final TravelRepository repo;

  const HomeChatScreen({super.key, required this.repo});

  @override
  State<HomeChatScreen> createState() => _HomeChatScreenState();
}

class _HomeChatScreenState extends State<HomeChatScreen> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final TextEditingController _inputController = TextEditingController();
  final FocusNode _inputFocus = FocusNode();
  final TextEditingController _drawerSearchController = TextEditingController();
  final VoiceInputService _voiceInput = const VoiceInputService();
  bool _isListeningVoice = false;
  final ScrollController _scrollController = ScrollController();

  /// Messages already on screen when the chat was opened (or already
  /// animated). Only a message that is not in here fades in.
  Set<String>? _knownMessageIds;

  /// Message IDs where the traveler tapped "Skip" on "What matters most?"
  /// so the chip hides immediately without waiting for the next server reply.
  final Set<String> _dismissedPriorityMsgIds = {};
  int _lastMessageCount = 0;
  bool _wasAiTyping = false;

  /// True after "Plan it" was tapped with an empty box; goes away once they type.
  bool _showEmptyHint = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onChatScroll);
    _inputController.addListener(() {
      if (_showEmptyHint && _inputController.text.trim().isNotEmpty) {
        setState(() => _showEmptyHint = false);
      }
    });
  }

  void _scrollChatToBottom() {
    if (!mounted || !_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.maxScrollExtent <= pos.pixels + 8) return;
    _scrollController.animateTo(
      pos.maxScrollExtent,
      duration: LakbayMotion.of(context, LakbayMotion.quick),
      curve: Curves.easeOutCubic,
    );
  }

  /// Scrolling down through the answer hides the bottom bar; scrolling up, or
  /// being back at the top, brings it back.
  void _onChatScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    final hidden = widget.repo.chatNavHidden;
    switch (position.userScrollDirection) {
      case ScrollDirection.reverse:
        if (position.pixels > 48 && !hidden.value) hidden.value = true;
      case ScrollDirection.forward:
        if (hidden.value) hidden.value = false;
      case ScrollDirection.idle:
        break;
    }
    if (position.pixels <= 0 && hidden.value) hidden.value = false;
  }

  void _handleSend([String? presetPrompt]) {
    final text = presetPrompt ?? _inputController.text;
    if (widget.repo.isAiTyping) return;
    if (text.trim().isEmpty) {
      // "Plan it" with nothing typed: say what to do instead of doing nothing.
      if (presetPrompt == null && !_showEmptyHint) {
        setState(() => _showEmptyHint = true);
      }
      return;
    }
    if (presetPrompt == null) {
      _inputController.clear();
    }
    widget.repo.sendChatMessage(text);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  Future<void> _startPreflightAndPlan(BuildContext context) async {
    if (widget.repo.isAiTyping) return;
    if (widget.repo.needsTripPreflight) {
      final ok = await showTripPreflightSheet(context, repo: widget.repo);
      if (!ok || !context.mounted) return;
    }
    await widget.repo.planWithPicks();
  }

  void _retryChatError(ChatMessage msg) {
    if (widget.repo.isAiTyping) return;
    final retryText = msg.retryText;
    if (retryText == null) return;
    if (retryText.startsWith('Plan a trip with my ') &&
        widget.repo.chatPickCount > 0) {
      widget.repo.planWithPicks();
      return;
    }
    _handleSend(retryText);
  }

  Future<void> _showRaiseBudgetDialog(BuildContext context) async {
    final current = widget.repo.planningWholeTripBudgetPhp ?? 5000;
    final suggested = ((current * 1.5) / 500).ceil() * 500;
    final controller = TextEditingController(text: suggested.toStringAsFixed(0));
    final updated = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Raise trip budget'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Whole-trip budget (₱ PHP)',
            prefixText: '₱ ',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final parsed = double.tryParse(controller.text.trim());
              if (parsed != null && parsed >= 500) {
                Navigator.of(ctx).pop(parsed);
              }
            },
            child: const Text('Update & retry'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (updated != null) {
      await widget.repo.raisePlanningBudgetAndRetry(updated);
    }
  }

  Future<void> _showRemovePickSheet(BuildContext context) async {
    final picks = widget.repo.tripBuilderStops
        .where((s) => s.apiDestinationId != null)
        .toList();
    if (picks.isEmpty) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 18, 20, 6),
              child: Text(
                'Remove a place to fit your budget',
                style: TextStyle(
                  fontFamily: 'FigGrotesk',
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: LakbayColors.tealDeep,
                ),
              ),
            ),
            for (final stop in picks)
              ListTile(
                title: Text(stop.title),
                subtitle: Text(stop.regionName),
                trailing: const Icon(
                  Icons.remove_circle_outline_rounded,
                  color: LakbayColors.primary,
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  widget.repo.removePickAndRetry(stop);
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _undoTimer?.cancel();
    _rateLimitCountdownTimer?.cancel();
    _scrollController.removeListener(_onChatScroll);
    widget.repo.chatNavHidden.value = false;
    _inputController.dispose();
    _inputFocus.dispose();
    _drawerSearchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.repo,
      builder: (context, _) {
        final backdrop = widget.repo.currentBackdrop;
        final messages = widget.repo.chatMessages;
        final typing = widget.repo.isAiTyping;
        if (messages.length != _lastMessageCount || (_wasAiTyping && !typing)) {
          _lastMessageCount = messages.length;
          _wasAiTyping = typing;
          WidgetsBinding.instance.addPostFrameCallback((_) => _scrollChatToBottom());
        } else {
          _wasAiTyping = typing;
        }
        final isLanding = messages.isEmpty && !typing;

        return Scaffold(
      key: _scaffoldKey,
      onDrawerChanged: (isOpened) => widget.repo.chatNavHidden.value = isOpened,
      drawer: _buildChatHistoryDrawer(context),
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Dynamic scenic backdrop
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 500),
            child: Image.asset(
              backdrop.localAssetPath,
              key: ValueKey(backdrop.id),
              fit: BoxFit.cover,
              width: double.infinity,
              height: double.infinity,
              errorBuilder: (_, _, _) => Container(
                decoration:
                    const BoxDecoration(gradient: LakbayColors.deepTealGradient),
              ),
            ),
          ),
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: isLanding
                    ? const [
                        Color(0x66071E26),
                        Color(0x45071E26),
                        Color(0xCC071E26),
                      ]
                    : const [
                        Color(0xB8071E26),
                        Color(0x75071E26),
                        Color(0xEB071E26),
                      ],
                stops: const [0.0, 0.35, 0.92],
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
              ),
            ),
          ),
          // Soft dark fade behind the header so plain icons stay readable.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 170,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(
                        alpha: LakbayContrast.headerFadeAlpha,
                      ),
                      Colors.black.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                // Top Bar: Hamburger Menu (Drawer) + Today's View Backdrop Pill
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 48,
                        height: 48,
                        child: IconButton(
                          tooltip: 'Chat History',
                          onPressed: () =>
                              _scaffoldKey.currentState?.openDrawer(),
                          icon: const Icon(
                            Icons.menu_rounded,
                            size: 26,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Center(
                          child: InkWell(
                            key: const ValueKey('start-place-pill'),
                            // Tap sets the starting place; press and hold
                            // still changes the background photo.
                            onTap: () =>
                                showOriginPickerSheet(context, widget.repo),
                            onLongPress: widget.repo.nextBackdrop,
                            borderRadius: BorderRadius.circular(24),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(
                                  alpha: LakbayContrast.startPillAlpha,
                                ),
                                borderRadius: BorderRadius.circular(24),
                              ),
                              child: MinTapHeight(child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.place_outlined,
                                    size: 15,
                                    color: Colors.white,
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      widget.repo.hasOrigin
                                          ? 'Start: ${widget.repo.originHeaderName}'
                                          : 'Set starting place',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              )),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      NotificationBellButton(
                        repo: widget.repo,
                        iconColor: Colors.white,
                      ),
                    ],
                  ),
                ),

                // Main Content: Hero Landing (Image 6) or Active Chat Thread
                Expanded(
                  child: AnimatedSwitcher(
                    duration:
                        LakbayMotion.of(context, LakbayMotion.standard),
                    switchInCurve: LakbayMotion.enter,
                    switchOutCurve: LakbayMotion.exit,
                    child: KeyedSubtree(
                      key: ValueKey(isLanding ? 'landing' : 'thread'),
                      child: isLanding
                          ? _buildHeroLanding(context, backdrop)
                          : _buildActiveChatThread(context, messages),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
        );
      },
    );
  }

  void _showVoicePromptFallbackSheet(BuildContext context) {
    final promptCtrl = TextEditingController();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 20,
          bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Tell Lakbay+ your Davao plans',
              style: TextStyle(
                fontFamily: 'FigGrotesk',
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: LakbayColors.tealDeep,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Voice dictation is unavailable in this browser session. Type or pick a quick Davao prompt below:',
              style: TextStyle(fontSize: 13, color: LakbayColors.textSecondary),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: promptCtrl,
              autofocus: true,
              decoration: InputDecoration(
                hintText: 'Tell Lakbay AI what you like',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onSubmitted: (val) {
                if (val.trim().isNotEmpty) {
                  Navigator.of(ctx).pop();
                  _handleSend(val.trim());
                }
              },
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                // Quick starts come from the catalog's preference groups.
                for (final group in widget.repo.preferenceGroups)
                  ActionChip(
                    label: Text(group.label),
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      _handleSend('I like ${group.label.toLowerCase()}');
                    },
                  ),
              ],
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () {
                final text = promptCtrl.text.trim();
                if (text.isEmpty) return;
                Navigator.of(ctx).pop();
                _handleSend(text);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: LakbayColors.primary,
                foregroundColor: Colors.white,
              ),
              child: const Text('Plan my trip'),
            ),
          ],
        ),
      ),
    );
  }

  List<PopupMenuEntry<String>> _buildFilterAndOriginMenuItems({
    bool includeThreadActions = false,
  }) {
    Widget row(IconData? icon, String label, {Color? iconColor}) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 22,
            child: icon == null
                ? null
                : Icon(
                    icon,
                    size: 17,
                    color: iconColor ?? LakbayColors.textSecondary,
                  ),
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      );
    }

    return [
      if (includeThreadActions && widget.repo.categoryFacets.isNotEmpty)
        PopupMenuItem(
          value: 'categories',
          child: row(Icons.category_outlined, 'Browse categories'),
        ),
      PopupMenuItem(
        value: 'new_chat',
        child: row(Icons.add_comment_outlined, 'New chat'),
      ),
      PopupMenuItem(
        value: 'budget',
        child: row(
          widget.repo.strictBudgetFilter ? Icons.check_rounded : null,
          'Within budget',
          iconColor: LakbayColors.primary,
        ),
      ),
      PopupMenuItem(
        value: 'origin',
        child: row(Icons.place_outlined, 'Set starting place'),
      ),
    ];
  }

  Widget _buildHeroLanding(BuildContext context, BackdropItem backdrop) {
    final firstName = widget.repo.profile.firstName;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 110),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 12),
          // One calm headline; the composer below is the main thing on screen.
          Text(
            '${firstName.trim().isEmpty ? 'Hi there' : 'Hi ${firstName.trim()}'},\nwhere to next?',
            style: const TextStyle(
              fontFamily: 'FigGrotesk',
              fontSize: 28,
              fontWeight: FontWeight.w800,
              color: Colors.white,
              height: 1.15,
              letterSpacing: -0.5,
            ),
          ),
          const SizedBox(height: 18),

          // Rounded Prompt Card with `+` and `Plan it ->`
          Container(
            padding: const EdgeInsets.fromLTRB(18, 16, 14, 14),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.96),
              borderRadius: BorderRadius.circular(26),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.22),
                  blurRadius: 20,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Column(
              children: [
                TextField(
                  controller: _inputController,
                  minLines: 2,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted:
                      widget.repo.isAiTyping ? null : (_) => _handleSend(),
                  decoration: const InputDecoration(
                    hintText:
                        'Where to in Davao Region? Tell Lakbay+ your dates, budget and style...',
                    hintStyle: TextStyle(
                      color: LakbayColors.textSecondary,
                      fontSize: 15,
                      height: 1.35,
                    ),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    isDense: true,
                  ),
                ),
                if (_showEmptyHint)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Semantics(
                        liveRegion: true,
                        child: const Text(
                          'Type where you want to go, or tap one of the ideas below.',
                          key: ValueKey('plan-empty-hint'),
                          style: TextStyle(
                            color: LakbayColors.cocoaOrange,
                            fontSize: 12.5,
                            height: 1.3,
                          ),
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    PopupMenuButton<String>(
                      key: const ValueKey('composer-plus-menu'),
                      tooltip: 'More options',
                      style: IconButton.styleFrom(
                        minimumSize: const Size(48, 48),
                        padding: EdgeInsets.zero,
                      ),
                      icon: const Icon(
                        Icons.add_rounded,
                        color: LakbayColors.tealDeep,
                      ),
                      onSelected: (value) {
                        switch (value) {
                          case 'new_chat':
                            widget.repo.startNewChat();
                          case 'budget':
                            widget.repo.setStrictBudgetFilter(
                              !widget.repo.strictBudgetFilter,
                            );
                          case 'origin':
                            showOriginPickerSheet(context, widget.repo);
                        }
                      },
                      itemBuilder: (_) => _buildFilterAndOriginMenuItems(),
                    ),
                    // A filter that is on stays visible; one that is off does not
                    // take up room.
                    if (widget.repo.strictBudgetFilter)
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: InputChip(
                          key: const ValueKey('budget-chip'),
                          visualDensity: VisualDensity.standard,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          label: const Text(
                            'Within budget',
                            style: TextStyle(fontSize: 12),
                          ),
                          onDeleted: () =>
                              widget.repo.setStrictBudgetFilter(false),
                        ),
                      ),
                    const Spacer(),
                    IconButton(
                      key: const ValueKey('composer-mic'),
                      tooltip: _isListeningVoice ? 'Listening…' : 'Speak',
                      onPressed: () => _startVoice(context),
                      icon: Icon(
                        _isListeningVoice
                            ? Icons.graphic_eq_rounded
                            : Icons.mic_none_rounded,
                        color: _isListeningVoice
                            ? LakbayColors.primary
                            : LakbayColors.tealDeep,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: ElevatedButton(
                      onPressed: widget.repo.isAiTyping ? null : _handleSend,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: LakbayColors.primary,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 11,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                      ),
                      // Shrinks to fit when the phone's text is very large.
                      child: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Plan it',
                              maxLines: 1,
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                              ),
                            ),
                            SizedBox(width: 5),
                            Icon(Icons.arrow_forward_rounded, size: 16),
                          ],
                        ),
                      ),
                    ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),

          // Quick Suggestion Pills
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _HeroChip(
                label: 'Things to do in ${backdrop.place}',
                onTap: () => _handleSend(
                  'Show me places to visit around ${backdrop.place}',
                ),
              ),
              _HeroChip(
                label: 'Surprise me',
                onTap: () => _handleSend(
                  widget.repo.hasOrigin
                      ? 'Surprise me with places to visit near ${widget.repo.effectiveOriginLabel}'
                      : 'Surprise me with places to visit in the Davao Region',
                ),
              ),
            ],
          ),
          // Smart, context-aware starter trip briefs (horizontal scrollable strip)
          const SizedBox(height: 14),
          Builder(
            builder: (_) {
              final starterBriefs = AiChatChipHelper.buildStarterBriefs(
                catalogCities: widget.repo.allTrips
                    .map((e) => e.municipalityLabel)
                    .toSet()
                    .toList(),
                preferredVibes: widget.repo.selectedVibes.toList(),
                strictBudget: widget.repo.strictBudgetFilter,
              );
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (int idx = 0; idx < starterBriefs.length; idx++) ...[
                      if (idx > 0) const SizedBox(width: 10),
                      Builder(
                        builder: (_) {
                          final brief = starterBriefs[idx];
                          return InkWell(
                            onTap: widget.repo.isAiTyping
                                ? null
                                : () => _handleSend(brief.prompt),
                            borderRadius: BorderRadius.circular(18),
                            child: Container(
                              width: 210,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 11,
                              ),
                              decoration: BoxDecoration(
                                color:
                                    LakbayColors.tealDeep.withValues(alpha: 0.72),
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.24),
                                ),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    brief.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontFamily: 'FigGrotesk',
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    brief.subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color:
                                          Colors.white.withValues(alpha: 0.82),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
          if (widget.repo.categoryFacets.isNotEmpty) ...[
            const SizedBox(height: 16),
            _buildBrowseCategoriesStrip(context),
          ],
          if (widget.repo.originRegionNote != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                widget.repo.originRegionNote!,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: LakbayColors.tealDeep,
                ),
              ),
            ),
          ],

        ],
      ),
    );
  }

  /// Speaks a request: listens once, sends what was heard, or falls back to a
  /// typed prompt when the phone cannot listen.
  Future<void> _startVoice(BuildContext context) async {
    if (_isListeningVoice) return;
    if (_voiceInput.isSupported) {
      setState(() => _isListeningVoice = true);
      final transcript = await _voiceInput.listenOnce();
      if (!mounted) return;
      setState(() => _isListeningVoice = false);
      if (transcript != null && transcript.isNotEmpty) {
        _inputController.text = transcript;
        _handleSend(transcript);
        return;
      }
    }
    if (!context.mounted) return;
    _showVoicePromptFallbackSheet(context);
  }

  Widget _buildActiveChatThread(
    BuildContext context,
    List<ChatMessage> messages,
  ) {
    final hasActiveTimeline = widget.repo.chatMessages.isNotEmpty &&
        widget.repo.chatMessages.last.timeline != null;
    final latestAi =
        messages.where((m) => !m.isUser).lastOrNull;
    _syncRateLimitCountdown(messages.lastOrNull);
    final hasInlineChosenCard = latestAi != null &&
        widget.repo.chatPickCount > 0 &&
        latestAi.timeline == null &&
        latestAi.attachedTrip == null &&
        latestAi.aiOptions.isEmpty &&
        !latestAi.isError;
    return Column(
      children: [
        Expanded(
          child: ListView.builder(
            controller: _scrollController,
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
            itemCount: messages.length + (widget.repo.isAiTyping ? 1 : 0),
            itemBuilder: (context, index) {
              if (index == messages.length && widget.repo.isAiTyping) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: AnimatedSwitcher(
                    duration: LakbayMotion.of(context, LakbayMotion.standard),
                    switchInCurve: LakbayMotion.enter,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          LakbayGeneratingCard(
                            key: ValueKey(widget.repo.aiTypingStatus ?? 'typing'),
                            statusText: widget.repo.aiTypingStatus,
                          ),
                          if (!widget.repo.isSignedIn)
                            const Padding(
                              padding: EdgeInsets.only(top: 6, left: 4),
                              child: Text(
                                'Sign in to get notified if you leave while Lakbay builds your plan.',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: LakbayColors.textSecondary,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              }
              final message = messages[index];
              _knownMessageIds ??= {for (final m in messages) m.id};
              final bubble = _buildMessageBubble(context, message);
              if (_knownMessageIds!.contains(message.id)) return bubble;
              // New this build: enter after the messages before it, a beat apart.
              _knownMessageIds!.add(message.id);
              return LakbayEntrance(
                key: ValueKey('enter-${message.id}'),
                delay: message.isUser ? Duration.zero : LakbayMotion.stagger,
                child: bubble,
              );
            },
          ),
        ),
        if (widget.repo.chatPickCount > 0 &&
            !widget.repo.isAiTyping &&
            !hasInlineChosenCard &&
            !hasActiveTimeline)
          _buildPlanWithPicksBar(context),
        // Bottom Chat Input Bar (above floating nav bar). It drops down to
        // take the bar's place while the bar is hidden.
        ValueListenableBuilder<bool>(
          valueListenable: widget.repo.chatNavHidden,
          builder: (context, navHidden, child) {
            final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
            final dockToBottom = navHidden || keyboardOpen;
            return AnimatedContainer(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              margin: EdgeInsets.fromLTRB(
                14,
                4,
                14,
                dockToBottom ? 8 : 6,
              ),
              child: child,
            );
          },
          child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(28),
            border: Border.all(
              color: LakbayColors.cardBorder,
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.16),
                blurRadius: 14,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            children: [
              PopupMenuButton<String>(
                key: const ValueKey('chat-plus-menu'),
                tooltip: 'More options',
                style: IconButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  padding: EdgeInsets.zero,
                ),
                icon: const Icon(
                  Icons.add_rounded,
                  color: LakbayColors.tealDeep,
                ),
                onSelected: (value) {
                  switch (value) {
                    case 'categories':
                      _showCategoriesSheet(context);
                    case 'new_chat':
                      widget.repo.startNewChat();
                    case 'budget':
                      widget.repo.setStrictBudgetFilter(
                        !widget.repo.strictBudgetFilter,
                      );
                    case 'origin':
                      showOriginPickerSheet(context, widget.repo);
                  }
                },
                itemBuilder: (_) =>
                    _buildFilterAndOriginMenuItems(includeThreadActions: true),
              ),
              Expanded(
                child: TextField(
                  controller: _inputController,
                  focusNode: _inputFocus,
                  onSubmitted:
                      widget.repo.isAiTyping ? null : (_) => _handleSend(),
                  decoration: const InputDecoration(
                    constraints: BoxConstraints(minHeight: 48),
                    hintText:
                        'Plan a trip or ask about a place',
                    hintStyle: TextStyle(
                      fontSize: 13.5,
                      color: LakbayColors.textMuted,
                    ),
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 10,
                    ),
                    isDense: true,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Send',
                onPressed: widget.repo.isAiTyping ? null : _handleSend,
                style: IconButton.styleFrom(
                  backgroundColor: LakbayColors.primary,
                  foregroundColor: Colors.white,
                  // A round 44 dp button: roomy enough to tap, and it sits
                  // inside the composer instead of touching its edge.
                  fixedSize: const Size(44, 44),
                  shape: const CircleBorder(),
                ),
                icon: const Icon(Icons.arrow_upward_rounded, size: 20),
              ),
            ],
          ),
          ),
        ),
      ],
    );
  }

  /// The category chips, for the chat's + menu (they no longer sit above
  /// the composer while a reply is being read).
  void _showCategoriesSheet(BuildContext context) {
    final categories = widget.repo.categoryFacets;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Browse by category',
              style: TextStyle(
                fontFamily: 'FigGrotesk',
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: LakbayColors.tealDeep,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final cat in categories)
                  ActionChip(
                    label: Text(cat.label),
                    onPressed: () {
                      Navigator.of(sheetContext).pop();
                      widget.repo.browseCategoryInChat(cat);
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChatHistoryDrawer(BuildContext context) {
    final query = _drawerSearchController.text.trim().toLowerCase();
    final sessions = widget.repo.chatSessions.where((s) {
      if (query.isEmpty) return true;
      return s.title.toLowerCase().contains(query);
    }).toList();

    final today = sessions.where((s) => s.groupLabel == 'Today').toList();
    final yesterday =
        sessions.where((s) => s.groupLabel != 'Today').toList();

    return Drawer(
      backgroundColor: LakbayColors.canvasBg,
      width: MediaQuery.of(context).size.width * 0.80,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 12),
              child: LakbayBrandWordmark(fontSize: 24),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(color: LakbayColors.cardBorder),
                ),
                child: TextField(
                  controller: _drawerSearchController,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    icon: Icon(Icons.search_rounded,
                        color: LakbayColors.textSecondary),
                    hintText: 'Search chats',
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton.icon(
                  key: const ValueKey('drawer-new-chat'),
                  onPressed: () {
                    widget.repo.startNewChat();
                    Navigator.of(context).pop();
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: LakbayColors.tealDeep,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(24),
                    ),
                  ),
                  icon: const Icon(Icons.add_rounded, size: 20),
                  label: const Text(
                    'New chat',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  if (today.isNotEmpty) ...[
                    const Padding(
                      padding: EdgeInsets.fromLTRB(10, 6, 10, 6),
                      child: Text(
                        'Today',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: LakbayColors.textSecondary,
                        ),
                      ),
                    ),
                    for (final s in today) _buildDrawerSessionTile(context, s),
                  ],
                  if (yesterday.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(10, 6, 10, 6),
                      child: Text(
                        'Yesterday',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: LakbayColors.textSecondary,
                        ),
                      ),
                    ),
                    for (final s in yesterday)
                      _buildDrawerSessionTile(context, s),
                  ],
                ],
              ),
            ),
            if (_lastDeleted != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Material(
                  color: LakbayColors.tealDeep,
                  borderRadius: BorderRadius.circular(14),
                  child: Padding(
                    padding: const EdgeInsets.only(left: 14),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Chat deleted',
                            style: TextStyle(color: Colors.white),
                          ),
                        ),
                        TextButton(
                          key: const ValueKey('undo-delete'),
                          onPressed: _undoDelete,
                          child: const Text(
                            'Undo',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            const Divider(height: 1, color: LakbayColors.cardBorder),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      key: const ValueKey('drawer-profile'),
                      borderRadius: BorderRadius.circular(16),
                      onTap: () {
                        Navigator.of(context).pop();
                        widget.repo.setActiveNavIndex(4);
                      },
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Row(
                          children: [
                            UserAvatar(
                              imageUrl: widget.repo.profile.avatarUrl,
                              initials: widget.repo.profile.initials,
                              size: 44,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    widget.repo.profile.fullName.isEmpty
                                        ? 'Your profile'
                                        : widget.repo.profile.fullName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 14.5,
                                      color: LakbayColors.tealDeep,
                                    ),
                                  ),
                                  if (widget.repo.profile.username.isNotEmpty)
                                    Text(
                                      '@${widget.repo.profile.username}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        color: LakbayColors.textSecondary,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('drawer-clear-all'),
                    tooltip: 'Clear all chats',
                    onPressed: () => _confirmClearAllChats(context),
                    icon: const Icon(
                      Icons.delete_sweep_outlined,
                      color: LakbayColors.textSecondary,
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

  // The last deleted chat, offered back inside the drawer (a snackbar would sit
  // under the drawer's dark overlay, where its Undo cannot be tapped).
  ({ChatSession session, int index})? _lastDeleted;
  Timer? _undoTimer;
  Timer? _rateLimitCountdownTimer;
  String? _countdownMessageId;
  int _countdownRemaining = 0;
  String? _cancelledCountdownMessageId;

  void _cancelRateLimitCountdown({String? suppressMessageId}) {
    _rateLimitCountdownTimer?.cancel();
    _rateLimitCountdownTimer = null;
    _countdownMessageId = null;
    _countdownRemaining = 0;
    if (suppressMessageId != null) {
      _cancelledCountdownMessageId = suppressMessageId;
    }
  }

  void _syncRateLimitCountdown(ChatMessage? latest) {
    final eligible = latest != null &&
        latest.isError &&
        latest.retryText != null &&
        (latest.retryAfterSeconds ?? 0) > 0 &&
        latest.id != _cancelledCountdownMessageId &&
        !widget.repo.isAiTyping;
    if (!eligible) {
      if (_rateLimitCountdownTimer != null || _countdownMessageId != null) {
        _cancelRateLimitCountdown();
      }
      return;
    }
    if (_countdownMessageId == latest.id && _rateLimitCountdownTimer != null) {
      return;
    }
    _rateLimitCountdownTimer?.cancel();
    _countdownMessageId = latest.id;
    _countdownRemaining = latest.retryAfterSeconds!.clamp(1, 120);
    _rateLimitCountdownTimer = Timer.periodic(
      const Duration(seconds: 1),
      (timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        if (_countdownRemaining <= 1) {
          final target = latest;
          timer.cancel();
          setState(() {
            _rateLimitCountdownTimer = null;
            _countdownMessageId = null;
            _countdownRemaining = 0;
            _cancelledCountdownMessageId = target.id;
          });
          _retryChatError(target);
          return;
        }
        setState(() {
          _countdownRemaining -= 1;
        });
      },
    );
  }

  void _deleteChat(BuildContext context, ChatSession session) {
    final removed = widget.repo.deleteChatSession(session.id);
    if (removed == null) return;
    _undoTimer?.cancel();
    setState(() => _lastDeleted = removed);
    _undoTimer = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => _lastDeleted = null);
    });
  }

  void _undoDelete() {
    final removed = _lastDeleted;
    if (removed == null) return;
    _undoTimer?.cancel();
    setState(() => _lastDeleted = null);
    widget.repo.restoreChatSession(removed.session, removed.index);
  }

  Future<void> _confirmClearAllChats(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear all chats?'),
        content: const Text(
          'This removes every chat from this phone. It cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const ValueKey('confirm-clear-all'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Clear all'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    widget.repo.clearChatHistory();
    if (context.mounted) Navigator.of(context).pop();
  }

  Widget _buildDrawerSessionTile(BuildContext context, ChatSession session) {
    final isSelected = session.id == widget.repo.activeChatId;
    return Dismissible(
      key: ValueKey('chat-tile-${session.id}'),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        decoration: BoxDecoration(
          color: Colors.red.shade600,
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Icon(Icons.delete_outline_rounded, color: Colors.white),
      ),
      onDismissed: (_) => _deleteChat(context, session),
      child: _drawerTile(context, session, isSelected),
    );
  }

  Widget _drawerTile(
    BuildContext context,
    ChatSession session,
    bool isSelected,
  ) {
    return ListTile(
      selected: isSelected,
      selectedTileColor: LakbayColors.primaryLight.withValues(alpha: 0.45),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      leading: Icon(
        session.isTrip ? Icons.map_outlined : Icons.chat_bubble_outline_rounded,
        color: LakbayColors.tealDeep,
        size: 20,
      ),
      title: Text(
        session.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
          color: LakbayColors.tealDeep,
          fontSize: 14.5,
        ),
      ),
      onTap: () {
        widget.repo.selectChatSession(session.id);
        Navigator.of(context).pop();
      },
    );
  }

  Widget _buildMessageBubble(BuildContext context, ChatMessage msg) {
    if (msg.isUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(bottom: 14, left: 48),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: const BoxDecoration(
            gradient: LakbayColors.brandGradient,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(20),
              topRight: Radius.circular(20),
              bottomLeft: Radius.circular(20),
              bottomRight: Radius.circular(4),
            ),
          ),
          child: Text(
            msg.text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      );
    }

    final latestAiMessageId = widget.repo.chatMessages
        .where((m) => !m.isUser)
        .lastOrNull
        ?.id;
    final isLatestMessage = widget.repo.chatMessages.isNotEmpty &&
        widget.repo.chatMessages.last.id == msg.id;
    final isLatestAiMessage = msg.id == latestAiMessageId;
    final chosenPlaces = widget.repo.tripBuilderStops
        .where((s) => s.apiDestinationId != null)
        .toList();
    final hasItineraryCard = msg.timeline != null ||
        msg.attachedTrip != null ||
        msg.aiOptions.isNotEmpty;
    final prevUserText = _precedingUserMessageText(msg) ?? '';
    final isExplicitBrowse = msg.id.startsWith('cat_') ||
        RegExp(
          r'\b(more\s+places|other\s+places|another\s+place|add\s+(?:more|another)|show\s+(?:me\s+)?(?:more|other|beaches|waterfalls|resorts|cafes|parks|museums|mountains)|find\s+(?:me\s+)?(?:more|other)|recommend\s+(?:more|other)|browse)\b',
          caseSensitive: false,
        ).hasMatch(prevUserText);
    final showRecommendations = !hasItineraryCard &&
        !msg.isError &&
        msg.recommendedPlaces.isNotEmpty &&
        (chosenPlaces.isEmpty ||
            (isLatestAiMessage &&
                isExplicitBrowse &&
                !msg.recommendedPlaces.any(
                  (r) => widget.repo.isInTripBuilder(
                    widget.repo.resolveExploreTripForRecommendation(r).id,
                  ),
                )));
    final showChosenPlaces = isLatestAiMessage &&
        !hasItineraryCard &&
        !msg.isError &&
        chosenPlaces.isNotEmpty;
    final showPriorities =
        msg.offerPriorities && !_dismissedPriorityMsgIds.contains(msg.id);
    final isSafeFallback = !msg.isError &&
        AiChatChipHelper.isSafeUpdateFallbackMessage(msg.text);
    final fallbackRetryText = isSafeFallback && isLatestMessage
        ? _precedingUserMessageText(msg)
        : null;
    final missingDetail = isLatestMessage &&
            !widget.repo.isAiTyping &&
            msg.askNext == null &&
            msg.suggestedReplies.isEmpty &&
            !msg.isError &&
            !isSafeFallback &&
            msg.recommendedPlaces.isEmpty &&
            msg.aiOptions.isEmpty &&
            msg.timeline == null &&
            msg.attachedTrip == null
        ? AiChatChipHelper.inferMissingDetailFromState(
            widget.repo.planningStateView,
            hasNatureInterest: _hasNatureInterest(),
          )
        : null;
    final freeQuickChips = missingDetail == null
        ? const <AiChatStructuredChip>[]
        : AiChatChipHelper.buildFreeQuestionQuickChips(
            missingDetail,
            widget.repo.planningStateView,
          );

    return Padding(
      padding: const EdgeInsets.only(bottom: 16, right: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: LakbayAvatar(size: 34),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.97),
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(6),
                      topRight: Radius.circular(20),
                      bottomLeft: Radius.circular(20),
                      bottomRight: Radius.circular(20),
                    ),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.85),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: LakbayColors.tealDeep.withValues(alpha: 0.14),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                        Text(
                          msg.text
                              .replaceAll('\u2011', '-')
                              .replaceAll('\u202f', ' ')
                              .replaceAll('**', ''),
                          style: const TextStyle(
                            color: LakbayColors.textPrimary,
                            fontSize: 14,
                            height: 1.48,
                          ),
                        ),
                      if (showChosenPlaces) ...[
                        const SizedBox(height: 8),
                        _buildChosenPlacesSection(context, chosenPlaces),
                      ],
                      if (showRecommendations) ...[
                        const SizedBox(height: 12),
                        _buildRecommendedPlacesPicker(
                          context,
                          msg.recommendedPlaces,
                        ),
                      ],
                      if (msg.timeline != null && msg.attachedTrip != null) ...[
                        const SizedBox(height: 12),
                        KeyedSubtree(
                          key: const ValueKey('timeline-card'),
                          child: _buildUnifiedTimelineTripCard(
                            context,
                            msg.attachedTrip!,
                            msg.timeline!,
                          ),
                        ),
                      ] else if (msg.timeline != null) ...[
                        const SizedBox(height: 12),
                        TimelineCard(
                          timeline: msg.timeline!,
                          repo: widget.repo,
                          trip: msg.attachedTrip,
                          onOpenTrip: msg.attachedTrip == null
                              ? null
                              : () => _openTrip(context, msg.attachedTrip!),
                        ),
                      ] else if (msg.aiOptions.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        _buildAiOptionsPicker(context, msg.aiOptions),
                      ] else if (msg.attachedTrip != null) ...[
                        const SizedBox(height: 12),
                        _buildAttachedTripCard(context, msg.attachedTrip!),
                      ],
                      if (msg.isError) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            if (msg.errorCode == 'planning_over_budget') ...[
                              ActionChip(
                                avatar: const Icon(
                                  Icons.trending_up_rounded,
                                  size: 16,
                                ),
                                label: const Text('Raise budget'),
                                onPressed: () =>
                                    _showRaiseBudgetDialog(context),
                              ),
                              if (widget.repo.chatPickCount > 1)
                                ActionChip(
                                  avatar: const Icon(
                                    Icons.remove_circle_outline_rounded,
                                    size: 16,
                                  ),
                                  label: const Text('Remove a place'),
                                  onPressed: () =>
                                      _showRemovePickSheet(context),
                                ),
                            ],
                            if (msg.retryText != null &&
                                _countdownMessageId == msg.id &&
                                _countdownRemaining > 0) ...[
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Text(
                                  'Retrying automatically in ${_countdownRemaining}s...',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                                ),
                              ),
                              ActionChip(
                                avatar: const Icon(
                                  Icons.refresh_rounded,
                                  size: 16,
                                ),
                                label: const Text('Retry now'),
                                onPressed: () {
                                  _cancelRateLimitCountdown(
                                    suppressMessageId: msg.id,
                                  );
                                  _retryChatError(msg);
                                },
                              ),
                              ActionChip(
                                avatar: const Icon(
                                  Icons.close_rounded,
                                  size: 16,
                                ),
                                label: const Text('Cancel auto-retry'),
                                onPressed: () => setState(
                                  () => _cancelRateLimitCountdown(
                                    suppressMessageId: msg.id,
                                  ),
                                ),
                              ),
                            ] else if (msg.retryText != null)
                              ActionChip(
                                avatar: const Icon(
                                  Icons.refresh_rounded,
                                  size: 16,
                                ),
                                label: const Text('Try again'),
                                onPressed: () => _retryChatError(msg),
                              )
                            else if (widget.repo.canRetryUpdate(msg.id))
                              ActionChip(
                                avatar: const Icon(
                                  Icons.refresh_rounded,
                                  size: 16,
                                ),
                                label: const Text('Try again'),
                                onPressed: () =>
                                    widget.repo.retryUpdate(msg.id),
                              ),
                            if (isLatestMessage &&
                                widget.repo.chatPickCount > 0 &&
                                msg.errorCode != 'planning_over_budget')
                              ActionChip(
                                avatar: const Icon(
                                  Icons.route_outlined,
                                  size: 16,
                                ),
                                label: const Text('Plan from my picks (no AI)'),
                                onPressed: () => widget.repo
                                    .buildCatalogRouteFromCurrentPicks(),
                              ),
                          ],
                        ),
                      ],
                      if (fallbackRetryText != null &&
                          !widget.repo.isAiTyping) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            ActionChip(
                              avatar: const Icon(
                                Icons.refresh_rounded,
                                size: 16,
                              ),
                              label: const Text('Try again'),
                              onPressed: () => _handleSend(fallbackRetryText),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
          if ((msg.askNext != null || showPriorities) &&
              !widget.repo.isAiTyping &&
              isLatestMessage) ...[
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.only(left: 42, right: 6),
              child: Container(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                decoration: BoxDecoration(
                  color: LakbayColors.tealDeep.withValues(alpha: 0.78),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.20),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_askNextPromptLabel(msg.askNext, showPriorities)
                        case final promptLabel?) ...[
                      Text(
                        promptLabel,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.94),
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.1,
                        ),
                      ),
                      const SizedBox(height: 4),
                    ],
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: _buildAnswerChips(context, msg),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (msg.suggestedReplies.isNotEmpty &&
              isLatestMessage &&
              !widget.repo.isAiTyping &&
              msg.askNext == null) ...[
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(left: 30, right: 12),
              child: Row(
                children: [
                  for (int idx = 0;
                      idx < msg.suggestedReplies.take(4).length;
                      idx++) ...[
                    if (idx > 0) const SizedBox(width: 8),
                    ActionChip(
                      onPressed: () =>
                          _handleSuggestedReplyTap(msg.suggestedReplies[idx]),
                      backgroundColor:
                          LakbayColors.tealDeep.withValues(alpha: 0.72),
                      side: BorderSide(
                        color: Colors.white.withValues(alpha: 0.34),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                      label: Text(
                        msg.suggestedReplies[idx],
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ] else if (freeQuickChips.isNotEmpty) ...[
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(left: 30, right: 12),
              child: Row(
                children: [
                  for (int idx = 0; idx < freeQuickChips.length; idx++) ...[
                    if (idx > 0) const SizedBox(width: 8),
                    ActionChip(
                      onPressed: () {
                        if (widget.repo.isAiTyping) return;
                        final chip = freeQuickChips[idx];
                        widget.repo.answerChatDetail(
                          chip.field,
                          chip.value,
                          chip.messageLabel,
                        );
                      },
                      backgroundColor:
                          LakbayColors.primary.withValues(alpha: 0.92),
                      side: BorderSide.none,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                      label: Text(
                        freeQuickChips[idx].label,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Horizontal row of live category chips that browse the catalog with no AI.
  Widget _buildBrowseCategoriesStrip(
    BuildContext context, {
    bool compact = false,
  }) {
    final categories = widget.repo.categoryFacets;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: compact ? 16 : 2),
          child: const Text(
            'Browse by category',
            style: TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
            ),
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 36,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: compact ? 16 : 0),
            itemCount: categories.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final cat = categories[index];
              return ActionChip(
                visualDensity: VisualDensity.standard,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                backgroundColor: Colors.white.withValues(alpha: 0.92),
                side: const BorderSide(color: Color(0x330B3C49)),
                label: Text(
                  cat.label,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: LakbayColors.tealDeep,
                  ),
                ),
                onPressed: () => widget.repo.browseCategoryInChat(cat),
              );
            },
          ),
        ),
      ],
    );
  }

  /// The places picked so far, and the one action that plans from them.
  Widget _buildPlanWithPicksBar(BuildContext context) {
    final count = widget.repo.chatPickCount;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: LakbayColors.primary),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '$count of ${TravelRepository.maxChatPicks} places picked',
              style: const TextStyle(
                color: LakbayColors.tealDeep,
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
            ),
          ),
          ElevatedButton(
            onPressed: widget.repo.isAiTyping
                ? null
                : () => _startPreflightAndPlan(context),
            style: ElevatedButton.styleFrom(
              backgroundColor: LakbayColors.primary,
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 48),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            ),
            child: Text(
              count == 1 ? 'Plan with 1 pick' : 'Plan with $count picks',
              style: const TextStyle(fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
  }

  bool _hasNatureInterest() {
    final raw = widget.repo.planningStateView['interests'];
    if (raw is! List || raw.isEmpty) return false;
    final natureKeys = <String>{'nature_attractions'};
    for (final group in widget.repo.preferenceGroups) {
      if (group.key == 'nature_attractions') {
        for (final sub in group.subtypes) {
          natureKeys.add(sub.key);
        }
      }
    }
    return raw.any((e) => natureKeys.contains(e.toString()));
  }

  String? _precedingUserMessageText(ChatMessage msg) {
    final messages = widget.repo.chatMessages;
    final idx = messages.indexWhere((m) => m.id == msg.id);
    if (idx <= 0) return null;
    for (var i = idx - 1; i >= 0; i--) {
      final candidate = messages[i];
      if (candidate.isUser && candidate.text.trim().isNotEmpty) {
        return candidate.text;
      }
    }
    return null;
  }

  void _handleSuggestedReplyTap(String reply) {
    if (widget.repo.isAiTyping) return;
    final missing = AiChatChipHelper.inferMissingDetailFromState(
      widget.repo.planningStateView,
      hasNatureInterest: _hasNatureInterest(),
    );
    final resolved = AiChatChipHelper.resolveSuggestedReplyDetail(
      reply,
      missing,
      widget.repo.planningStateView,
    );
    if (resolved != null) {
      widget.repo.answerChatDetail(
        resolved.field,
        resolved.value,
        resolved.messageLabel,
      );
      return;
    }
    _handleSend(reply);
  }

  Future<void> _pickStartDate(BuildContext context) async {
    if (widget.repo.isAiTyping) return;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: today,
      firstDate: today,
      lastDate: today.add(const Duration(days: 365)),
    );
    if (picked == null || !mounted) return;
    final iso = AiChatChipHelper.formatIsoDate(picked);
    final label = AiChatChipHelper.formatReadableDate(picked);
    await widget.repo.answerChatDetail('travel_start_date', iso, label);
  }

  /// Answer buttons for the detail the AI asked about, under its latest reply.
  List<Widget> _buildAnswerChips(BuildContext context, ChatMessage msg) {
    final repo = widget.repo;
    final chips = <(String, VoidCallback)>[];
    switch (msg.askNext) {
      case 'activity_level':
        for (final (value, label) in const [
          ('easy', 'Easy'),
          ('moderate', 'Moderate'),
          ('challenging', 'Challenging'),
        ]) {
          chips.add((label, () => repo.answerChatDetail('activity_level', value, label)));
        }
      case 'prefers_quiet':
        chips.add(('Quiet places', () => repo.answerChatDetail('prefers_quiet', true, 'Quiet places')));
        chips.add(('Popular is fine', () => repo.answerChatDetail('prefers_quiet', false, 'Popular is fine')));
      case 'travel_start_date':
        for (final chip in AiChatChipHelper.buildStartDateChips()) {
          chips.add((
            chip.label,
            () => repo.answerChatDetail(chip.field, chip.value, chip.messageLabel),
          ));
        }
        chips.add(('Pick a date', () => _pickStartDate(context)));
    }
    if (msg.offerPriorities && !_dismissedPriorityMsgIds.contains(msg.id)) {
      chips.add(('What matters most?', () => _askPriorities(context, msg.id)));
    }
    final state = repo.planningStateView;
    final hasCoreSlots = (state['day_count'] ?? state['duration_days']) != null &&
        state['traveler_count'] != null &&
        (state['total_budget'] != null ||
            state['budget_php'] != null ||
            state['budget_tier'] != null);
    final isNatureFollowUp = msg.askNext == 'travel_start_date';
    final canFastForward = isNatureFollowUp && repo.chatPickCount > 0 && hasCoreSlots;
    return [
      for (final (label, onTap) in chips)
        ActionChip(
          onPressed: onTap,
          backgroundColor: LakbayColors.primary.withValues(alpha: 0.9),
          side: BorderSide.none,
          label: Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      if (canFastForward)
        ActionChip(
          onPressed: repo.isAiTyping
              ? null
              : () => _startPreflightAndPlan(context),
          backgroundColor: LakbayColors.tealDeep,
          side: BorderSide.none,
          avatar: const Icon(
            Icons.auto_awesome_rounded,
            size: 15,
            color: Colors.white,
          ),
          label: const Text(
            'Build itinerary now',
            style: TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
    ];
  }

  static const _priorityLabels = {
    'scenery': 'Scenery',
    'short_travel': 'Short travel',
    'low_cost': 'Low cost',
    'easy_trail': 'Easy trail',
    'good_weather': 'Good weather',
    'quiet': 'Quiet',
  };

  /// Pick up to three priorities; the order you tap them is their rank.
  Future<void> _askPriorities(BuildContext context, String msgId) async {
    final order = <String>[];
    final result = await showModalBottomSheet<List<String>>(
      context: context,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheet) => Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'What matters most?',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
              ),
              const SizedBox(height: 4),
              const Text(
                'Tap up to 3, most important first.',
                style: TextStyle(color: LakbayColors.textSecondary),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in _priorityLabels.entries)
                    FilterChip(
                      selected: order.contains(entry.key),
                      label: Text(
                        order.contains(entry.key)
                            ? '${order.indexOf(entry.key) + 1}. ${entry.value}'
                            : entry.value,
                      ),
                      onSelected: (on) => setSheet(() {
                        if (!on) {
                          order.remove(entry.key);
                        } else if (order.length < 3) {
                          order.add(entry.key);
                        }
                      }),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  TextButton(
                    onPressed: () =>
                        Navigator.of(sheetContext).pop(const <String>[]),
                    child: const Text('Skip'),
                  ),
                  const Spacer(),
                  ElevatedButton(
                    onPressed: order.isEmpty
                        ? null
                        : () => Navigator.of(sheetContext).pop(List.of(order)),
                    child: const Text('Apply'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (result == null) return;
    if (result.isEmpty && mounted) {
      setState(() => _dismissedPriorityMsgIds.add(msgId));
    }
    final label = result.isEmpty
        ? 'Skip'
        : 'What matters most to me: ${result.map((k) => _priorityLabels[k]).join(', ')}';
    await widget.repo.answerChatPriorities(result, label);
  }

  TopPlaceRecommendation? _findMatchedRecForStop(ExploreTrip stop) {
    final targetName = stop.title.trim().toLowerCase();
    for (final m in widget.repo.chatMessages.reversed) {
      for (final rec in m.recommendedPlaces) {
        if ((stop.apiDestinationId != null &&
                rec.destinationId == stop.apiDestinationId) ||
            rec.name.trim().toLowerCase() == targetName) {
          return rec;
        }
      }
    }
    return null;
  }

  Future<void> _showMorePlacesCategorySheet(BuildContext context) async {
    final categories = widget.repo.categoryFacets;
    if (categories.isEmpty) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Browse another category',
                style: TextStyle(
                  fontFamily: 'FigGrotesk',
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: LakbayColors.tealDeep,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final cat in categories)
                    ActionChip(
                      label: Text(cat.label),
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        widget.repo.browseCategoryInChat(cat);
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildChosenPlacesSection(
    BuildContext context,
    List<ExploreTrip> chosenPlaces,
  ) {
    final pairs = [
      for (final stop in chosenPlaces)
        (stop: stop, rec: _findMatchedRecForStop(stop)),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.check_circle_rounded,
                    size: 16,
                    color: LakbayColors.primary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    chosenPlaces.length == 1
                        ? 'Chosen place'
                        : 'Chosen places (${chosenPlaces.length})',
                    style: const TextStyle(
                      fontFamily: 'FigGrotesk',
                      fontWeight: FontWeight.w700,
                      fontSize: 13.5,
                      color: LakbayColors.tealDeep,
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.repo.categoryFacets.isNotEmpty) ...[
                    TextButton(
                      onPressed: () => _showMorePlacesCategorySheet(context),
                      style: TextButton.styleFrom(
                        foregroundColor: LakbayColors.primaryDark,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        minimumSize: const Size(0, 48),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text(
                        '+ More',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                  LakbayTapScale(
                    child: FilledButton(
                      onPressed: widget.repo.isAiTyping
                          ? null
                          : () => _startPreflightAndPlan(context),
                      style: FilledButton.styleFrom(
                        backgroundColor: LakbayColors.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        minimumSize: const Size(0, 48),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      child: Text('Plan (${chosenPlaces.length})'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (context, constraints) {
            final cardWidth = pairs.length == 1
                ? constraints.maxWidth
                : (constraints.maxWidth * 0.90).clamp(254.0, 316.0);
            final textScale =
                MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 2.0);
            const baseHeight = 138.0;
            return SizedBox(
              height: baseHeight + (textScale - 1.0) * 76,
              child: ListView.separated(
                key: const ValueKey('chosen-place-carousel'),
                scrollDirection: Axis.horizontal,
                physics: pairs.length == 1
                    ? const NeverScrollableScrollPhysics()
                    : const BouncingScrollPhysics(),
                itemCount: pairs.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (context, index) => _buildCompactChosenPlaceCard(
                  context,
                  resolved: pairs[index].stop,
                  recommendation: pairs[index].rec,
                  width: cardWidth,
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildCompactChosenPlaceCard(
    BuildContext context, {
    required ExploreTrip resolved,
    TopPlaceRecommendation? recommendation,
    required double width,
  }) {
    final placeName = recommendation?.name ?? resolved.title;
    final categoryLabel = (recommendation?.category?.trim().isNotEmpty ?? false)
        ? recommendation!.category!.trim()
        : resolved.tag;
    final districtLabel = (recommendation?.district?.trim().isNotEmpty ?? false)
        ? recommendation!.district!.trim()
        : resolved.municipalityLabel;
    final infoLine = [
      if (districtLabel.isNotEmpty) districtLabel,
      if (recommendation?.travelMinutes != null)
        widget.repo.travelTimeLabel(recommendation!.travelMinutes!)
      else if (resolved.stayDurationLabel != null)
        'Visit: ${resolved.stayDurationLabel!}',
    ].join(' • ');
    final price = recommendation != null
        ? (_priceLine(recommendation.reasons) ?? _explorePriceLine(resolved))
        : _explorePriceLine(resolved);
    final networkImg = (recommendation?.imageUrl != null &&
            recommendation!.imageUrl!.startsWith('http'))
        ? recommendation.imageUrl
        : (resolved.hasRemoteThumbnail ? resolved.thumbnailUrl : null);
    VoidCallback? openCard;

    return OpenContainer<void>(
      key: ValueKey('chosen-open-$placeName'),
      transitionType: ContainerTransitionType.fadeThrough,
      transitionDuration: LakbayMotion.of(context, LakbayMotion.container),
      tappable: false,
      closedElevation: 0,
      openElevation: 0,
      closedColor: Colors.transparent,
      middleColor: LakbayColors.canvasBg,
      closedShape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(16)),
      ),
      openBuilder: (context, _) => TripDetailScreen(
        trip: widget.repo.buildDetailedItineraryFromExplore(resolved),
        repo: widget.repo,
      ),
      closedBuilder: (context, openContainer) {
        openCard = openContainer;
        return LakbayTapScale(
          pressedScale: 0.985,
          child: Container(
            key: ValueKey('chosen-place-card-$placeName'),
            width: width,
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 7),
            decoration: BoxDecoration(
              color: LakbayColors.primarySoft.withValues(alpha: 0.65),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: LakbayColors.primary.withValues(alpha: 0.45),
                width: 1.2,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: SizedBox(
                          width: 62,
                          height: 62,
                          child: LakbayNetworkOrAssetImage(
                            networkUrl: networkImg,
                            assetPath: resolved.localAssetPath,
                            category: resolved.tag,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              placeName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: 'FigGrotesk',
                                fontWeight: FontWeight.w700,
                                fontSize: 13.8,
                                height: 1.2,
                                color: LakbayColors.tealDeep,
                              ),
                            ),
                            if (infoLine.isNotEmpty ||
                                (categoryLabel != null &&
                                    categoryLabel.isNotEmpty)) ...[
                              const SizedBox(height: 4),
                              Row(
                                children: [
                                  if (categoryLabel != null &&
                                      categoryLabel.isNotEmpty) ...[
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: LakbayColors.primaryLight,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        categoryLabel,
                                        style: const TextStyle(
                                          color: LakbayColors.tealDeep,
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    if (infoLine.isNotEmpty)
                                      const SizedBox(width: 5),
                                  ],
                                  if (infoLine.isNotEmpty)
                                    Expanded(
                                      child: Text(
                                        infoLine,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: LakbayColors.textSecondary,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                            if (price != null) ...[
                              const SizedBox(height: 3),
                              Text(
                                price,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: LakbayColors.tealDeep,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(
                  height: 7,
                  thickness: 1,
                  color: LakbayColors.cardBorder.withValues(alpha: 0.55),
                ),
                Row(
                  children: [
                    if (recommendation != null &&
                        recommendation.reasons.isNotEmpty)
                      Flexible(
                        child: TextButton(
                          key: ValueKey('why-$placeName'),
                          onPressed: () =>
                              _showWhyThisSheet(context, recommendation),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 2,
                            ),
                            minimumSize: const Size(0, 48),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: const Text(
                            'Why?',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    const Spacer(),
                    OutlinedButton(
                      onPressed: () => openCard?.call(),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        minimumSize: const Size(0, 48),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18),
                        ),
                        side: BorderSide(
                          color: LakbayColors.primary.withValues(alpha: 0.45),
                        ),
                      ),
                      child: const Text(
                        'View',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: () => widget.repo.toggleChatPick(resolved),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: LakbayColors.primaryLight,
                        foregroundColor: LakbayColors.tealDeep,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        minimumSize: const Size(0, 48),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18),
                          side: BorderSide(
                            color: LakbayColors.primary.withValues(alpha: 0.35),
                          ),
                        ),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.check_rounded, size: 13.5),
                          SizedBox(width: 4),
                          Text(
                            'Added',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildRecommendedPlacesPicker(
    BuildContext context,
    List<TopPlaceRecommendation> places,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Recommended places',
          style: TextStyle(
            fontFamily: 'FigGrotesk',
            fontWeight: FontWeight.w700,
            fontSize: 13.5,
            color: LakbayColors.tealDeep,
          ),
        ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, constraints) {
            // About four fifths of the answer, so the next card peeks in.
            final cardWidth = (constraints.maxWidth * 0.82).clamp(210.0, 300.0);
            // Larger text needs a taller card, or the buttons would be cut.
            final textScale =
                MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 2.0);
            return SizedBox(
              height: 308 + (textScale - 1.0) * 168,
              child: ListView.separated(
                key: const ValueKey('place-carousel'),
                scrollDirection: Axis.horizontal,
                itemCount: places.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (context, index) {
                  final place = places[index];
                  final resolved =
                      widget.repo.resolveExploreTripForRecommendation(place);
                  return _buildChatPlaceCard(
                    context,
                    resolved: resolved,
                    recommendation: place,
                    width: cardWidth,
                  );
                },
              ),
            );
          },
        ),
      ],
    );
  }

  /// The one line about cost: the server's own "Cost not listed" or price
  /// wording formatted cleanly for narrow horizontal cards.
  static String? _priceLine(List<String> reasons) {
    for (final reason in reasons) {
      final lower = reason.toLowerCase();
      if (lower.startsWith('cost') ||
          lower.contains('₱') ||
          lower.contains('budget') ||
          lower.contains('price')) {
        var compact = reason.trim();
        compact = compact.replaceFirst(
          RegExp(r'\s*\(catalog estimate\)\.?$', caseSensitive: false),
          '',
        );
        compact = compact.replaceFirstMapped(
          RegExp(
            r'^About\s+(₱[\d,]+(?:\.\d+)?)\s+per person$',
            caseSensitive: false,
          ),
          (m) => 'Est. ${m.group(1)} / person',
        );
        compact = compact.replaceFirstMapped(
          RegExp(
            r'^About\s+(₱[\d,]+(?:\.\d+)?)\s+per person,\s+within your .*$',
            caseSensitive: false,
          ),
          (m) => 'Est. ${m.group(1)} / person • Within budget',
        );
        return compact;
      }
    }
    return null;
  }

  static String? _explorePriceLine(ExploreTrip stop) {
    final fee = (stop.entranceFee ?? '').trim();
    if (fee.isNotEmpty) return fee;
    if ((stop.estimatedCostPhp ?? 0) > 0) {
      return 'Est. ₱${stop.estimatedCostPhp!.round()}';
    }
    return null;
  }

  Widget _buildChatPlaceCard(
    BuildContext context, {
    required ExploreTrip resolved,
    TopPlaceRecommendation? recommendation,
    required double width,
    bool showChosenBadge = false,
  }) {
    final isAdded = widget.repo.isInTripBuilder(resolved.id);
    // Set by the container each time the card is drawn; the View button uses
    // it so the card itself grows into the place screen.
    VoidCallback? openCard;
    final placeName = recommendation?.name ?? resolved.title;
    final categoryLabel = (recommendation?.category?.trim().isNotEmpty ?? false)
        ? recommendation!.category!.trim()
        : resolved.tag;
    final districtLabel = (recommendation?.district?.trim().isNotEmpty ?? false)
        ? recommendation!.district!.trim()
        : resolved.municipalityLabel;
    final infoLine = [
      if (districtLabel.isNotEmpty) districtLabel,
      if (recommendation?.travelMinutes != null)
        widget.repo.travelTimeLabel(recommendation!.travelMinutes!)
      else if (resolved.stayDurationLabel != null)
        'Visit: ${resolved.stayDurationLabel!}',
    ].join(' • ');
    final price = recommendation != null
        ? (_priceLine(recommendation.reasons) ?? _explorePriceLine(resolved))
        : _explorePriceLine(resolved);
    final networkImg = (recommendation?.imageUrl != null &&
            recommendation!.imageUrl!.startsWith('http'))
        ? recommendation.imageUrl
        : (resolved.hasRemoteThumbnail ? resolved.thumbnailUrl : null);

    return OpenContainer<void>(
      key: ValueKey(
        '${showChosenBadge ? 'chosen' : 'place'}-open-$placeName',
      ),
      transitionType: ContainerTransitionType.fadeThrough,
      transitionDuration: LakbayMotion.of(context, LakbayMotion.container),
      tappable: false,
      closedElevation: 0,
      openElevation: 0,
      closedColor: Colors.transparent,
      middleColor: LakbayColors.canvasBg,
      closedShape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(16)),
      ),
      openBuilder: (context, _) => TripDetailScreen(
        trip: widget.repo.buildDetailedItineraryFromExplore(resolved),
        repo: widget.repo,
      ),
      closedBuilder: (context, openContainer) {
        openCard = openContainer;
        return Container(
          key: ValueKey(
            '${showChosenBadge ? 'chosen-place' : 'place'}-card-$placeName',
          ),
          width: width,
          decoration: BoxDecoration(
            color: LakbayColors.canvasBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isAdded ? LakbayColors.primary : LakbayColors.cardBorder,
              width: showChosenBadge ? 1.5 : 1.0,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: 92,
                width: double.infinity,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    LakbayNetworkOrAssetImage(
                      networkUrl: networkImg,
                      assetPath: resolved.localAssetPath,
                      category: resolved.tag,
                    ),
                    if (categoryLabel != null && categoryLabel.isNotEmpty)
                      Positioned(
                        top: 8,
                        left: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: LakbayColors.tealDeep,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            categoryLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    if (showChosenBadge)
                      Positioned(
                        top: 8,
                        right: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: LakbayColors.primary,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.check_rounded,
                                size: 12,
                                color: Colors.white,
                              ),
                              SizedBox(width: 3),
                              Text(
                                'Chosen',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        placeName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: 'FigGrotesk',
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                          color: LakbayColors.tealDeep,
                        ),
                      ),
                      if (infoLine.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          infoLine,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: LakbayColors.textSecondary,
                          ),
                        ),
                      ],
                      if (price != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          price,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: (recommendation?.matchTier ?? 1) > 1
                                ? const Color(0xFFB45309)
                                : LakbayColors.tealDeep,
                          ),
                        ),
                      ],
                      if (recommendation != null &&
                          recommendation.reasons.isNotEmpty)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            key: ValueKey('why-$placeName'),
                            onPressed: () =>
                                _showWhyThisSheet(context, recommendation),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              minimumSize: const Size(0, 48),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Text(
                              'Why this?',
                              style: TextStyle(fontSize: 12.5),
                            ),
                          ),
                        ),
                      const Spacer(),
                      Row(
                        children: [
                          OutlinedButton(
                            onPressed: () => openCard?.call(),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 6,
                              ),
                              minimumSize: const Size(0, 48),
                            ),
                            child: const Text(
                              'View',
                              style: TextStyle(fontSize: 12.5),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ElevatedButton(
                              onPressed: () {
                                if (!widget.repo.toggleChatPick(resolved)) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        'You can pick up to ${TravelRepository.maxChatPicks} places for one plan.',
                                      ),
                                    ),
                                  );
                                }
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: isAdded
                                    ? LakbayColors.primaryLight
                                    : LakbayColors.primary,
                                foregroundColor: isAdded
                                    ? LakbayColors.tealDeep
                                    : Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                minimumSize: const Size(0, 48),
                              ),
                              child: Text(
                                isAdded ? 'Added' : '+ Add',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12.5),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// All the reasons a place matched, in the server's words.
  void _showWhyThisSheet(BuildContext context, TopPlaceRecommendation place) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Why ${place.name}?',
              style: const TextStyle(
                fontFamily: 'FigGrotesk',
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: LakbayColors.tealDeep,
              ),
            ),
            const SizedBox(height: 10),
            for (final reason in place.reasons)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 2, right: 8),
                      child: Icon(
                        Icons.check_circle_outline_rounded,
                        size: 16,
                        color: LakbayColors.primary,
                      ),
                    ),
                    Expanded(child: Text(reason)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildAiOptionsPicker(
    BuildContext context,
    List<AiItineraryOptionDraft> options,
  ) {
    final isCatalogBuilt =
        options.any((o) => o.isCatalogFallback || o.trip.isCatalogFallback);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                isCatalogBuilt
                    ? "Built from Lakbay's catalog, without AI"
                    : 'Compare AI Itinerary Options',
                style: const TextStyle(
                  fontFamily: 'FigGrotesk',
                  fontWeight: FontWeight.w700,
                  fontSize: 13.5,
                  color: LakbayColors.tealDeep,
                ),
              ),
            ),
            if (options.length > 1) ...[
              TextButton.icon(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.standard,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                onPressed: () => AiOptionComparisonSheet.show(
                  context,
                  options: options,
                  onSelectOption: (chosen) {
                    widget.repo.saveTripToMyTrips(chosen.trip);
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => TripDetailScreen(
                          trip: chosen.trip,
                          repo: widget.repo,
                        ),
                      ),
                    );
                  },
                ),
                icon: const Icon(Icons.compare_arrows_rounded, size: 15),
                label: const Text(
                  'Compare',
                  style: TextStyle(fontSize: 11.5),
                ),
              ),
              const SizedBox(width: 4),
            ],
            if (isCatalogBuilt && options.isNotEmpty)
              ActionChip(
                visualDensity: VisualDensity.standard,
                avatar: const Icon(Icons.auto_awesome_rounded, size: 15),
                label: const Text(
                  'Improve with AI',
                  style: TextStyle(fontSize: 11.5),
                ),
                onPressed: () =>
                    widget.repo.improveCatalogTripWithAi(options.first.trip),
              ),
          ],
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 252,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: options.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final opt = options[index];
              final trip = opt.trip;
              return Container(
                width: 245,
                decoration: BoxDecoration(
                  color: LakbayColors.canvasBg,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: index == 0
                        ? LakbayColors.primary
                        : LakbayColors.cardBorder,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      height: 88,
                      width: double.infinity,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          LakbayNetworkOrAssetImage(
                            networkUrl: trip.remoteImageUrl,
                            assetPath: trip.heroAsset,
 category: trip.vibeTag,
                          ),
                          Positioned(
                            top: 8,
                            left: 8,
                            right: 8,
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: opt.isOverBudget
                                      ? Colors.red.shade700
                                      : LakbayColors.tealDeep,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  'Option ${opt.optionNumber} • ${trip.vibeTag}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              opt.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: 'FigGrotesk',
                                fontWeight: FontWeight.w700,
                                fontSize: 13.5,
                                color: LakbayColors.tealDeep,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              opt.summary,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: LakbayColors.textSecondary,
                                height: 1.3,
                              ),
                            ),
                            if ((trip.routeDurationMinutes ?? 0) > 0 ||
                                trip.avgTemp.trim().isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                [
                                  if ((trip.routeDurationMinutes ?? 0) > 0)
                                    '${RouteSummaryText.durationText(trip.routeDurationMinutes!)} travel',
                                  if (trip.avgTemp.trim().isNotEmpty) trip.avgTemp,
                                ].join(' • '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: LakbayColors.tealDeep,
                                ),
                              ),
                            ],
                            const Spacer(),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    opt.estimatedTotalCostPhp > 0
                                        ? 'Est. ₱${opt.estimatedTotalCostPhp.toStringAsFixed(0)}'
                                        : (trip.hasCostEstimate
                                            ? 'Est. ${widget.repo.formatTripTotal(trip)}'
                                            : 'Cost not listed'),
                                    style: TextStyle(
                                      fontFamily: 'FigGrotesk',
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12.5,
                                      color: opt.isOverBudget
                                          ? Colors.red.shade700
                                          : LakbayColors.primary,
                                    ),
                                  ),
                                ),
                                OutlinedButton(
                                  onPressed: () {
                                    Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) => TripDetailScreen(
                                          trip: trip,
                                          repo: widget.repo,
                                        ),
                                      ),
                                    );
                                  },
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 4,
                                    ),
                                    minimumSize: const Size(0, 48),
                                  ),
                                  child: const Text(
                                    'Open',
                                    style: TextStyle(fontSize: 11.5),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                ElevatedButton(
                                  onPressed: () {
                                    widget.repo.saveTripToMyTrips(trip);
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'Saved "${trip.title}" to My Trips!',
                                        ),
                                        backgroundColor: LakbayColors.tealDeep,
                                      ),
                                    );
                                  },
                                  style: ElevatedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 4,
                                    ),
                                    minimumSize: const Size(0, 48),
                                  ),
                                  child: const Text(
                                    'Save',
                                    style: TextStyle(fontSize: 11.5),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  /// The plan in the chat: the summary card, plus what only some plans have
  /// (the catalog note and "Improve with AI") and a save button.
  String? _askNextPromptLabel(String? askNext, bool showPriorities) {
    if (askNext == null) return null;
    return switch (askNext) {
      'pace' => 'Activity pace',
      'travel_start_date' => 'Start date',
      'stay_preference' => 'Stay preference',
      'budget_tier' || 'travel_budget_php' => 'Budget',
      'traveler_type' => 'Travelers',
      'duration_days' => 'Trip length',
      _ => null,
    };
  }

  Widget _buildUnifiedTimelineTripCard(
    BuildContext context,
    ItineraryTrip trip,
    TimelineData timeline,
  ) {
    final passed = timeline.count('passed');
    final failed = timeline.count('failed');
    final unknown = timeline.count('cannot_verify');
    final budget = timeline.budget;
    final missingCosts = budget.unknown.length;

    Widget pill(String text, {required Color color, required IconData icon}) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withValues(alpha: 0.45)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12.5, color: color),
            const SizedBox(width: 4),
            Text(
              text,
              style: TextStyle(
                color: color,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      );
    }

    Widget compactAction({
      required Key key,
      required IconData icon,
      required String label,
      required VoidCallback onPressed,
    }) {
      return OutlinedButton.icon(
        key: key,
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 48),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          side: const BorderSide(color: LakbayColors.cardBorder),
          foregroundColor: LakbayColors.tealDeep,
        ),
        icon: Icon(icon, size: 15),
        label: Text(
          label,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
      );
    }

    return TripSummaryCard(
      trip: trip,
      estimateLabel:
          '${trip.hasCostEstimate ? 'Est. ${widget.repo.formatTripTotal(trip)}' : 'Cost not listed'} • ${trip.hotels.isNotEmpty ? '${trip.hotels.first.name} & ' : ''}Day-by-day plan',
      note: trip.isCatalogFallback ? "Built from Lakbay's catalog, without AI" : null,
      bodyExtra: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              pill(
                timeline.feasible ? 'Works' : 'Has a conflict',
                color: timeline.feasible
                    ? LakbayColors.successGreen
                    : LakbayColors.cocoaOrange,
                icon: timeline.feasible
                    ? Icons.check_circle_outline_rounded
                    : Icons.warning_amber_rounded,
              ),
              if (passed > 0)
                pill(
                  '$passed passed',
                  color: LakbayColors.successGreen,
                  icon: Icons.verified_outlined,
                ),
              if (failed > 0)
                pill(
                  '$failed needs attention',
                  color: const Color(0xFFB3261E),
                  icon: Icons.error_outline_rounded,
                ),
              if (unknown > 0)
                pill(
                  '$unknown details unconfirmed',
                  color: LakbayColors.textSecondary,
                  icon: Icons.info_outline_rounded,
                ),
            ],
          ),
          if (timelineCostLine(subtotal: budget.subtotal, unknownCount: missingCosts)
              case final costLine?) ...[
            const SizedBox(height: 6),
            Text(
              costLine,
              key: const ValueKey('timeline-budget-line'),
              style: const TextStyle(
                fontSize: 12,
                color: LakbayColors.textSecondary,
                height: 1.35,
              ),
            ),
          ],
        ],
      ),
      // Open and Map are the two main moves. Revise and Save are the next most
      // common; the rest (timeline checks, PDF, history) wait under "More".
      extraActions: [
        compactAction(
          key: const ValueKey('timeline-revise'),
          icon: Icons.tune_rounded,
          label: 'Revise',
          onPressed: () => showReviseTimelineSheet(context, timeline, widget.repo),
        ),
        _saveTripAction(context, trip),
        if (trip.isCatalogFallback)
          OutlinedButton.icon(
            onPressed: () => widget.repo.improveCatalogTripWithAi(trip),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 48),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
            ),
            icon: const Icon(Icons.auto_awesome_rounded, size: 15),
            label: const Text('Improve with AI', style: TextStyle(fontSize: 12)),
          ),
        PopupMenuButton<String>(
          key: const ValueKey('timeline-more'),
          tooltip: 'More actions',
          icon: const Icon(Icons.more_horiz_rounded, color: LakbayColors.tealDeep),
          onSelected: (choice) {
            switch (choice) {
              case 'timeline':
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => TimelineScreen(
                      timeline: timeline,
                      repo: widget.repo,
                      trip: trip,
                    ),
                  ),
                );
              case 'pdf':
                exportTimelinePdf(
                  context,
                  timeline,
                  title: trip.title,
                  startingFrom: widget.repo.routeOrigin?.label,
                );
              case 'history':
                showTimelineHistorySheet(context, widget.repo);
            }
          },
          itemBuilder: (_) => [
            const PopupMenuItem(
              key: ValueKey('timeline-view'),
              value: 'timeline',
              child: Text('Timeline and checks'),
            ),
            const PopupMenuItem(
              key: ValueKey('timeline-export-pdf'),
              value: 'pdf',
              child: Text('Export PDF'),
            ),
            if (widget.repo.timelineBackendTripId != null)
              const PopupMenuItem(
                key: ValueKey('timeline-history'),
                value: 'history',
                child: Text('Change history'),
              ),
          ],
        ),
      ],
      onOpen: () => _openTrip(context, trip),
      onViewMap: () => _openTripMap(context, trip),
    );
  }

  Widget _buildAttachedTripCard(BuildContext context, ItineraryTrip trip) {
    return TripSummaryCard(
      trip: trip,
      estimateLabel:
          '${trip.hasCostEstimate ? 'Est. ${widget.repo.formatTripTotal(trip)}' : 'Cost not listed'} • ${trip.hotels.isNotEmpty ? '${trip.hotels.first.name} & ' : ''}Day-by-day plan',
      note: trip.isCatalogFallback ? "Built from Lakbay's catalog, without AI" : null,
      onOpen: () => _openTrip(context, trip),
      onViewMap: () => _openTripMap(context, trip),
      extraActions: [
        if (trip.isCatalogFallback)
          OutlinedButton.icon(
            onPressed: () => widget.repo.improveCatalogTripWithAi(trip),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            ),
            icon: const Icon(Icons.auto_awesome_rounded, size: 15),
            label: const Text('Improve with AI', style: TextStyle(fontSize: 12)),
          ),
        _saveTripAction(context, trip),
      ],
    );
  }

  /// "Save trip", worded so nobody has to guess what a bare bookmark icon does.
  Widget _saveTripAction(BuildContext context, ItineraryTrip trip) {
    // Once the trip is in My Trips the button says so, so it is not saved twice.
    final saved = widget.repo.savedTrips.any((t) => t.id == trip.id);
    return FilledButton.tonalIcon(
      key: const ValueKey('trip-save'),
      onPressed: saved
          ? null
          : () {
              widget.repo.saveTripToMyTrips(trip);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Saved "${trip.title}" to My Trips!'),
                  backgroundColor: LakbayColors.tealDeep,
                ),
              );
            },
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 48),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      ),
      icon: Icon(
        saved ? Icons.bookmark_added_rounded : Icons.bookmark_add_rounded,
        size: 15,
      ),
      label: Text(
        saved ? 'Saved' : 'Save trip',
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      ),
    );
  }

  void _openTrip(BuildContext context, ItineraryTrip trip) {
    _inputFocus.unfocus();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TripDetailScreen(trip: trip, repo: widget.repo),
      ),
    );
  }

  void _openTripMap(BuildContext context, ItineraryTrip trip) {
    _inputFocus.unfocus();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TripRouteMapScreen(trip: trip, repo: widget.repo),
      ),
    );
  }
}

class _HeroChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _HeroChip({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.94),
      borderRadius: BorderRadius.circular(24),
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
            child: MinTapHeight(
              child: Text(
                label,
                style: const TextStyle(
                  color: LakbayColors.tealDeep,
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
            ),
          ),
        ),
      );
  }
}
