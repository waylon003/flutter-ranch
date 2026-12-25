import 'package:flutter/material.dart';

import 'moxton_components.dart';
import 'moxton_theme.dart';

/// 牧场多日天气预报单日条目模型。
class MoxtonWeatherDayItem {
  const MoxtonWeatherDayItem({
    required this.dateLabel,
    required this.tempRangeLabel,
    required this.rainSummary,
    required this.rainWarning,
  });

  final String dateLabel;
  final String tempRangeLabel;
  final String rainSummary;
  final bool rainWarning;
}

/// 牧场日程页顶部的紧凑天气胶囊条：遵循深炭黑层次 + 等宽数字 + 48dp 触控热区。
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
    final accentColor = hasWarning
        ? MoxtonColors.warning
        : MoxtonColors.accentBright;

    return MoxtonCard(
      onTap: onTap,
      borderRadius: MoxtonRadius.control,
      backgroundColor: MoxtonColors.surface,
      borderColor: hasWarning
          ? MoxtonColors.warning.withValues(alpha: 0.45)
          : MoxtonColors.border,
      padding: const EdgeInsets.symmetric(
        horizontal: MoxtonSpacing.tight,
        vertical: MoxtonSpacing.iconGap,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 36),
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: accentColor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(MoxtonRadius.label),
              ),
              child: Icon(
                icon,
                size: MoxtonIconSize.regular,
                color: accentColor,
              ),
            ),
            const SizedBox(width: MoxtonSpacing.tight),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Wrap(
                    spacing: MoxtonSpacing.iconGap,
                    runSpacing: MoxtonSpacing.inline,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        temperatureText,
                        style: text.titleMedium?.copyWith(
                          color: MoxtonColors.textPrimary,
                          fontWeight: FontWeight.w700,
                          fontFeatures: MoxtonType.figures,
                        ),
                      ),
                      if (conditionText.isNotEmpty)
                        Text(
                          conditionText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodySmall?.copyWith(
                            color: MoxtonColors.textSecondary,
                          ),
                        ),
                    ],
                  ),
                  if (subtitleText != null && subtitleText!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitleText!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.labelSmall?.copyWith(
                        color: MoxtonColors.textMuted,
                        fontFeatures: MoxtonType.figures,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (hasWarning) ...[
              const SizedBox(width: MoxtonSpacing.iconGap),
              Flexible(
                flex: 0,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: MoxtonSpacing.iconGap,
                    vertical: MoxtonSpacing.inline,
                  ),
                  decoration: BoxDecoration(
                    color: MoxtonColors.warning.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(MoxtonRadius.pill),
                    border: Border.all(
                      color: MoxtonColors.warning.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.water_drop_outlined,
                        size: 14,
                        color: MoxtonColors.warning,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        rainWarningLabel!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.labelSmall?.copyWith(
                          color: MoxtonColors.warning,
                          fontWeight: FontWeight.w600,
                          fontFeatures: MoxtonType.figures,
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
                size: MoxtonIconSize.regular,
                color: MoxtonColors.textMuted,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 点击天气胶囊条展开的 7 日预报弹窗内容。
class MoxtonWeatherForecastSheetContent extends StatelessWidget {
  const MoxtonWeatherForecastSheetContent({
    required this.currentTemperature,
    required this.currentCondition,
    required this.metricsSummary,
    required this.forecastHeader,
    required this.rainAlertTag,
    required this.days,
    this.rainBannerText,
    super.key,
  });

  final String currentTemperature;
  final String currentCondition;
  final String metricsSummary;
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
        MoxtonCard(
          backgroundColor: MoxtonColors.surface,
          padding: const EdgeInsets.all(MoxtonSpacing.tight),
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
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleMedium?.copyWith(
                          color: MoxtonColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              if (metricsSummary.isNotEmpty) ...[
                const SizedBox(height: MoxtonSpacing.inline),
                Text(
                  metricsSummary,
                  style: text.bodySmall?.copyWith(
                    color: MoxtonColors.textMuted,
                    fontFeatures: MoxtonType.figures,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (rainBannerText != null && rainBannerText!.isNotEmpty) ...[
          const SizedBox(height: MoxtonSpacing.tight),
          MoxtonStatusBadge(
            label: rainBannerText!,
            color: MoxtonColors.warning,
            icon: Icons.water_drop_outlined,
          ),
        ],
        if (days.isNotEmpty) ...[
          const SizedBox(height: MoxtonSpacing.regular),
          Text(
            forecastHeader,
            style: text.labelLarge?.copyWith(color: MoxtonColors.textSecondary),
          ),
          const SizedBox(height: MoxtonSpacing.iconGap),
          for (final day in days) ...[
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: MoxtonSpacing.tight,
                vertical: MoxtonSpacing.iconGap,
              ),
              decoration: BoxDecoration(
                color: day.rainWarning
                    ? MoxtonColors.warning.withValues(alpha: 0.12)
                    : MoxtonColors.surface,
                borderRadius: BorderRadius.circular(MoxtonRadius.control),
                border: Border.all(
                  color: day.rainWarning
                      ? MoxtonColors.warning.withValues(alpha: 0.4)
                      : MoxtonColors.border,
                ),
              ),
              child: SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: MoxtonSpacing.iconGap,
                  runSpacing: MoxtonSpacing.inline,
                  children: [
                    Text(
                      day.dateLabel,
                      maxLines: 1,
                      style: text.bodySmall?.copyWith(
                        color: MoxtonColors.textPrimary,
                        fontWeight: FontWeight.w600,
                        fontFeatures: MoxtonType.figures,
                      ),
                    ),
                    Text(
                      day.tempRangeLabel,
                      maxLines: 1,
                      style: text.bodySmall?.copyWith(
                        color: MoxtonColors.textSecondary,
                        fontFeatures: MoxtonType.figures,
                      ),
                    ),
                    Text(
                      day.rainSummary,
                      maxLines: 1,
                      style: text.labelSmall?.copyWith(
                        color: day.rainWarning
                            ? MoxtonColors.warning
                            : MoxtonColors.info,
                        fontWeight: FontWeight.w600,
                        fontFeatures: MoxtonType.figures,
                      ),
                    ),
                    if (day.rainWarning)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: MoxtonColors.warning.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(
                            MoxtonRadius.pill,
                          ),
                        ),
                        child: Text(
                          rainAlertTag,
                          style: text.labelSmall?.copyWith(
                            color: MoxtonColors.warning,
                            fontWeight: FontWeight.w600,
                            fontSize: 11,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: MoxtonSpacing.iconGap),
          ],
        ],
      ],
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
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: MoxtonSpacing.iconGap,
                  vertical: 2,
                ),
                decoration: BoxDecoration(
                  color: MoxtonColors.surfaceRaised,
                  borderRadius: BorderRadius.circular(MoxtonRadius.pill),
                  border: Border.all(color: MoxtonColors.border),
                ),
                child: Text(
                  unitLabel,
                  style: text.labelSmall?.copyWith(
                    color: MoxtonColors.textSecondary,
                    fontFeatures: MoxtonType.figures,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: MoxtonSpacing.tight),
          LayoutBuilder(
            builder: (context, constraints) {
              final scale = MediaQuery.textScalerOf(context).scale(14);
              final twoCols = constraints.maxWidth >= 280 && scale <= 20;
              final tileWidth = twoCols
                  ? (constraints.maxWidth - MoxtonSpacing.iconGap) / 2
                  : constraints.maxWidth;
              return Wrap(
                spacing: MoxtonSpacing.iconGap,
                runSpacing: MoxtonSpacing.iconGap,
                children: [
                  for (final quote in quotes)
                    SizedBox(
                      width: tileWidth,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: MoxtonSpacing.tight,
                          vertical: MoxtonSpacing.iconGap,
                        ),
                        decoration: BoxDecoration(
                          color: MoxtonColors.surfaceRaised,
                          borderRadius: BorderRadius.circular(
                            MoxtonRadius.control,
                          ),
                          border: Border.all(color: MoxtonColors.border),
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
