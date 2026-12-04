import 'package:flutter/material.dart';

import '../main.dart';
import '../services/api_service.dart';
import '../widgets/admin_widgets.dart';

class SettingsScreen extends StatefulWidget {
  final ApiService? api;

  const SettingsScreen({super.key, this.api});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final ApiService _api = widget.api ?? ApiService();
  final TextEditingController _deltaCtrl = TextEditingController(text: '50');
  Map<String, dynamic>? _syncStatus;
  Map<String, dynamic>? _lastRunResult;
  Object? _syncError;
  bool _loadingSync = true;
  bool _savingPolicy = false;
  bool _runningSync = false;
  int? _resolvingAnomalyId;

  int _intervalDays = 30;
  bool _serpapiEnabled = true;
  bool _osmEnabled = true;

  @override
  void initState() {
    super.initState();
    _loadSyncStatus();
  }

  @override
  void dispose() {
    _deltaCtrl.dispose();
    if (widget.api == null) _api.close();
    super.dispose();
  }

  Future<void> _loadSyncStatus() async {
    setState(() {
      _loadingSync = true;
      _syncError = null;
    });
    try {
      final status = await _api.getCatalogSyncStatus();
      if (!mounted) return;
      setState(() {
        _syncStatus = status;
        _intervalDays = (status['sync_interval_days'] as num?)?.toInt() ?? 30;
        _serpapiEnabled = status['serpapi_enabled'] != false;
        _osmEnabled = status['osm_enabled'] != false;
        final delta = (status['max_price_delta_pct'] as num?)?.toInt() ?? 50;
        _deltaCtrl.text = '$delta';
        _loadingSync = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _syncError = e;
        _loadingSync = false;
      });
    }
  }

  Future<void> _savePolicy() async {
    final parsedDelta = int.tryParse(_deltaCtrl.text.trim()) ?? 50;
    setState(() => _savingPolicy = true);
    try {
      final updated = await _api.updateCatalogSyncPolicy(
        syncIntervalDays: _intervalDays,
        serpapiEnabled: _serpapiEnabled,
        osmEnabled: _osmEnabled,
        maxPriceDeltaPct: parsedDelta.clamp(1, 500),
      );
      if (!mounted) return;
      setState(() {
        _syncStatus = updated;
        _savingPolicy = false;
      });
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            'Sync interval saved: every $_intervalDays days (DB-cached for all users).',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _savingPolicy = false);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Could not save sync policy: $e')),
      );
    }
  }

  Future<void> _executeSync({required bool dryRun, bool force = false}) async {
    if (force) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Force refresh catalog now?'),
          content: Text(
            'This bypasses your $_intervalDays-day cooldown lock and queries '
            'free-tier SerpApi / Overpass OSM immediately so updated prices reflect to all users.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Force Refresh'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    setState(() => _runningSync = true);
    try {
      final result = await _api.runCatalogSync(dryRun: dryRun, force: force);
      if (!mounted) return;
      setState(() {
        _lastRunResult = result;
        _runningSync = false;
      });
      await _loadSyncStatus();
      if (!mounted) return;
      final message = result['message']?.toString() ?? 'Catalog sync finished.';
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(message)),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _runningSync = false);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Sync failed: $e')),
      );
    }
  }

  Future<void> _resolveAnomaly(
    Map<dynamic, dynamic> anomaly, {
    required String action,
    double? overridePrice,
  }) async {
    final destId = (anomaly['destination_id'] as num?)?.toInt();
    if (destId == null) return;
    final name = anomaly['name']?.toString() ?? 'Destination';
    final effectivePrice =
        overridePrice ?? double.tryParse(anomaly['new_price']?.toString() ?? '');

    setState(() => _resolvingAnomalyId = destId);
    try {
      final updated = await _api.resolveCatalogSyncAnomaly(
        destId,
        action: action,
        overridePrice: action == 'apply' ? effectivePrice : null,
      );
      if (!mounted) return;
      setState(() {
        _syncStatus = updated;
        _resolvingAnomalyId = null;
        if (_lastRunResult != null) {
          final nextRun = Map<String, dynamic>.from(_lastRunResult!);
          final existing =
              (nextRun['flagged_anomalies'] as List<dynamic>? ?? const [])
                  .whereType<Map>()
                  .where((row) => (row['destination_id'] as num?)?.toInt() != destId)
                  .toList();
          nextRun['flagged_anomalies'] = existing;
          _lastRunResult = nextRun;
        }
      });
      final feedback = action == 'apply'
          ? 'Updated $name to ₱${effectivePrice?.toStringAsFixed(2) ?? anomaly['new_price']} across destinations & stays.'
          : 'Dismissed anomaly for $name.';
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(feedback)),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _resolvingAnomalyId = null);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Could not update anomaly: $e')),
      );
    }
  }

  Future<void> _showEditAnomalyDialog(Map<dynamic, dynamic> anomaly) async {
    final name = anomaly['name']?.toString() ?? 'Destination';
    final customPrice = await showDialog<double>(
      context: context,
      builder: (_) => _AnomalyPriceDialog(
        name: name,
        oldPrice: anomaly['old_price']?.toString() ?? '?',
        newPrice: anomaly['new_price']?.toString() ?? '',
      ),
    );
    if (customPrice != null && mounted) {
      await _resolveAnomaly(
        anomaly,
        action: 'apply',
        overridePrice: customPrice,
      );
    }
  }

  String _formatIsoDate(Object? raw) {
    final text = raw?.toString() ?? '';
    if (text.isEmpty) return 'Not yet run';
    final parsed = DateTime.tryParse(text);
    if (parsed == null) return text;
    final local = parsed.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final min = local.minute.toString().padLeft(2, '0');
    return '${local.year}-$month-$day $hour:$min';
  }

  @override
  Widget build(BuildContext context) => AdminPage(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const AdminPageHeader(
          title: 'Settings',
          description:
              'Configure workspace appearance and cost-free (\$0) monthly catalog price synchronization.',
        ),
        const SizedBox(height: 24),
        AdminPanel(
          child: ValueListenableBuilder<ThemeMode>(
            valueListenable: themeNotifier,
            builder: (context, mode, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Workspace theme',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                const Text('Your preference is saved on this browser.'),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final choice in const [
                      (ThemeMode.light, 'Light', Icons.light_mode_outlined),
                      (ThemeMode.dark, 'Dark', Icons.dark_mode_outlined),
                      (
                        ThemeMode.system,
                        'System',
                        Icons.brightness_auto_outlined,
                      ),
                    ])
                      ChoiceChip(
                        label: Text(choice.$2),
                        avatar: Icon(choice.$3, size: 18),
                        selected: mode == choice.$1,
                        onSelected: (_) => setAdminTheme(choice.$1),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 24),
        _buildCatalogSyncPanel(context),
      ],
    ),
  );

  Widget _buildCatalogSyncPanel(BuildContext context) {
    final theme = Theme.of(context);
    final serpapiConfigured = _syncStatus?['serpapi_configured'] == true;
    final lastSummary = _lastRunResult ??
        (_syncStatus?['last_run_summary'] is Map
            ? Map<String, dynamic>.from(_syncStatus!['last_run_summary'] as Map)
            : null);
    final anomalies =
        (lastSummary?['flagged_anomalies'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .toList();

    return AdminPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Pricing & Hours Auto-Sync (\$0 Free Tier)',
                      style: theme.textTheme.titleLarge,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Traveler logins read cached Postgres data only (0 external API calls). '
                      'Admin syncs in one batch on the interval below and reflects to all users.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Reload sync status',
                onPressed: _loadingSync ? null : _loadSyncStatus,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_loadingSync)
            const LinearProgressIndicator()
          else if (_syncError != null)
            Text(
              'Unable to load sync policy ($_syncError). Sign in as admin to configure.',
              style: TextStyle(color: theme.colorScheme.error),
            )
          else ...[
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                Chip(
                  avatar: Icon(
                    serpapiConfigured
                        ? Icons.check_circle_outline
                        : Icons.info_outline,
                    size: 16,
                  ),
                  label: Text(
                    serpapiConfigured
                        ? 'SerpApi Ready (250/mo free cap)'
                        : 'SerpApi Key Unset (OSM \$0 only)',
                  ),
                ),
                Chip(
                  avatar: const Icon(Icons.schedule_rounded, size: 16),
                  label: Text(
                    'Last run: ${_formatIsoDate(_syncStatus?['last_run_at'])}',
                  ),
                ),
                Chip(
                  avatar: const Icon(Icons.event_available_rounded, size: 16),
                  label: Text(
                    _syncStatus?['next_due_at'] != null
                        ? 'Next due: ${_formatIsoDate(_syncStatus?['next_due_at'])}'
                        : 'Next due: Ready now',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Text('Refresh Interval Guard', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final option in const [
                  (7, 'Weekly (7d)'),
                  (14, 'Bi-weekly (14d)'),
                  (30, 'Monthly (30d · Recommended)'),
                  (90, 'Quarterly (90d)'),
                ])
                  ChoiceChip(
                    key: ValueKey('sync_interval_${option.$1}'),
                    label: Text(option.$2),
                    selected: _intervalDays == option.$1,
                    onSelected: (_) => setState(() => _intervalDays = option.$1),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('SerpApi Google Hotels (nightly PHP rates)'),
              subtitle: const Text(
                '~42 calls per sync across active stays; locked until interval expires.',
              ),
              value: _serpapiEnabled,
              onChanged: (v) => setState(() => _serpapiEnabled = v),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Overpass OSM Attractions (opening hours & fees)'),
              subtitle: const Text('\$0 open data with non-clobbering fills.'),
              value: _osmEnabled,
              onChanged: (v) => setState(() => _osmEnabled = v),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: 220,
              child: TextField(
                controller: _deltaCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Max auto-price swing (%)',
                  helperText: 'Larger swings flag for review',
                ),
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                FilledButton.icon(
                  key: const ValueKey('save_sync_policy_btn'),
                  onPressed: _savingPolicy ? null : _savePolicy,
                  icon: const Icon(Icons.save_outlined, size: 18),
                  label: Text(_savingPolicy ? 'Saving...' : 'Save Policy'),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('dry_run_sync_btn'),
                  onPressed:
                      _runningSync ? null : () => _executeSync(dryRun: true),
                  icon: const Icon(Icons.preview_outlined, size: 18),
                  label: const Text('Dry-Run Preview'),
                ),
                FilledButton.tonalIcon(
                  key: const ValueKey('run_scheduled_sync_btn'),
                  onPressed:
                      _runningSync ? null : () => _executeSync(dryRun: false),
                  icon: const Icon(Icons.sync_rounded, size: 18),
                  label: Text(_runningSync ? 'Syncing...' : 'Run Scheduled Sync'),
                ),
                TextButton.icon(
                  key: const ValueKey('force_refresh_sync_btn'),
                  onPressed: _runningSync
                      ? null
                      : () => _executeSync(dryRun: false, force: true),
                  icon: const Icon(Icons.bolt_rounded, size: 18),
                  label: const Text('Force Refresh Now'),
                ),
              ],
            ),
            if (lastSummary != null) ...[
              const SizedBox(height: 18),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.45,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Latest Sync Result (${lastSummary['status'] ?? _syncStatus?['last_run_status'] ?? '-'})',
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(lastSummary['message']?.toString() ?? ''),
                    if (anomalies.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(
                        'Flagged anomalies (${anomalies.length}) — review before saving:',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.error,
                        ),
                      ),
                      const SizedBox(height: 8),
                      for (final a in anomalies)
                        _buildAnomalyReviewCard(theme, a),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildAnomalyReviewCard(
    ThemeData theme,
    Map<dynamic, dynamic> anomaly,
  ) {
    final destId = (anomaly['destination_id'] as num?)?.toInt();
    final busy = destId != null && _resolvingAnomalyId == destId;
    final name = anomaly['name']?.toString() ?? 'Destination';
    final oldPrice = anomaly['old_price']?.toString() ?? '?';
    final newPrice = anomaly['new_price']?.toString() ?? '-';
    final deltaPct = anomaly['delta_pct']?.toString();

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      elevation: 0,
      color: theme.colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: theme.colorScheme.error.withValues(alpha: 0.35),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    name,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (deltaPct != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '$deltaPct%',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onErrorContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Current: ₱$oldPrice  →  Found: ₱$newPrice',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  key: destId != null
                      ? ValueKey('apply_anomaly_$destId')
                      : null,
                  onPressed: busy || destId == null
                      ? null
                      : () => _resolveAnomaly(anomaly, action: 'apply'),
                  icon: const Icon(Icons.check_rounded, size: 16),
                  label: Text(busy ? 'Saving...' : 'Apply ₱$newPrice'),
                ),
                OutlinedButton.icon(
                  key: destId != null
                      ? ValueKey('edit_anomaly_$destId')
                      : null,
                  onPressed: busy || destId == null
                      ? null
                      : () => _showEditAnomalyDialog(anomaly),
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: const Text('Edit Price'),
                ),
                TextButton(
                  key: destId != null
                      ? ValueKey('dismiss_anomaly_$destId')
                      : null,
                  onPressed: busy || destId == null
                      ? null
                      : () => _resolveAnomaly(anomaly, action: 'dismiss'),
                  child: const Text('Dismiss'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AnomalyPriceDialog extends StatefulWidget {
  final String name;
  final String oldPrice;
  final String newPrice;

  const _AnomalyPriceDialog({
    required this.name,
    required this.oldPrice,
    required this.newPrice,
  });

  @override
  State<_AnomalyPriceDialog> createState() => _AnomalyPriceDialogState();
}

class _AnomalyPriceDialogState extends State<_AnomalyPriceDialog> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.newPrice,
  );
  String? _errorText;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Set nightly rate for ${widget.name}'),
    content: TextField(
      key: const ValueKey('anomaly_custom_price_input'),
      controller: _ctrl,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        labelText: 'Nightly PHP price',
        prefixText: '₱',
        helperText:
            'Old: ₱${widget.oldPrice} · SerpApi found: ₱${widget.newPrice}',
        errorText: _errorText,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const ValueKey('save_custom_anomaly_price_btn'),
        onPressed: () {
          final parsed = double.tryParse(_ctrl.text.trim());
          if (parsed == null || parsed <= 0) {
            setState(() => _errorText = 'Enter a valid peso amount > 0.');
            return;
          }
          Navigator.pop(context, parsed);
        },
        child: const Text('Save Price'),
      ),
    ],
  );
}
