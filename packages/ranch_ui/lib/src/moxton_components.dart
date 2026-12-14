import 'package:flutter/material.dart';

import 'moxton_theme.dart';

class MoxtonCard extends StatelessWidget {
  const MoxtonCard({
    required this.child,
    this.padding = const EdgeInsets.all(MoxtonSpace.md),
    this.backgroundColor = MoxtonColors.surface,
    this.borderRadius = MoxtonRadius.card,
    this.borderColor = MoxtonColors.border,
    this.clipBehavior = Clip.antiAlias,
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color backgroundColor;
  final double borderRadius;
  final Color borderColor;
  final Clip clipBehavior;

  @override
  Widget build(BuildContext context) => Container(
    clipBehavior: clipBehavior,
    padding: padding,
    decoration: BoxDecoration(
      color: backgroundColor,
      borderRadius: BorderRadius.circular(borderRadius),
      border: Border.all(color: borderColor),
    ),
    child: child,
  );
}

class MoxtonSectionTitle extends StatelessWidget {
  const MoxtonSectionTitle({
    required this.title,
    this.subtitle,
    this.trailing,
    super.key,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            if (subtitle != null) ...[
              const SizedBox(height: MoxtonSpace.xxs),
              Text(subtitle!, style: Theme.of(context).textTheme.bodyMedium),
            ],
          ],
        ),
      ),
      if (trailing != null) ...[
        const SizedBox(width: MoxtonSpace.sm),
        trailing!,
      ],
    ],
  );
}

class MoxtonStatusBadge extends StatelessWidget {
  const MoxtonStatusBadge({
    required this.label,
    required this.color,
    this.icon,
    super.key,
  });

  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 32),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(MoxtonRadius.pill),
      border: Border.all(color: color.withValues(alpha: 0.36)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: MoxtonIconSize.small, color: color),
          const SizedBox(width: 6),
        ],
        Flexible(
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );
}

class MoxtonAdaptiveHeader extends StatelessWidget {
  const MoxtonAdaptiveHeader({
    required this.title,
    required this.status,
    super.key,
  });
  final Widget title;
  final Widget status;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final compactWidth = Localizations.localeOf(context).languageCode == 'zh'
          ? 280
          : 360;
      if (constraints.maxWidth < compactWidth ||
          MediaQuery.textScalerOf(context).scale(16) > 19) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [title, const SizedBox(height: 12), status],
        );
      }
      return Row(
        children: [
          Expanded(child: title),
          const SizedBox(width: 12),
          status,
        ],
      );
    },
  );
}

class MoxtonBrandMark extends StatelessWidget {
  const MoxtonBrandMark({this.size = 76, super.key});

  final double size;

  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/moxton_sheep.png',
    package: 'ranch_ui',
    width: size,
    height: size,
    fit: BoxFit.contain,
    semanticLabel: 'Moxton',
  );
}

/// 供后续云端登录入口使用的 Moxton 品牌表单。
///
/// 组件不管理认证状态或网络请求，由宿主在接入 Go 登录流程时提供回调。
class MoxtonSignInCard extends StatelessWidget {
  const MoxtonSignInCard({
    required this.onSubmit,
    required this.onRequestCode,
    this.footer,
    super.key,
  });

  final VoidCallback onSubmit;
  final VoidCallback onRequestCode;
  final Widget? footer;

  String _text(BuildContext context, String zh, String en) =>
      Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

  @override
  Widget build(BuildContext context) => MoxtonCard(
    padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
    backgroundColor: MoxtonColors.surface,
    borderRadius: MoxtonRadius.large,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(child: MoxtonBrandMark(size: 84)),
        const SizedBox(height: 4),
        Center(
          child: Text(
            'Moxton',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              color: MoxtonColors.accentBright,
              letterSpacing: 0.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(height: 22),
        TextField(
          keyboardType: TextInputType.phone,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.person_outline),
            hintText: _text(context, '手机号或邮箱', 'Phone or email'),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.pin_outlined),
                  hintText: _text(context, '验证码', 'Verification code'),
                ),
              ),
            ),
            const SizedBox(width: 10),
            TextButton(
              onPressed: onRequestCode,
              child: Text(_text(context, '获取验证码', 'Get code')),
            ),
          ],
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: onSubmit,
          child: Text(_text(context, '登录 / 注册', 'Sign in / Register')),
        ),
        if (footer != null) ...[const SizedBox(height: 12), footer!],
      ],
    ),
  );
}
