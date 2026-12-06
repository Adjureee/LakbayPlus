import 'package:flutter/material.dart';

import '../models/weather_models.dart';
import '../theme/lakbay_theme.dart';

/// Clean, editorial weather forecast module for Explore & Trip Detail.
/// Never invents readings — renders an honest unavailable/sign-in state when null.
class WeatherForecastCard extends StatelessWidget {
  final String locationLabel;
  final WeatherForecastBundle? forecast;
  final String temperatureUnit;
  final DateTime? tripStartDate;
  final DateTime? tripEndDate;
  final bool loading;
  final bool requiresSignIn;
  final VoidCallback? onRetry;

  const WeatherForecastCard({
    super.key,
    required this.locationLabel,
    required this.forecast,
    required this.temperatureUnit,
    this.tripStartDate,
    this.tripEndDate,
    this.loading = false,
    this.requiresSignIn = false,
    this.onRetry,
  });

  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  IconData _iconForWmo(int code) {
    if (code >= 95) return Icons.thunderstorm_rounded;
    if (code >= 61 || (code >= 51 && code <= 57)) return Icons.grain_rounded;
    if (code >= 80) return Icons.umbrella_rounded;
    if (code >= 2 && code <= 3) return Icons.cloud_outlined;
    if (code == 1) return Icons.wb_cloudy_outlined;
    return Icons.wb_sunny_outlined;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: LakbayColors.surfaceWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: LakbayColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.cloud_outlined,
                size: 16,
                color: LakbayColors.primary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Weather · $locationLabel',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: 'FigGrotesk',
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                    color: LakbayColors.tealDeep,
                  ),
                ),
              ),
              if (onRetry != null && !loading)
                InkWell(
                  onTap: onRetry,
                  borderRadius: BorderRadius.circular(8),
                  child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(
                      Icons.refresh_rounded,
                      size: 16,
                      color: LakbayColors.textMuted,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: LinearProgressIndicator(
                minHeight: 3,
                color: LakbayColors.primary,
                backgroundColor: LakbayColors.primaryLight,
              ),
            )
          else if (requiresSignIn)
            const Text(
              'Sign in to view live Davao Region weather and 5-day rain forecasts.',
              style: TextStyle(
                fontSize: 12.5,
                color: LakbayColors.textSecondary,
              ),
            )
          else if (forecast == null || forecast!.isEmpty)
            const Text(
              'Live weather is unavailable right now. Check back closer to your trip.',
              style: TextStyle(
                fontSize: 12.5,
                color: LakbayColors.textSecondary,
              ),
            )
          else ...[
            if (forecast!.isStale)
              const Padding(
                key: ValueKey('weather-stale-note'),
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                  'Saved forecast: live weather is unavailable right now, so this may be out of date.',
                  style: TextStyle(
                    fontSize: 12,
                    color: LakbayColors.textSecondary,
                  ),
                ),
              ),
            // An old reading is not the weather now, so it is left out.
            if (forecast!.current != null && !forecast!.isStale)
              _buildCurrentRow(forecast!.current!),
            if (forecast!.days.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Divider(height: 1, color: LakbayColors.cardBorder),
              const SizedBox(height: 10),
              SizedBox(
                height: 94,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final days = forecast!.days;
                    final tileWidth = days.length <= 4
                        ? ((constraints.maxWidth - (days.length - 1) * 8) /
                                days.length)
                            .clamp(64.0, 96.0)
                        : ((constraints.maxWidth - 24) / 4.15).clamp(66.0, 88.0);
                    return ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: days.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (_, i) => _buildDayTile(
                        days[i],
                        width: tileWidth,
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  static String _sentenceCase(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return 'Current conditions';
    return '${trimmed[0].toUpperCase()}${trimmed.substring(1)}';
  }

  Widget _buildCurrentRow(WeatherCurrent cur) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              _iconForWmo(cur.wmoCode),
              size: 26,
              color: LakbayColors.primary,
            ),
            const SizedBox(width: 10),
            Text(
              formatTemperature(cur.tempC, temperatureUnit),
              style: const TextStyle(
                fontFamily: 'FigGrotesk',
                fontWeight: FontWeight.w700,
                fontSize: 22,
                color: LakbayColors.tealDeep,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _sentenceCase(cur.condition),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: LakbayColors.textPrimary,
                    ),
                  ),
                  Text(
                    [
                      if (cur.feelsLikeC != null)
                        'Feels like ${formatTemperature(cur.feelsLikeC, temperatureUnit)}',
                      if (cur.humidityPercent != null)
                        '${cur.humidityPercent}% humidity',
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: LakbayColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (cur.advisory != null && cur.advisory!.trim().isNotEmpty) ...[
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: LakbayColors.primarySoft,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: LakbayColors.primary.withValues(alpha: 0.25),
              ),
            ),
            child: Text(
              cur.advisory!.trim(),
              style: const TextStyle(
                fontSize: 11.5,
                color: LakbayColors.tealDeep,
              ),
            ),
          ),
        ],
      ],
    );
  }

  bool _isWithinTripWindow(DateTime date) {
    final s = tripStartDate;
    if (s == null) return false;
    final dayOnly = DateTime(date.year, date.month, date.day);
    final startOnly = DateTime(s.year, s.month, s.day);
    final endOnly = tripEndDate == null
        ? startOnly
        : DateTime(tripEndDate!.year, tripEndDate!.month, tripEndDate!.day);
    return !dayOnly.isBefore(startOnly) && !dayOnly.isAfter(endOnly);
  }

  Widget _buildDayTile(WeatherDayForecast day, {double width = 78}) {
    final label = _weekdays[(day.date.weekday - 1).clamp(0, 6)];
    final inTrip = _isWithinTripWindow(day.date);
    return Container(
      width: width,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: inTrip ? LakbayColors.primarySoft : LakbayColors.canvasBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: inTrip ? LakbayColors.primary : LakbayColors.cardBorder,
          width: inTrip ? 1.3 : 1,
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: inTrip
                      ? LakbayColors.primaryDark
                      : LakbayColors.textSecondary,
                ),
              ),
              if (inTrip) ...[
                const SizedBox(width: 3),
                Container(
                  width: 5,
                  height: 5,
                  decoration: const BoxDecoration(
                    color: LakbayColors.primary,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 2),
          Icon(
            _iconForWmo(day.wmoCode),
            size: 16,
            color: LakbayColors.primary,
          ),
          const SizedBox(height: 2),
          Text(
            formatTemperature(day.tempMaxC, temperatureUnit),
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: LakbayColors.tealDeep,
            ),
          ),
          if (day.rainChancePercent != null)
            Text(
              '${day.rainChancePercent}% rain',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 9.5,
                color: LakbayColors.cocoaOrange,
                fontWeight: FontWeight.w600,
              ),
            ),
        ],
      ),
    );
  }
}
