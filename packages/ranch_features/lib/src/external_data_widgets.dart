import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'ranch_day.dart';

class RanchWeatherCurrent {
  const RanchWeatherCurrent({
    this.temperatureC,
    this.feelsLikeC,
    this.humidityPercent,
    this.windSpeedKph,
    this.conditionCode = '',
    this.description = '',
  });

  final double? temperatureC;
  final double? feelsLikeC;
  final double? humidityPercent;
  final double? windSpeedKph;
  final String conditionCode;
  final String description;

  static RanchWeatherCurrent? tryParse(Object? raw) {
    if (raw is! Map) return null;
    return RanchWeatherCurrent(
      temperatureC: _toDouble(raw['temperature_c']),
      feelsLikeC: _toDouble(raw['feels_like_c']),
      humidityPercent: _toDouble(raw['humidity_percent']),
      windSpeedKph: _toDouble(raw['wind_speed_kph']),
      conditionCode: (raw['condition_code'] as String?) ?? '',
      description: (raw['description'] as String?) ?? '',
    );
  }
}

class RanchWeatherDay {
  const RanchWeatherDay({
    required this.date,
    this.highC,
    this.lowC,
    this.precipitationProbability,
    this.rainMm,
    this.rainWarning = false,
  });

  final String date;
  final double? highC;
  final double? lowC;
  final double? precipitationProbability;
  final double? rainMm;
  final bool rainWarning;

  static RanchWeatherDay? tryParse(Object? raw) {
    if (raw is! Map || raw['date'] is! String) return null;
    return RanchWeatherDay(
      date: raw['date'] as String,
      highC: _toDouble(raw['high_c']),
      lowC: _toDouble(raw['low_c']),
      precipitationProbability: _toDouble(raw['precipitation_probability']),
      rainMm: _toDouble(raw['rain_mm']),
      rainWarning: raw['rain_warning'] == true,
    );
  }
}

class RanchWeatherSnapshot {
  const RanchWeatherSnapshot({
    required this.available,
    this.current,
    this.forecast = const [],
  });

  final bool available;
  final RanchWeatherCurrent? current;
  final List<RanchWeatherDay> forecast;

  bool get hasDisplayData =>
      available &&
      (current?.temperatureC != null ||
          current?.conditionCode.isNotEmpty == true ||
          current?.description.trim().isNotEmpty == true ||
          current?.windSpeedKph != null ||
          forecast.any(
            (day) =>
                day.highC != null ||
                day.lowC != null ||
                day.rainMm != null ||
                day.precipitationProbability != null ||
                day.rainWarning,
          ));

  static RanchWeatherSnapshot? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final available = raw['available'] == true;
    if (!available) return null;
    final current = RanchWeatherCurrent.tryParse(raw['current']);
    final forecast = <RanchWeatherDay>[];
    if (raw['forecast'] is List) {
      for (final item in raw['forecast'] as List) {
        final day = RanchWeatherDay.tryParse(item);
        if (day != null) forecast.add(day);
        if (forecast.length == 7) break;
      }
    }
    final snapshot = RanchWeatherSnapshot(
      available: available,
      current: current,
      forecast: forecast,
    );
    return snapshot.hasDisplayData ? snapshot : null;
  }
}

class MlaMarketIndicator {
  const MlaMarketIndicator({
    required this.code,
    required this.name,
    required this.species,
    required this.priceCentsPerKgCwt,
    this.changeCentsPerKgCwt,
    this.date = '',
  });

  final String code;
  final String name;
  final String species;
  final double priceCentsPerKgCwt;
  final double? changeCentsPerKgCwt;
  final String date;

  String displayLabel(String Function(String) tr) =>
      switch (code.toUpperCase()) {
        'TRADE_LAMB' => tr('mlaTradeLamb'),
        'HEAVY_LAMB' => tr('mlaHeavyLamb'),
        'MUTTON' => tr('mlaMutton'),
        'EYCI' => 'EYCI',
        _ => name.isNotEmpty ? name : code,
      };

  static MlaMarketIndicator? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final price = _toDouble(raw['price_c_kg_cwt']);
    if (price == null) return null;
    final code = (raw['code'] as String?) ?? '';
    final name = (raw['name'] as String?) ?? code;
    if (code.isEmpty && name.isEmpty) return null;
    return MlaMarketIndicator(
      code: code,
      name: name,
      species: (raw['species'] as String?) ?? '',
      priceCentsPerKgCwt: price,
      changeCentsPerKgCwt: _toDouble(raw['change_c_kg_cwt']),
      date: (raw['date'] as String?) ?? '',
    );
  }
}

class MlaMarketSnapshot {
  const MlaMarketSnapshot({
    required this.available,
    required this.indicators,
    required this.source,
  });

  final bool available;
  final List<MlaMarketIndicator> indicators;
  final String source;

  static MlaMarketSnapshot? tryParse(Object? raw) {
    if (raw is! Map || raw['available'] != true) return null;
    final items = <MlaMarketIndicator>[];
    if (raw['indicators'] is List) {
      for (final entry in raw['indicators'] as List) {
        final parsed = MlaMarketIndicator.tryParse(entry);
        if (parsed != null) items.add(parsed);
      }
    }
    if (items.isEmpty) return null;
    final source = ((raw['source'] as String?) ?? '').trim();
    return MlaMarketSnapshot(
      available: true,
      indicators: items,
      source: source.isEmpty ? 'Meat & Livestock Australia (MLA)' : source,
    );
  }
}

double? _toDouble(Object? value) {
  if (value is num && value.isFinite) return value.toDouble();
  if (value is String) return double.tryParse(value);
  return null;
}

String _formatDateByLocale(String raw, String languageCode) {
  final head = raw.trim().length >= 10 ? raw.trim().substring(0, 10) : '';
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(head);
  if (match == null) return '';
  final y = match.group(1)!;
  final m = match.group(2)!;
  final d = match.group(3)!;
  return languageCode == 'en' ? '$d/$m/$y' : '$y-$m-$d';
}

String _weatherConditionLabel(
  RanchWeatherCurrent? current,
  String Function(String, [Map<String, Object>]) tr,
) {
  if (current == null) return '';
  final code = current.conditionCode.trim().toUpperCase();
  final key = switch (code) {
    'CLEAR' => 'weatherCondClear',
    'MOSTLY_CLEAR' => 'weatherCondMostlyClear',
    'PARTLY_CLOUDY' => 'weatherCondPartlyCloudy',
    'MOSTLY_CLOUDY' => 'weatherCondMostlyCloudy',
    'CLOUDY' => 'weatherCondCloudy',
    'FOG' => 'weatherCondFog',
    'LIGHT_RAIN' => 'weatherCondLightRain',
    'RAIN' => 'weatherCondRain',
    'HEAVY_RAIN' => 'weatherCondHeavyRain',
    'SHOWERS' || 'SCATTERED_SHOWERS' => 'weatherCondShowers',
    'THUNDERSTORM' => 'weatherCondThunderstorm',
    'WINDY' => 'weatherCondWindy',
    _ => null,
  };
  if (key != null) return tr(key);
  return current.description;
}

IconData _weatherIcon(String code, {required bool hasRainWarning}) {
  final norm = code.trim().toUpperCase();
  if (norm.contains('STORM')) return Icons.thunderstorm_outlined;
  if (norm.contains('RAIN') ||
      norm.contains('SHOWER') ||
      norm.contains('DRIZZLE')) {
    return Icons.water_drop_outlined;
  }
  if (norm.contains('WIND')) return Icons.air_rounded;
  if (norm.contains('CLOUD') || norm.contains('FOG')) {
    return hasRainWarning ? Icons.water_drop_outlined : Icons.cloud_outlined;
  }
  return Icons.wb_sunny_outlined;
}

String _formatTemp(double? value) => value == null ? '—' : '${value.round()}°C';

String _formatTempRange(double? low, double? high) {
  if (low == null && high == null) return '—';
  final lo = low == null ? '—' : '${low.round()}°';
  final hi = high == null ? '—' : '${high.round()}°';
  return '$lo/$hi';
}

String weatherDateLabel(
  String raw, {
  required DateTime now,
  required String? timeZone,
  required RanchStrings strings,
}) {
  final parsed = DateTime.tryParse(raw.trim());
  if (parsed == null) return '—';
  // 带偏移的预报区间是时间点，纯日期和无偏移日期已是当地日历日。
  final date = parsed.isUtc
      ? ranchDay(parsed, timeZone)
      : DateTime.utc(parsed.year, parsed.month, parsed.day);
  return switch (date.difference(ranchDay(now, timeZone)).inDays) {
    0 => strings.text('weatherToday'),
    1 => strings.text('weatherTomorrow'),
    _ => strings.text('weatherDay', {
      'weekday': strings.text('weatherWeekday${date.weekday}'),
      'day': date.day.toString().padLeft(2, '0'),
      'month': date.month.toString().padLeft(2, '0'),
    }),
  };
}

MoxtonWeatherDayItem _forecastItem(
  RanchWeatherDay day,
  RanchStrings strings,
  DateTime now,
  String? timeZone,
) {
  final chance = day.precipitationProbability;
  final amount = day.rainMm;
  final dry =
      !day.rainWarning &&
      (amount == null || amount == 0) &&
      (chance == null ? amount == 0 : chance <= 10);
  final rain = [
    if (chance != null)
      strings.text('weatherRainChance', {'chance': chance.round()}),
    if (amount != null && amount > 0)
      strings.text('weatherRainAmount', {'amount': amount.toStringAsFixed(1)}),
  ];
  String degrees(double? value) => value == null ? '—' : '${value.round()}°';
  return MoxtonWeatherDayItem(
    dateLabel: weatherDateLabel(
      day.date,
      now: now,
      timeZone: timeZone,
      strings: strings,
    ),
    tempRangeLabel: strings.text('weatherLowHigh', {
      'low': degrees(day.lowC),
      'high': degrees(day.highC),
    }),
    rainSummary: dry
        ? strings.text('weatherDry')
        : rain.isEmpty
        ? '—'
        : rain.join(' · '),
    rainWarning: day.rainWarning,
    dry: dry,
  );
}

/// 静默获取牧场天气；离线、失败或 available=false 时返回 null。
final ranchWeatherProvider = FutureProvider.autoDispose
    .family<RanchWeatherSnapshot?, RanchScope>((ref, scope) async {
      try {
        final client = ref.watch(cloudHttpClientProvider);
        final response = await client.request(
          'GET',
          '/ranches/${Uri.encodeComponent(scope.ranchId)}/weather',
          scope: scope,
        );
        return RanchWeatherSnapshot.tryParse(jsonDecode(response.body));
      } on Object {
        return null;
      }
    });

/// 静默获取澳洲 MLA 畜牧指标行情；离线、失败或 available=false 时返回 null。
final mlaMarketIndicatorsProvider = FutureProvider.autoDispose
    .family<MlaMarketSnapshot?, RanchScope>((ref, scope) async {
      try {
        final client = ref.watch(cloudHttpClientProvider);
        final response = await client.request(
          'GET',
          '/market/livestock-indicators?species=ALL',
          scope: scope,
        );
        return MlaMarketSnapshot.tryParse(jsonDecode(response.body));
      } on Object {
        return null;
      }
    });

void _openRanchWeatherForecastSheet(
  BuildContext context, {
  required RanchWeatherSnapshot snapshot,
  required String? timeZone,
  required String condition,
  required int warningCount,
}) {
  final strings = RanchStrings.of(context);
  final tr = strings.text;
  final current = snapshot.current;
  final metrics = <String>[
    if (current?.feelsLikeC != null)
      tr('weatherFeelsLike', {'temp': _formatTemp(current!.feelsLikeC)}),
    if (current?.humidityPercent != null)
      tr('weatherHumidity', {'percent': current!.humidityPercent!.round()}),
    if (current?.windSpeedKph != null)
      tr('weatherWind', {'kph': current!.windSpeedKph!.round()}),
  ];

  final now = DateTime.now();
  final days = [
    for (final day in snapshot.forecast)
      _forecastItem(day, strings, now, timeZone),
  ];

  showMoxtonSheet<void>(
    context,
    (_) => MoxtonWeatherForecastSheetContent(
      currentTemperature: _formatTemp(current?.temperatureC),
      currentCondition: condition,
      metrics: metrics,
      forecastHeader: tr('weatherForecastHeader'),
      rainAlertTag: tr('weatherRainAlert'),
      rainBannerText: warningCount > 0
          ? tr('weatherRainAlertBanner', {'count': warningCount})
          : null,
      days: days,
    ),
    title: tr('weatherTitle'),
  );
}

/// 首页顶栏右侧的紧凑天气胶囊（图标 + 温度）；离线或不可用时静默隐藏。
class RanchWeatherTopAction extends ConsumerWidget {
  const RanchWeatherTopAction({required this.scope, super.key});

  final RanchScope scope;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(ranchWeatherProvider(scope)).valueOrNull;
    if (snapshot == null || !snapshot.hasDisplayData) {
      return const SizedBox.shrink();
    }
    final tr = RanchStrings.of(context).text;
    final member = ref.watch(activeRanchMembershipProvider);
    final current = snapshot.current;
    final warningDays = snapshot.forecast
        .where((day) => day.rainWarning)
        .toList();
    final hasRainWarning = warningDays.isNotEmpty;
    final condition = _weatherConditionLabel(current, tr);
    final tempText = _formatTemp(
      current?.temperatureC ?? snapshot.forecast.firstOrNull?.highC,
    );
    final tooltipParts = <String>[
      tempText,
      if (condition.isNotEmpty) condition,
      if (hasRainWarning) tr('weatherRainAlert'),
    ];
    final tooltip = tooltipParts.join(' · ');

    return Padding(
      padding: const EdgeInsetsDirectional.only(end: MoxtonSpacing.inline),
      child: MoxtonWeatherCompactChip(
        key: const ValueKey('home-top-weather-btn'),
        temperatureText: tempText,
        icon: _weatherIcon(
          current?.conditionCode ?? '',
          hasRainWarning: hasRainWarning,
        ),
        hasRainWarning: hasRainWarning,
        tooltip: tooltip,
        semanticLabel: tooltip,
        onTap: () => _openRanchWeatherForecastSheet(
          context,
          snapshot: snapshot,
          timeZone: member?.id == scope.ranchId
              ? member?.ranch['time_zone'] as String?
              : null,
          condition: condition,
          warningCount: warningDays.length,
        ),
      ),
    );
  }
}

/// 首页顶部的天气胶囊区块；不可用时静默隐藏（零占位、零报错）。
class RanchWeatherPillSection extends ConsumerWidget {
  const RanchWeatherPillSection({
    required this.scope,
    this.bottomSpacing = MoxtonSpacing.iconGap,
    super.key,
  });

  final RanchScope scope;
  final double bottomSpacing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(ranchWeatherProvider(scope)).valueOrNull;
    if (snapshot == null || !snapshot.hasDisplayData) {
      return const SizedBox.shrink();
    }
    final tr = RanchStrings.of(context).text;
    final member = ref.watch(activeRanchMembershipProvider);
    final current = snapshot.current;
    final warningDays = snapshot.forecast
        .where((day) => day.rainWarning)
        .toList();
    final firstWarning = warningDays.firstOrNull;
    final condition = _weatherConditionLabel(current, tr);

    final subtitleParts = <String>[];
    if (snapshot.forecast.isNotEmpty) {
      final first = snapshot.forecast.first;
      final range = _formatTempRange(first.lowC, first.highC);
      if (range != '—') subtitleParts.add(range);
    }
    if (firstWarning == null && current?.windSpeedKph != null) {
      subtitleParts.add('${current!.windSpeedKph!.round()} km/h');
    }

    final warningLabel = firstWarning == null ? null : tr('weatherRainAlert');

    return Padding(
      padding: EdgeInsets.only(bottom: bottomSpacing),
      child: MoxtonWeatherPillBar(
        temperatureText: _formatTemp(current?.temperatureC),
        conditionText: condition,
        icon: _weatherIcon(
          current?.conditionCode ?? '',
          hasRainWarning: firstWarning != null,
        ),
        subtitleText: subtitleParts.join(' · '),
        rainWarningLabel: warningLabel,
        onTap: () => _openRanchWeatherForecastSheet(
          context,
          snapshot: snapshot,
          timeZone: member?.id == scope.ranchId
              ? member?.ranch['time_zone'] as String?
              : null,
          condition: condition,
          warningCount: warningDays.length,
        ),
      ),
    );
  }
}

/// 畜群与财务页的澳洲 MLA 行情卡区块；离线或 available=false 时静默隐藏。
class MlaMarketSection extends ConsumerWidget {
  const MlaMarketSection({
    required this.scope,
    this.topSpacing = 0,
    this.bottomSpacing = MoxtonSpacing.tight,
    super.key,
  });

  final RanchScope scope;
  final double topSpacing;
  final double bottomSpacing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(mlaMarketIndicatorsProvider(scope)).valueOrNull;
    if (snapshot == null ||
        !snapshot.available ||
        snapshot.indicators.isEmpty) {
      return const SizedBox.shrink();
    }
    final tr = RanchStrings.of(context).text;
    final language = Localizations.localeOf(context).languageCode;

    final quotes = [
      for (final item in snapshot.indicators)
        MoxtonMarketQuoteItem(
          code: item.code,
          label: item.displayLabel(tr),
          priceText: item.priceCentsPerKgCwt.toStringAsFixed(1),
          deltaText: _formatDelta(item.changeCentsPerKgCwt),
          deltaSign: _deltaSign(item.changeCentsPerKgCwt),
        ),
    ];

    final dates =
        snapshot.indicators
            .map((e) => e.date.trim())
            .where((d) => d.length >= 10)
            .toList()
          ..sort();
    final latestDate = dates.isEmpty
        ? ''
        : _formatDateByLocale(dates.last, language);
    final sourceBase = tr('mlaSourceLabel', {'source': snapshot.source});
    final sourceLine = latestDate.isEmpty
        ? sourceBase
        : '$sourceBase · $latestDate';

    return Padding(
      padding: EdgeInsets.only(top: topSpacing, bottom: bottomSpacing),
      child: MoxtonMarketIndicatorCard(
        title: tr('mlaMarketTitle'),
        unitLabel: tr('mlaUnitCwt'),
        sourceText: sourceLine,
        quotes: quotes,
      ),
    );
  }

  static String? _formatDelta(double? delta) {
    if (delta == null || !delta.isFinite) return null;
    if (delta > 0.04) return '+${delta.toStringAsFixed(1)}';
    if (delta < -0.04) return '-${delta.abs().toStringAsFixed(1)}';
    return '0.0';
  }

  static int _deltaSign(double? delta) {
    if (delta == null || !delta.isFinite) return 0;
    if (delta > 0.04) return 1;
    if (delta < -0.04) return -1;
    return 0;
  }
}
