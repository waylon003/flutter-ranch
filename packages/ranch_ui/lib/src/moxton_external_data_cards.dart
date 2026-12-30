import 'package:flutter/material.dart';

import 'moxton_components.dart';
import 'moxton_haptics.dart';
import 'moxton_theme.dart';

/// 牧场多日天气预报单日条目模型。
class MoxtonWeatherDayItem {
  const MoxtonWeatherDayItem({
    required this.dateLabel,
    required this.tempRangeLabel,
    required this.rainSummary,
    required this.rainWarning,
    this.dry = false,
  });

  final String dateLabel;
  final String tempRangeLabel;
  final String rainSummary;
  final bool rainWarning;
  final bool dry;
}

/// 首页顶栏紧凑天气胶囊（图标 + 温度，降雨预警时以琥珀色点缀，点击展开 7 日预报）。
class MoxtonWeatherCompactChip extends StatelessWidget {
  const MoxtonWeatherCompactChip({
    required this.temperatureText,
    required this.icon,
    this.hasRainWarning = false,
    this.tooltip,
    this.semanticLabel,
    this.onTap,
    super.key,
  });

  final String temperatureText;
  final IconData icon;
  final bool hasRainWarning;
  final String? tooltip;
  final String? semanticLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final isRainIcon =
        icon == Icons.water_drop_outlined ||
        icon == Icons.thunderstorm_outlined;
    final iconColor = hasRainWarning
        ? MoxtonColors.warning
        : isRainIcon
        ? MoxtonColors.info
        : MoxtonColors.accentBright;
    final surfaceColor = hasRainWarning
        ? Color.alphaBlend(
            MoxtonColors.warning.withValues(alpha: 0.12),
            MoxtonColors.surface,
          )
        : MoxtonColors.surface;
    final borderColor = hasRainWarning
        ? MoxtonColors.warning.withValues(alpha: 0.55)
        : MoxtonColors.border.withValues(alpha: 0.7);
    final label = semanticLabel ?? tooltip ?? temperatureText;

    return Tooltip(
      message: tooltip ?? temperatureText,
      child: Semantics(
        button: onTap != null,
        label: label,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(MoxtonRadius.pill),
            onTap: onTap == null
                ? null
                : () {
                    MoxtonHaptics.selection();
                    onTap!();
                  },
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: kMinInteractiveDimension,
                minHeight: kMinInteractiveDimension,
              ),
              child: Center(
                widthFactor: 1,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: surfaceColor,
                    borderRadius: BorderRadius.circular(MoxtonRadius.pill),
                    border: Border.all(color: borderColor),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: MoxtonIconSize.small, color: iconColor),
                      const SizedBox(width: 5),
                      Text(
                        temperatureText,
                        maxLines: 1,
                        softWrap: false,
                        style: text.labelLarge?.copyWith(
                          color: MoxtonColors.textPrimary,
                          fontWeight: FontWeight.w600,
                          fontFeatures: MoxtonType.figures,
                        ),
                      ),
                      if (hasRainWarning) ...[
                        const SizedBox(width: 5),
                        Container(
                          width: 6,
                          height: 6,
                          decoration: const BoxDecoration(
                            color: MoxtonColors.warning,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 首页顶部的单行紧凑天气条：遵循深炭黑层次 + 等宽数字，目标高度 <= 44dp。
class MoxtonWeatherPillBar extends StatelessWidget {
  const MoxtonWeatherPillBar({
    required this.temperatureText,
    required this.conditionText,
    required this.icon,
    this.subtitleText,
    this.rainWarningLabel,
    this.onTap,
    super.key,
  });

  final String temperatureText;
  final String conditionText;
  final IconData icon;
  final String? subtitleText;
  final String? rainWarningLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final hasWarning =
        rainWarningLabel != null && rainWarningLabel!.trim().isNotEmpty;
    final hasSubtitle = subtitleText != null && subtitleText!.trim().isNotEmpty;
    final isRainIcon =
        icon == Icons.water_drop_outlined ||
        icon == Icons.thunderstorm_outlined;
    final iconColor = hasWarning
        ? MoxtonColors.warning
        : isRainIcon
        ? MoxtonColors.info
        : MoxtonColors.accentBright;

    return MoxtonCard(
      onTap: onTap,
      borderRadius: MoxtonRadius.control,
      backgroundColor: MoxtonColors.surface,
      borderColor: hasWarning
          ? MoxtonColors.warning.withValues(alpha: 0.36)
          : MoxtonColors.border.withValues(alpha: 0.55),
      padding: const EdgeInsets.symmetric(
        horizontal: MoxtonSpacing.tight,
        vertical: 6,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compactWidth =
              constraints.maxWidth < 268 ||
              MediaQuery.textScalerOf(context).scale(14) > 16.5;
          final showSubtitleWithWarning =
              hasSubtitle && (!hasWarning || !compactWidth);
          return ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 28),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Icon(icon, size: 18, color: iconColor),
                const SizedBox(width: 6),
                Text(
                  temperatureText,
                  maxLines: 1,
                  softWrap: false,
                  style: text.titleSmall?.copyWith(
                    color: MoxtonColors.textPrimary,
                    fontWeight: FontWeight.w700,
                    fontFeatures: MoxtonType.figures,
                  ),
                ),
                if (conditionText.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      conditionText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(
                        color: MoxtonColors.textSecondary,
                      ),
                    ),
                  ),
                ] else
                  const Spacer(),
                if (showSubtitleWithWarning) ...[
                  const SizedBox(width: MoxtonSpacing.iconGap),
                  Flexible(
                    flex: 0,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: hasWarning ? 84 : 156,
                      ),
                      child: Text(
                        subtitleText!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: text.labelSmall?.copyWith(
                          color: MoxtonColors.textMuted,
                          fontFeatures: MoxtonType.figures,
                        ),
                      ),
                    ),
                  ),
                ],
                if (hasWarning) ...[
                  const SizedBox(width: 6),
                  Flexible(
                    flex: 0,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: MoxtonColors.warning.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(MoxtonRadius.label),
                        border: Border.all(
                          color: MoxtonColors.warning.withValues(alpha: 0.36),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.water_drop_outlined,
                            size: 12,
                            color: MoxtonColors.warning,
                          ),
                          const SizedBox(width: 3),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 108),
                            child: Text(
                              rainWarningLabel!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.labelSmall?.copyWith(
                                color: MoxtonColors.warning,
                                fontWeight: FontWeight.w600,
                                fontFeatures: MoxtonType.figures,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                if (onTap != null) ...[
                  const SizedBox(width: MoxtonSpacing.inline),
                  const Icon(
                    Icons.chevron_right,
                    size: MoxtonIconSize.small,
                    color: MoxtonColors.textMuted,
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 点击天气胶囊条展开的 7 日预报弹窗内容。
class MoxtonWeatherForecastSheetContent extends StatelessWidget {
  const MoxtonWeatherForecastSheetContent({
    required this.currentTemperature,
    required this.currentCondition,
    required this.metrics,
    required this.forecastHeader,
    required this.rainAlertTag,
    required this.days,
    this.rainBannerText,
    super.key,
  });

  final String currentTemperature;
  final String currentCondition;
  final List<String> metrics;
  final String forecastHeader;
  final String rainAlertTag;
  final String? rainBannerText;
  final List<MoxtonWeatherDayItem> days;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: MoxtonSpacing.tight),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(currentTemperature, style: MoxtonType.value),
                  if (currentCondition.isNotEmpty) ...[
                    const SizedBox(width: MoxtonSpacing.tight),
                    Expanded(
                      child: Text(
                        currentCondition,
                        style: text.titleMedium?.copyWith(
                          color: MoxtonColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              if (metrics.isNotEmpty) ...[
                const SizedBox(height: MoxtonSpacing.inline),
                Wrap(
                  spacing: MoxtonSpacing.tight,
                  runSpacing: MoxtonSpacing.inline,
                  children: [
                    for (final metric in metrics)
                      Text(
                        metric,
                        style: text.bodySmall?.copyWith(
                          color: MoxtonColors.textMuted,
                          fontFeatures: MoxtonType.figures,
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        if (rainBannerText != null && rainBannerText!.isNotEmpty) ...[
          MoxtonStatusBadge(
            label: rainBannerText!,
            color: MoxtonColors.warning,
            icon: Icons.water_drop_outlined,
          ),
          const SizedBox(height: MoxtonSpacing.tight),
        ],
        if (days.isNotEmpty) ...[
          const Divider(),
          const SizedBox(height: MoxtonSpacing.tight),
          Text(
            forecastHeader,
            style: text.labelMedium?.copyWith(
              color: MoxtonColors.textMuted,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: MoxtonSpacing.iconGap),
          for (var i = 0; i < days.length; i++) ...[
            if (i > 0) const Divider(),
            _WeatherRow(day: days[i], rainAlertTag: rainAlertTag),
          ],
        ],
      ],
    );
  }
}

class _WeatherRow extends StatelessWidget {
  const _WeatherRow({required this.day, required this.rainAlertTag});

  final MoxtonWeatherDayItem day;
  final String rainAlertTag;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final missing = day.rainSummary.isEmpty || day.rainSummary == '—';
    final muted = !day.rainWarning && (day.dry || missing);
    final color = day.rainWarning
        ? MoxtonColors.warning
        : muted
        ? MoxtonColors.textMuted
        : MoxtonColors.info;
    final rain = missing && day.rainWarning ? rainAlertTag : day.rainSummary;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: MoxtonSpacing.iconGap),
      child: Row(
        children: [
          Expanded(
            flex: 30,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(day.dateLabel, style: text.bodySmall),
            ),
          ),
          const SizedBox(width: MoxtonSpacing.inline),
          Expanded(
            flex: 44,
            child: Row(
              children: [
                if (!muted) ...[
                  Icon(
                    Icons.water_drop_outlined,
                    size: MoxtonIconSize.small,
                    color: color,
                  ),
                  const SizedBox(width: MoxtonSpacing.inline),
                ],
                Flexible(
                  child: Semantics(
                    label: day.rainWarning && !missing ? rainAlertTag : null,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        rain,
                        style: text.bodyMedium?.copyWith(
                          fontFeatures: MoxtonType.figures,
                          color: color,
                          fontWeight: muted
                              ? FontWeight.normal
                              : FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: MoxtonSpacing.inline),
          Expanded(
            flex: 26,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerEnd,
              child: Text(
                day.tempRangeLabel,
                style: text.bodySmall?.copyWith(
                  fontFeatures: MoxtonType.figures,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 澳洲 MLA 单条指标展示模型。
class MoxtonMarketQuoteItem {
  const MoxtonMarketQuoteItem({
    required this.code,
    required this.label,
    required this.priceText,
    this.deltaText,
    this.deltaSign = 0,
  });

  final String code;
  final String label;
  final String priceText;
  final String? deltaText;

  /// > 0 上涨， < 0 下跌， 0 持平。
  final int deltaSign;
}

/// 畜群 / 财务页的紧凑澳洲 MLA 指标行情卡：深炭黑分层 + tabularFigures + 克制色标。
class MoxtonMarketIndicatorCard extends StatelessWidget {
  const MoxtonMarketIndicatorCard({
    required this.title,
    required this.unitLabel,
    required this.sourceText,
    required this.quotes,
    super.key,
  });

  final String title;
  final String unitLabel;
  final String sourceText;
  final List<MoxtonMarketQuoteItem> quotes;

  @override
  Widget build(BuildContext context) {
    if (quotes.isEmpty) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme;
    return MoxtonCard(
      padding: const EdgeInsets.all(MoxtonSpacing.tight),
      borderRadius: MoxtonRadius.card,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(
                Icons.show_chart_rounded,
                size: MoxtonIconSize.small,
                color: MoxtonColors.accentBright,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.labelLarge?.copyWith(
                    color: MoxtonColors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: MoxtonSpacing.iconGap),
              Text(
                unitLabel,
                style: text.labelSmall?.copyWith(
                  color: MoxtonColors.textMuted,
                  fontFeatures: MoxtonType.figures,
                ),
              ),
            ],
          ),
          const SizedBox(height: MoxtonSpacing.iconGap),
          const Divider(),
          const SizedBox(height: MoxtonSpacing.iconGap),
          LayoutBuilder(
            builder: (context, constraints) {
              final scale = MediaQuery.textScalerOf(context).scale(14);
              final twoCols = constraints.maxWidth >= 280 && scale <= 20;
              final tileWidth = twoCols
                  ? (constraints.maxWidth - MoxtonSpacing.tight) / 2
                  : constraints.maxWidth;
              return Wrap(
                spacing: MoxtonSpacing.tight,
                runSpacing: MoxtonSpacing.tight,
                children: [
                  for (final quote in quotes)
                    SizedBox(
                      width: tileWidth,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: MoxtonSpacing.inline,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              quote.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.labelSmall?.copyWith(
                                color: MoxtonColors.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.baseline,
                              textBaseline: TextBaseline.alphabetic,
                              children: [
                                Flexible(
                                  child: Text(
                                    quote.priceText,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: text.titleMedium?.copyWith(
                                      color: MoxtonColors.textPrimary,
                                      fontWeight: FontWeight.w700,
                                      fontFeatures: MoxtonType.figures,
                                    ),
                                  ),
                                ),
                                if (quote.deltaText != null &&
                                    quote.deltaText!.isNotEmpty) ...[
                                  const SizedBox(width: 6),
                                  Text(
                                    quote.deltaText!,
                                    maxLines: 1,
                                    style: text.labelSmall?.copyWith(
                                      color: quote.deltaSign > 0
                                          ? MoxtonColors.success
                                          : quote.deltaSign < 0
                                          ? MoxtonColors.error
                                          : MoxtonColors.textMuted,
                                      fontWeight: FontWeight.w600,
                                      fontFeatures: MoxtonType.figures,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: MoxtonSpacing.iconGap),
          Text(
            sourceText,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: text.labelSmall?.copyWith(
              color: MoxtonColors.textMuted,
              fontFeatures: MoxtonType.figures,
            ),
          ),
        ],
      ),
    );
  }
}
