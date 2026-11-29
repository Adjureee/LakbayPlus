import 'package:flutter/material.dart';
import '../core/theme/app_theme.dart';
import '../services/api_service.dart';
import '../widgets/admin_widgets.dart';

class _DashboardSnapshot {
  final List<dynamic> destinations;
  final Map<String, dynamic>? evaluation;
  final int? totalUsers;
  final int? signedInUsers;
  final int? totalTrips;
  final int? totalReviews;
  final int? stagedCandidates;

  const _DashboardSnapshot({
    required this.destinations,
    this.evaluation,
    this.totalUsers,
    this.signedInUsers,
    this.totalTrips,
    this.totalReviews,
    this.stagedCandidates,
  });
}

class DashboardScreen extends StatefulWidget {
  final ApiService? api;
  const DashboardScreen({super.key, this.api});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  late final ApiService _api = widget.api ?? ApiService();
  late Future<_DashboardSnapshot> _snapshot;

  @override
  void initState() {
    super.initState();
    _snapshot = _loadSnapshot();
  }

  Future<_DashboardSnapshot> _loadSnapshot() async {
    final destinations = await _api.getDestinations();

    Future<T?> optional<T>(Future<T> Function() run) async {
      try {
        return await run();
      } catch (_) {
        return null;
      }
    }

    final results = await Future.wait<dynamic>([
      optional(() => _api.getEvaluationSummary()),
      optional(() => _api.getAdminUsers(limit: 1)),
      optional(() => _api.getAdminTrips(limit: 1)),
      optional(() => _api.getAdminReviews(limit: 1)),
      optional(() => _api.getDestinationCandidates(reviewStatus: 'staged', limit: 50)),
    ]);

    final eval = results[0] as Map<String, dynamic>?;
    final users = results[1] as Map<String, dynamic>?;
    final trips = results[2] as Map<String, dynamic>?;
    final reviews = results[3] as Map<String, dynamic>?;
    final candidates = results[4] as List<dynamic>?;

    return _DashboardSnapshot(
      destinations: destinations,
      evaluation: eval,
      totalUsers: (users?['total_users'] as num?)?.toInt(),
      signedInUsers: (users?['signed_in_users'] as num?)?.toInt(),
      totalTrips: (trips?['total_trips'] as num?)?.toInt(),
      totalReviews: (reviews?['total_reviews'] as num?)?.toInt(),
      stagedCandidates: candidates?.length,
    );
  }

  void _refresh() => setState(() {
        _snapshot = _loadSnapshot();
      });

  @override
  void dispose() {
    _api.close();
    super.dispose();
  }

  Future<void> _open(String route) async {
    if (!await confirmAdminNavigation(context) || !mounted) return;
    if (!context.mounted) return;
    Navigator.pushReplacementNamed(context, route);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AdminPage(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AdminPageHeader(
            title: 'Overview',
            description:
                'Live operational view of Davao Region destinations, Top Picks, traveler activity, and route readiness.',
            action: OutlinedButton.icon(
              onPressed: _refresh,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Refresh catalog'),
            ),
          ),
          const SizedBox(height: 24),
          FutureBuilder<_DashboardSnapshot>(
            future: _snapshot,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const AdminPanel(
                  child: Row(
                    children: [
                      SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 16),
                      Expanded(child: Text('Loading live operational metrics…')),
                    ],
                  ),
                );
              }
              if (snapshot.hasError) {
                final error = snapshot.error;
                return AdminMessage(
                  icon: Icons.cloud_off_outlined,
                  title: 'Destination catalog unavailable',
                  message: error is ApiException
                      ? error.message
                      : 'The destination catalog could not be loaded. Try again.',
                  isError: true,
                  action: OutlinedButton.icon(
                    onPressed: _refresh,
                    icon: const Icon(Icons.refresh, size: 18),
                    label: const Text('Try again'),
                  ),
                );
              }

              final data = snapshot.data!;
              final destinations = data.destinations;
              final activeCount = destinations
                  .where((item) => item is Map && item['is_active'] != false)
                  .length;
              final featuredCount = destinations
                  .where((item) => item is Map && item['is_featured'] == true)
                  .length;
              final routeReadyCount = destinations
                  .where((item) => item is Map && item['route_ready'] == true)
                  .length;

              final metrics = <_KpiItem>[
                _KpiItem(
                  label: 'Active destinations',
                  value: '$activeCount',
                  caption: '$featuredCount Top Picks · $routeReadyCount route-ready',
                  icon: Icons.travel_explore,
                  accent: AppTheme.primaryColor,
                  route: '/destinations',
                ),
                _KpiItem(
                  label: 'Place review queue',
                  value: data.stagedCandidates == null
                      ? '—'
                      : '${data.stagedCandidates}',
                  caption: 'Staged candidates awaiting review',
                  icon: Icons.fact_check_outlined,
                  accent: AppTheme.secondaryColor,
                  route: '/destination-candidates',
                ),
                _KpiItem(
                  label: 'Traveler accounts',
                  value: data.totalUsers == null ? '—' : '${data.totalUsers}',
                  caption: data.signedInUsers != null
                      ? '${data.signedInUsers} active sessions'
                      : 'Registered accounts',
                  icon: Icons.people_outline,
                  accent: AppTheme.primaryColor,
                  route: '/users',
                ),
                _KpiItem(
                  label: 'Saved trips',
                  value: data.totalTrips == null ? '—' : '${data.totalTrips}',
                  caption: 'Planned, ongoing, and completed',
                  icon: Icons.route_outlined,
                  accent: AppTheme.primaryColor,
                  route: '/trips',
                ),
                _KpiItem(
                  label: 'Traveler reviews',
                  value:
                      data.totalReviews == null ? '—' : '${data.totalReviews}',
                  caption: 'Feedback & trip ratings',
                  icon: Icons.rate_review_outlined,
                  accent: AppTheme.secondaryColor,
                  route: '/reviews',
                ),
              ];

              return LayoutBuilder(
                builder: (context, constraints) {
                  final cols = constraints.maxWidth >= 960
                      ? 3
                      : constraints.maxWidth >= 600
                          ? 2
                          : 1;
                  final cardW =
                      (constraints.maxWidth - (cols - 1) * 14) / cols;
                  return Wrap(
                    spacing: 14,
                    runSpacing: 14,
                    children: [
                      for (final m in metrics)
                        SizedBox(
                          width: cardW,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => _open(m.route),
                            child: AdminPanel(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    width: 42,
                                    height: 42,
                                    decoration: BoxDecoration(
                                      color: m.accent.withValues(alpha: 0.10),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Icon(m.icon, color: m.accent, size: 22),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          m.label,
                                          style: theme.textTheme.titleSmall,
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          m.value,
                                          style: theme.textTheme.headlineMedium,
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          m.caption,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.bodySmall,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              );
            },
          ),
          const SizedBox(height: 32),
          Semantics(
            header: true,
            child: Text('Manage Lakbay+', style: theme.textTheme.titleLarge),
          ),
          const SizedBox(height: 6),
          Text(
            'Choose the workspace you want to maintain or inspect.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 960
                  ? 3
                  : constraints.maxWidth >= 620
                      ? 2
                      : 1;
              final cardWidth =
                  (constraints.maxWidth - (columns - 1) * 16) / columns;
              return Wrap(
                spacing: 16,
                runSpacing: 16,
                children: [
                  for (final area in _workAreas)
                    SizedBox(
                      width: cardWidth,
                      child: _WorkspaceCard(
                        area: area,
                        onOpen: () => _open(area.route),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _KpiItem {
  final String label;
  final String value;
  final String caption;
  final IconData icon;
  final Color accent;
  final String route;

  const _KpiItem({
    required this.label,
    required this.value,
    required this.caption,
    required this.icon,
    required this.accent,
    required this.route,
  });
}

class _WorkArea {
  final String title;
  final String description;
  final String route;
  final IconData icon;

  const _WorkArea(
    this.title,
    this.description,
    this.route,
    this.icon,
  );
}

const _workAreas = [
  _WorkArea(
    'Destinations & Top Picks',
    'Maintain places, photos, hours, fees, route readiness, and curate Top Davao Picks.',
    '/destinations',
    Icons.place_outlined,
  ),
  _WorkArea(
    'Place Review Queue',
    'Review, verify, and publish staged OpenStreetMap or manual destination candidates.',
    '/destination-candidates',
    Icons.fact_check_outlined,
  ),
  _WorkArea(
    'Market Rates',
    'Maintain accommodation and transportation costs per destination.',
    '/market-rates',
    Icons.payments_outlined,
  ),
  _WorkArea(
    'Sea Ports & Trails',
    'Manage Samal/Talikud piers, ferry links, and boat crossing polylines.',
    '/sea-links',
    Icons.directions_boat_outlined,
  ),
  _WorkArea(
    'User Accounts',
    'Inspect traveler accounts, active sessions, and manage account status.',
    '/users',
    Icons.people_outline,
  ),
  _WorkArea(
    'Reviews & Feedback',
    'Inspect traveler reviews, app assessments, and archive moderation items.',
    '/reviews',
    Icons.rate_review_outlined,
  ),
  _WorkArea(
    'Trip Information',
    'Inspect traveler itineraries, budgets, and completion status.',
    '/trips',
    Icons.route_outlined,
  ),
];

class _WorkspaceCard extends StatelessWidget {
  final _WorkArea area;
  final VoidCallback onOpen;

  const _WorkspaceCard({required this.area, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AdminPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withValues(alpha: 0.09),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(area.icon, color: theme.colorScheme.primary, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(area.title, style: theme.textTheme.titleMedium),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            area.description,
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: onOpen,
            icon: const Icon(Icons.arrow_forward, size: 16),
            label: const Text('Open workspace'),
          ),
        ],
      ),
    );
  }
}
