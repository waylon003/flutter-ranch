import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';
import 'map_interaction.dart';
import 'ranch_pages.dart';
import 'system_pages.dart';

String identityText(
  BuildContext context,
  String key, [
  Map<String, Object> args = const {},
]) => RanchStrings.of(context).text(key, args);
String identityLocale(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'zh' ? 'zh-CN' : 'en-AU';
String identityFailure(BuildContext context, Object error) {
  if (error is! RanchFailure) return identityText(context, 'failureGeneric');
  final key = switch (error.code) {
    'RECENT_LOGIN_REQUIRED' => 'reauthRequired',
    'RANCH_NOT_EMPTY' => 'ranchNotEmpty',
    _ => switch (error.kind) {
      FailureKind.network => 'failureNetwork',
      FailureKind.unauthorized => 'failureAuth',
      FailureKind.forbidden => 'permissionDenied',
      FailureKind.validation => 'failureValidation',
      FailureKind.rateLimited => 'failureRateLimit',
      FailureKind.conflict => 'failureConflict',
      _ => 'failureGeneric',
    },
  };
  return '${identityText(context, key)}${error.requestId == null ? '' : '\n${identityText(context, 'requestId', {'id': error.requestId!})}'}';
}

void identityMessage(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
Future<void> identityReauthenticate(BuildContext context) async =>
    Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute(
        builder: (_) => const RanchSignInPage(reauthentication: true),
      ),
    );

/// 首页日常切换牧场的底部选择器，覆盖底部 Tab；创建牧场与处理邀请进入完整页面。
Future<void> showRanchSwitcherSheet(BuildContext context) async {
  final openFull = await showMoxtonSheet<bool>(
    context,
    (_) => const _RanchSwitcherSheet(),
  );
  if (openFull == true && context.mounted) {
    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(builder: (_) => const RanchSelectionPage()),
    );
  }
}

class _RanchSwitcherSheet extends ConsumerStatefulWidget {
  const _RanchSwitcherSheet();

  @override
  ConsumerState<_RanchSwitcherSheet> createState() =>
      _RanchSwitcherSheetState();
}

class _RanchSwitcherSheetState extends ConsumerState<_RanchSwitcherSheet> {
  var _busy = false;
  String? _error;

  Future<void> _select(RanchMembership ranch, String? activeId) async {
    if (_busy) return;
    if (ranch.id == activeId) {
      Navigator.pop(context, false);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(ranchIdentityControllerProvider).selectRanch(ranch.id);
      if (mounted) Navigator.pop(context, false);
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = identityFailure(context, error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ranches = ref.watch(ranchMembershipsProvider);
    final activeId = ref.watch(activeRanchIdProvider);
    final authorized = ref.watch(ranchCloudAuthorizedProvider);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MoxtonSheetTitle(
          identityText(context, 'switchRanch'),
          subtitle: identityText(context, 'switchRanchNotice'),
        ),
        if (_busy) ...[
          const SizedBox(height: MoxtonSpacing.tight),
          const LinearProgressIndicator(),
        ],
        if (!authorized) ...[
          const SizedBox(height: MoxtonSpacing.tight),
          Text(
            identityText(context, 'sessionPaused'),
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: MoxtonColors.warning),
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: MoxtonSpacing.tight),
          Semantics(
            liveRegion: true,
            child: Text(
              _error!,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: MoxtonColors.error),
            ),
          ),
        ],
        const SizedBox(height: MoxtonSpacing.tight),
        for (final ranch in ranches)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(ranch.name),
            subtitle: Text(identityText(context, ranch.role.name)),
            trailing: activeId == ranch.id
                ? const Icon(Icons.check, color: MoxtonColors.accentBright)
                : null,
            onTap: _busy ? null : () => _select(ranch, activeId),
          ),
        const Divider(),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.add),
          title: Text(identityText(context, 'manageRanchesAndInvites')),
          trailing: const Icon(
            Icons.chevron_right,
            color: MoxtonColors.textMuted,
          ),
          onTap: _busy ? null : () => Navigator.pop(context, true),
        ),
      ],
    );
  }
}

class IdentityScaffold extends StatelessWidget {
  const IdentityScaffold({
    required this.title,
    required this.children,
    this.busy = false,
    this.error,
    super.key,
  });
  final String title;
  final List<Widget> children;
  final bool busy;
  final String? error;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      toolbarHeight: MediaQuery.textScalerOf(context).scale(56).clamp(56, 112),
      title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
    ),
    body: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: SingleChildScrollView(
          padding: MoxtonSpacing.pageInsets(context),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (busy) const LinearProgressIndicator(),
              if (error != null) ...[
                Semantics(
                  liveRegion: true,
                  child: Text(
                    error!,
                    style: const TextStyle(color: MoxtonColors.error),
                  ),
                ),
                const SizedBox(height: MoxtonSpacing.regular),
              ],
              ...children,
            ],
          ),
        ),
      ),
    ),
  );
}

class RanchSplashPage extends StatelessWidget {
  const RanchSplashPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const MoxtonBrandMark(),
            const SizedBox(height: MoxtonSpacing.section),
            const CircularProgressIndicator(),
            const SizedBox(height: MoxtonSpacing.regular),
            Text(identityText(context, 'restoreSession')),
          ],
        ),
      ),
    ),
  );
}

class RanchSignInPage extends ConsumerStatefulWidget {
  const RanchSignInPage({this.reauthentication = false, super.key});
  final bool reauthentication;
  @override
  ConsumerState<RanchSignInPage> createState() => _RanchSignInPageState();
}

class _RanchSignInPageState extends ConsumerState<RanchSignInPage> {
  final _form = GlobalKey<FormState>();
  final _identifier = TextEditingController();
  final _secret = TextEditingController();
  final _newPassword = TextEditingController();
  String? _error;
  Map<String, dynamic>? _legal;
  String? _legalLocale;
  String? _challengeId;
  String? _challengeIdentifier;
  String? _expectedUserId;
  bool _accepted = false,
      _password = true,
      _reset = false,
      _busy = false,
      _showPassword = false;
  late final _legalTap = TapGestureRecognizer()..onTap = _openLegal;
  int _retrySeconds = 0;
  Timer? _timer;
  RanchIdentityController get controller =>
      ref.read(ranchIdentityControllerProvider);
  @override
  void initState() {
    super.initState();
    if (kDebugMode && const bool.fromEnvironment('ALLOW_DEV_SIGN_IN_PREFILL')) {
      _identifier.text = const String.fromEnvironment('DEV_SIGN_IN_IDENTIFIER');
      _secret.text = const String.fromEnvironment('DEV_SIGN_IN_PASSWORD');
    }
    if (widget.reauthentication) {
      _expectedUserId = ref.read(ranchAuthSessionProvider)?.userId;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final locale = identityLocale(context);
    if (_legalLocale == locale) return;
    _legalLocale = locale;
    _loadLegal(locale);
  }

  Future<void> _loadLegal(String locale) async {
    try {
      final legal = await controller.legal(locale);
      if (mounted) {
        setState(() {
          _legal = legal;
          _error = null;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = identityFailure(context, error));
    }
  }

  @override
  void dispose() {
    _legalTap.dispose();
    _timer?.cancel();
    _identifier.dispose();
    _secret.dispose();
    _newPassword.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) {
        if (error is RanchFailure && error.retryAfter != null) {
          _startCountdown(error.retryAfter!.inSeconds);
        }
        setState(() => _error = identityFailure(context, error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _startCountdown(int seconds) {
    _retrySeconds = seconds;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _retrySeconds <= 1) {
        timer.cancel();
        if (mounted) setState(() => _retrySeconds = 0);
      } else {
        setState(() => _retrySeconds--);
      }
    });
  }

  Future<void> _requestCode() => _run(() async {
    final identifier = LoginIdentifier.parse(_identifier.text);
    final challenge = await controller.challenge(
      _identifier.text,
      identityLocale(context),
      purpose: _reset ? 'reset_password' : 'login',
    );
    if (!mounted) return;
    setState(() {
      _challengeId = challenge['challenge_id'] as String;
      _challengeIdentifier = identifier.value;
    });
    _startCountdown(challenge['retry_after'] as int);
  });
  Future<void> _submit() => _run(() async {
    if (!_form.currentState!.validate()) return;
    if (_reset) {
      await controller.resetPassword(
        _challengeId!,
        _secret.text,
        _newPassword.text,
      );
      if (mounted) {
        identityMessage(context, identityText(context, 'resetDone'));
        setState(() {
          _reset = false;
          _password = true;
          _secret.clear();
          _challengeId = null;
        });
      }
      return;
    }
    if (!_accepted || _legal == null) {
      throw const RanchFailure(FailureKind.validation);
    }
    await controller.signIn(
      input: _identifier.text,
      secret: _secret.text,
      legalVersion: _legal!['version'] as String,
      password: _password,
      challengeId: _challengeId,
      expectedUserId: _expectedUserId,
    );
    if (mounted && widget.reauthentication) Navigator.pop(context);
  });
  void _mode({bool? password, bool? reset}) => setState(() {
    _password = password ?? _password;
    _reset = reset ?? _reset;
    _challengeId = null;
    _challengeIdentifier = null;
    _secret.clear();
    _error = null;
  });
  void _openLegal() {
    if (_legal == null) {
      unawaited(_loadLegal(identityLocale(context)));
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => RanchLegalPage(documents: _legal),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final passwordMode = _password && !_reset;
    final title = identityText(
      context,
      _reset
          ? 'forgotPassword'
          : widget.reauthentication
          ? 'reauth'
          : 'signInTitle',
    );
    final codeWidth = MediaQuery.textScalerOf(context).scale(116);
    final codeBelow =
        MediaQuery.sizeOf(context).width - 2 * MoxtonSpacing.login <
        codeWidth * 2 + kMinInteractiveDimension;
    final codeButton = SizedBox(
      width: codeWidth,
      child: TextButton(
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(
            horizontal: MoxtonSpacing.iconGap,
          ),
        ),
        onPressed: _busy || _retrySeconds > 0 ? null : _requestCode,
        child: Text(
          identityText(context, _retrySeconds > 0 ? 'retryCode' : 'getCode', {
            'seconds': _retrySeconds,
          }),
        ),
      ),
    );
    return Scaffold(
      appBar: widget.reauthentication || _reset
          ? AppBar(title: Text(title))
          : null,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: ListView(
              padding: const EdgeInsets.symmetric(
                horizontal: MoxtonSpacing.login,
                vertical: MoxtonSpacing.section,
              ),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                if (!widget.reauthentication && !_reset) ...[
                  const Center(child: MoxtonBrandMark()),
                  const SizedBox(height: MoxtonSpacing.section),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: MoxtonSpacing.tight),
                  Text(
                    identityText(context, 'loginIntro'),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: MoxtonSpacing.section),
                ],
                Form(
                  key: _form,
                  child: AutofillGroup(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextFormField(
                          controller: _identifier,
                          enabled: !_busy,
                          autofillHints: const [AutofillHints.username],
                          textInputAction: TextInputAction.next,
                          keyboardType: TextInputType.emailAddress,
                          style: Theme.of(context).textTheme.bodyLarge,
                          decoration: InputDecoration(
                            labelText: identityText(context, 'loginIdentifier'),
                            helperText: identityText(context, 'identifierHint'),
                            helperMaxLines: 2,
                            prefixIcon: const Icon(Icons.person_outline),
                          ),
                          onChanged: (_) => _challengeId = null,
                          validator: (value) {
                            try {
                              LoginIdentifier.parse(value ?? '');
                              return null;
                            } catch (_) {
                              return identityText(context, 'failureValidation');
                            }
                          },
                        ),
                        const SizedBox(height: MoxtonSpacing.tight),
                        TextFormField(
                          controller: _secret,
                          enabled: !_busy,
                          obscureText: passwordMode && !_showPassword,
                          autofillHints: passwordMode
                              ? const [AutofillHints.password]
                              : const [AutofillHints.oneTimeCode],
                          textInputAction: _reset
                              ? TextInputAction.next
                              : TextInputAction.done,
                          keyboardType: passwordMode
                              ? TextInputType.visiblePassword
                              : TextInputType.number,
                          style: Theme.of(context).textTheme.bodyLarge,
                          decoration: InputDecoration(
                            labelText: identityText(
                              context,
                              passwordMode ? 'password' : 'code',
                            ),
                            prefixIcon: Icon(
                              passwordMode
                                  ? Icons.lock_outline
                                  : Icons.pin_outlined,
                            ),
                            suffixIcon: passwordMode
                                ? IconButton(
                                    tooltip: identityText(
                                      context,
                                      _showPassword
                                          ? 'hidePassword'
                                          : 'showPassword',
                                    ),
                                    onPressed: () => setState(
                                      () => _showPassword = !_showPassword,
                                    ),
                                    icon: Icon(
                                      _showPassword
                                          ? Icons.visibility_off_outlined
                                          : Icons.visibility_outlined,
                                    ),
                                  )
                                : codeBelow
                                ? null
                                : codeButton,
                          ),
                          validator: (value) {
                            if (passwordMode) {
                              return value?.isNotEmpty == true
                                  ? null
                                  : identityText(context, 'failureValidation');
                            }
                            if (!RegExp(r'^[0-9]{6}$').hasMatch(value ?? '') ||
                                _challengeId == null) {
                              return identityText(context, 'failureValidation');
                            }
                            try {
                              if (LoginIdentifier.parse(
                                    _identifier.text,
                                  ).value !=
                                  _challengeIdentifier) {
                                return identityText(
                                  context,
                                  'failureValidation',
                                );
                              }
                            } catch (_) {
                              return identityText(context, 'failureValidation');
                            }
                            return null;
                          },
                        ),
                        if (!passwordMode && codeBelow) ...[
                          const SizedBox(height: MoxtonSpacing.tight),
                          Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: codeButton,
                          ),
                        ],
                        if (_reset) ...[
                          const SizedBox(height: MoxtonSpacing.tight),
                          TextFormField(
                            controller: _newPassword,
                            enabled: !_busy,
                            obscureText: true,
                            decoration: InputDecoration(
                              labelText: identityText(context, 'newPassword'),
                              prefixIcon: const Icon(Icons.lock_reset_outlined),
                            ),
                            validator: (value) =>
                                value != null &&
                                    value.length >= 12 &&
                                    value.length <= 128
                                ? null
                                : identityText(context, 'failureValidation'),
                          ),
                        ],
                        const SizedBox(height: MoxtonSpacing.tight),
                        if (!_reset)
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              TextButton(
                                onPressed: _busy
                                    ? null
                                    : () => _mode(
                                        password: !_password,
                                        reset: false,
                                      ),
                                child: Text(
                                  identityText(
                                    context,
                                    _password ? 'useCode' : 'usePassword',
                                  ),
                                ),
                              ),
                              if (_password)
                                TextButton(
                                  onPressed: _busy
                                      ? null
                                      : () =>
                                            _mode(password: false, reset: true),
                                  child: Text(
                                    identityText(context, 'forgotPassword'),
                                  ),
                                ),
                            ],
                          ),
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: MoxtonSpacing.tight,
                            ),
                            child: Semantics(
                              liveRegion: true,
                              child: Text(
                                _error!,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: MoxtonColors.error),
                              ),
                            ),
                          ),
                        if (!_reset) ...[
                          const SizedBox(height: MoxtonSpacing.tight),
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            value: _accepted,
                            onChanged: _busy
                                ? null
                                : (value) => setState(
                                    () => _accepted = value ?? false,
                                  ),
                            title: Text.rich(
                              TextSpan(
                                style: Theme.of(context).textTheme.bodySmall,
                                children: [
                                  TextSpan(
                                    text: identityText(
                                      context,
                                      'loginAgreementLead',
                                    ),
                                  ),
                                  TextSpan(
                                    text: identityText(context, 'legal'),
                                    style: const TextStyle(
                                      color: MoxtonColors.accentBright,
                                    ),
                                    recognizer: _legalTap,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (_legal == null)
                            Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: TextButton(
                                onPressed: () =>
                                    _loadLegal(identityLocale(context)),
                                child: Text(
                                  identityText(context, 'legalLoading'),
                                ),
                              ),
                            ),
                        ],
                        const SizedBox(height: MoxtonSpacing.regular),
                        ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 54),
                          child: FilledButton(
                            onPressed:
                                _busy ||
                                    (!_reset && (!_accepted || _legal == null))
                                ? null
                                : _submit,
                            child: _busy
                                ? const SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Text(
                                    identityText(
                                      context,
                                      _reset ? 'forgotPassword' : 'signIn',
                                    ),
                                  ),
                          ),
                        ),
                        if (_reset)
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => _mode(password: true, reset: false),
                            child: Text(identityText(context, 'usePassword')),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class RanchSelectionPage extends ConsumerStatefulWidget {
  const RanchSelectionPage({super.key});
  @override
  ConsumerState<RanchSelectionPage> createState() => _RanchSelectionPageState();
}

class _RanchSelectionPageState extends ConsumerState<RanchSelectionPage> {
  List<Map<String, dynamic>> _invitations = [];
  String? _error;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    Future.microtask(_refresh);
  }

  Future<void> _refresh() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final controller = ref.read(ranchIdentityControllerProvider);
      await controller.refreshIdentity();
      final invites = await controller.invitations();
      if (mounted) setState(() => _invitations = invites);
    } catch (error) {
      if (mounted) setState(() => _error = identityFailure(context, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _select(RanchMembership ranch) async {
    try {
      await ref.read(ranchIdentityControllerProvider).selectRanch(ranch.id);
      if (mounted && Navigator.canPop(context)) Navigator.pop(context);
    } catch (error) {
      if (mounted) setState(() => _error = identityFailure(context, error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final ranches = ref.watch(ranchMembershipsProvider);
    return IdentityScaffold(
      title: identityText(context, 'selectRanch'),
      busy: _busy,
      error: _error,
      children: [
        if (!ref.watch(ranchCloudAuthorizedProvider))
          Padding(
            padding: const EdgeInsets.only(bottom: MoxtonSpacing.regular),
            child: Text(identityText(context, 'sessionPaused')),
          ),
        if (ranches.isNotEmpty) ...[
          Text(identityText(context, 'switchRanchNotice')),
          const SizedBox(height: MoxtonSpacing.regular),
        ],
        if (ranches.isEmpty)
          MoxtonCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  identityText(context, 'noRanches'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: MoxtonSpacing.tight),
                Text(identityText(context, 'ranchOnboarding')),
              ],
            ),
          ),
        if (ranches.isNotEmpty)
          MoxtonCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final (index, ranch) in ranches.indexed) ...[
                  if (index > 0)
                    const Divider(
                      indent: MoxtonSpacing.card,
                      endIndent: MoxtonSpacing.card,
                    ),
                  ListTile(
                    title: Text(ranch.name),
                    subtitle: Text(identityText(context, ranch.role.name)),
                    trailing: ref.watch(activeRanchIdProvider) == ranch.id
                        ? const Icon(
                            Icons.check_circle,
                            color: MoxtonColors.accentBright,
                          )
                        : const Icon(
                            Icons.chevron_right,
                            color: MoxtonColors.textMuted,
                          ),
                    onTap: _busy ? null : () => _select(ranch),
                  ),
                ],
              ],
            ),
          ),
        const SizedBox(height: MoxtonSpacing.regular),
        FilledButton.icon(
          onPressed: _busy
              ? null
              : () async {
                  await Navigator.push<void>(
                    context,
                    MaterialPageRoute(builder: (_) => const RanchEditPage()),
                  );
                  if (mounted) _refresh();
                },
          icon: const Icon(Icons.add),
          label: Text(identityText(context, 'createRanch')),
        ),
        const SizedBox(height: MoxtonSpacing.section),
        MoxtonSectionTitle(title: identityText(context, 'invitation')),
        const SizedBox(height: MoxtonSpacing.tight),
        if (!_busy && _invitations.isEmpty)
          MoxtonCard(
            child: Text(
              identityText(context, 'noInvitations'),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        if (_invitations.isNotEmpty)
          MoxtonCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final (index, invite) in _invitations.indexed) ...[
                  if (index > 0)
                    const Divider(
                      indent: MoxtonSpacing.card,
                      endIndent: MoxtonSpacing.card,
                    ),
                  ListTile(
                    title: Text(invite['ranch_name'] as String),
                    subtitle: Text(
                      '${identityText(context, invite['role'] as String)} · ${identityText(context, 'expiresAt', {'time': invite['expires_at'] as String})}',
                    ),
                    trailing: TextButton(
                      onPressed: _busy
                          ? null
                          : () async {
                              setState(() => _busy = true);
                              try {
                                await ref
                                    .read(ranchIdentityControllerProvider)
                                    .acceptInvitation(invite['id'] as String);
                                await _refresh();
                              } catch (error) {
                                if (mounted) {
                                  setState(() {
                                    _busy = false;
                                    _error = identityFailure(context, error);
                                  });
                                }
                              }
                            },
                      child: Text(identityText(context, 'acceptInvitation')),
                    ),
                  ),
                ],
              ],
            ),
          ),
        const SizedBox(height: MoxtonSpacing.regular),
        OutlinedButton(
          onPressed: _busy ? null : _refresh,
          child: Text(identityText(context, 'refresh')),
        ),
        if (!ref.watch(ranchCloudAuthorizedProvider))
          TextButton(
            onPressed: () => identityReauthenticate(context),
            child: Text(identityText(context, 'reauth')),
          ),
      ],
    );
  }
}

class RanchEditPage extends ConsumerStatefulWidget {
  const RanchEditPage({this.membership, super.key});
  final RanchMembership? membership;
  @override
  ConsumerState<RanchEditPage> createState() => _RanchEditPageState();
}

String _newPlacesSessionToken() {
  final random = math.Random.secure();
  String hex(int count) =>
      List.generate(count, (_) => random.nextInt(16).toRadixString(16)).join();
  return '${hex(8)}-${hex(4)}-4${hex(3)}-${(8 + random.nextInt(4)).toRadixString(16)}${hex(3)}-${hex(12)}';
}

class _RanchEditPageState extends ConsumerState<RanchEditPage> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name, _locality, _address;
  late String _state, _timeZone;
  String? _selectedLocality, _error;
  double? _latitude, _longitude;
  List<Map<String, dynamic>> _results = [];
  List<Map<String, dynamic>> _addressSuggestions = [];
  bool _busy = false;
  bool _searchingAddress = false;
  Timer? _searchDebounce;
  Timer? _addressDebounce;
  String _placesSessionToken = _newPlacesSessionToken();

  @override
  void initState() {
    super.initState();
    final ranch = widget.membership?.ranch;
    _name = TextEditingController(text: ranch?['name'] as String? ?? '');
    _locality = TextEditingController(
      text: ranch?['locality'] as String? ?? '',
    );
    _selectedLocality = ranch?['locality'] as String?;
    _address = TextEditingController(text: ranch?['address'] as String? ?? '');
    _state = ranch?['state_code'] as String? ?? 'NSW';
    _timeZone = ranch?['time_zone'] as String? ?? 'Australia/Sydney';
    final lat = ranch?['latitude'];
    final lng = ranch?['longitude'];
    if (lat is num && lng is num) {
      _latitude = lat.toDouble();
      _longitude = lng.toDouble();
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _addressDebounce?.cancel();
    _name.dispose();
    _locality.dispose();
    _address.dispose();
    super.dispose();
  }

  void _onLocalityChanged(String value) {
    _selectedLocality = null;
    _searchDebounce?.cancel();
    final query = value.trim();
    if (query.length < 2) {
      if (_results.isNotEmpty) setState(() => _results = []);
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 400), () async {
      if (!mounted || _busy) return;
      try {
        final results = await ref
            .read(ranchIdentityControllerProvider)
            .localities(_state, query);
        if (mounted && _locality.text.trim() == query) {
          setState(() => _results = results);
        }
      } catch (_) {
        // 自动联想静默失败，用户仍可点击搜索按钮重试。
      }
    });
  }

  void _onAddressChanged(String value) {
    _addressDebounce?.cancel();
    final query = value.trim();
    if (query.length < 2) {
      if (_addressSuggestions.isNotEmpty || _searchingAddress) {
        setState(() {
          _addressSuggestions = [];
          _searchingAddress = false;
        });
      }
      return;
    }
    _addressDebounce = Timer(const Duration(milliseconds: 350), () async {
      if (!mounted || _busy) return;
      setState(() => _searchingAddress = true);
      try {
        final response = await ref
            .read(ranchIdentityControllerProvider)
            .addressAutocomplete(
              query,
              language: identityLocale(context),
              sessionToken: _placesSessionToken,
            );
        if (!mounted || _address.text.trim() != query) return;
        final items = response.configured
            ? response.suggestions
            : <Map<String, dynamic>>[];
        setState(() {
          _addressSuggestions = items;
          _searchingAddress = false;
        });
      } catch (_) {
        if (mounted) {
          setState(() {
            _addressSuggestions = [];
            _searchingAddress = false;
          });
        }
      }
    });
  }

  Future<void> _selectAddressSuggestion(Map<String, dynamic> item) async {
    final placeId = (item['place_id'] as String?)?.trim() ?? '';
    final fallbackDesc = (item['description'] as String?)?.trim() ?? '';
    if (placeId.isEmpty) {
      if (fallbackDesc.isNotEmpty) {
        setState(() {
          _address.text = fallbackDesc;
          _addressSuggestions = [];
        });
      }
      return;
    }
    await _run(() async {
      final details = await ref
          .read(ranchIdentityControllerProvider)
          .addressDetails(
            placeId,
            language: identityLocale(context),
            sessionToken: _placesSessionToken,
          );
      _placesSessionToken = _newPlacesSessionToken();
      if (!mounted) return;
      final formatted = (details['formatted_address'] as String?)?.trim() ?? '';
      final line1 = (details['address_line1'] as String?)?.trim() ?? '';
      final stateCode = (details['state_code'] as String?)?.trim() ?? '';
      final locality = (details['locality'] as String?)?.trim() ?? '';
      final tz = (details['time_zone'] as String?)?.trim() ?? '';
      final lat = details['latitude'];
      final lng = details['longitude'];
      setState(() {
        _address.text = formatted.isNotEmpty
            ? formatted
            : (line1.isNotEmpty ? line1 : fallbackDesc);
        if (auStateCodes.contains(stateCode)) {
          _state = stateCode;
          _timeZone = auStateTimeZones[stateCode] ?? _timeZone;
        }
        if (auTimeZones.contains(tz)) {
          _timeZone = tz;
        }
        if (locality.isNotEmpty) {
          _selectedLocality = locality;
          _locality.text = locality;
          _results = [];
        }
        if (lat is num && lng is num) {
          _latitude = lat.toDouble();
          _longitude = lng.toDouble();
        }
        _addressSuggestions = [];
        _searchingAddress = false;
      });
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _error = identityFailure(context, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => IdentityScaffold(
    title: identityText(
      context,
      widget.membership == null ? 'createRanch' : 'editRanch',
    ),
    busy: _busy,
    error: _error,
    children: [
      Form(
        key: _form,
        child: MoxtonCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _name,
                maxLength: 120,
                decoration: InputDecoration(
                  labelText: identityText(context, 'ranchName'),
                  counterText: '',
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? identityText(context, 'failureValidation')
                    : null,
              ),
              const SizedBox(height: MoxtonSpacing.regular),
              DropdownButtonFormField<String>(
                key: ValueKey('state-$_state'),
                initialValue: _state,
                decoration: InputDecoration(
                  labelText: identityText(context, 'state'),
                ),
                items: [
                  for (final state in auStateCodes)
                    DropdownMenuItem(value: state, child: Text(state)),
                ],
                onChanged: _busy
                    ? null
                    : (value) => setState(() {
                        _state = value!;
                        _timeZone = auStateTimeZones[value]!;
                        _selectedLocality = null;
                        _results = [];
                        _locality.clear();
                      }),
              ),
              const SizedBox(height: MoxtonSpacing.regular),
              TextFormField(
                controller: _locality,
                maxLength: 120,
                decoration: InputDecoration(
                  labelText: identityText(context, 'locality'),
                  counterText: '',
                ),
                onChanged: _onLocalityChanged,
                validator: (_) => _selectedLocality == null
                    ? identityText(context, 'selectLocality')
                    : null,
              ),
              TextButton.icon(
                onPressed: _busy
                    ? null
                    : () => _run(() async {
                        final results = await ref
                            .read(ranchIdentityControllerProvider)
                            .localities(_state, _locality.text);
                        if (mounted) setState(() => _results = results);
                      }),
                icon: const Icon(Icons.search),
                label: Text(identityText(context, 'searchLocality')),
              ),
              for (final result in _results)
                ListTile(
                  title: Text('${result['name']} ${result['postcode']}'),
                  onTap: () => setState(() {
                    _selectedLocality = result['name'] as String;
                    _locality.text = _selectedLocality!;
                    _results = [];
                  }),
                ),
              const SizedBox(height: MoxtonSpacing.tight),
              DropdownButtonFormField<String>(
                key: ValueKey(_timeZone),
                initialValue: _timeZone,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: identityText(context, 'timeZone'),
                ),
                items: [
                  for (final zone in auTimeZones)
                    DropdownMenuItem(value: zone, child: Text(zone)),
                ],
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _timeZone = value!),
              ),
              const SizedBox(height: MoxtonSpacing.regular),
              TextFormField(
                controller: _address,
                maxLength: 300,
                decoration: InputDecoration(
                  labelText: identityText(context, 'address'),
                  hintText: identityText(context, 'addressSearchHint'),
                  counterText: '',
                  prefixIcon: const Icon(Icons.place_outlined),
                  suffixIcon: _searchingAddress
                      ? const Padding(
                          padding: EdgeInsets.all(14),
                          child: SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : null,
                ),
                onChanged: _onAddressChanged,
              ),
              if (_addressSuggestions.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: MoxtonSpacing.inline),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: MoxtonColors.surfaceRaised,
                      borderRadius: BorderRadius.circular(MoxtonRadius.control),
                      border: Border.all(color: MoxtonColors.border),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (
                          var i = 0;
                          i < _addressSuggestions.length;
                          i++
                        ) ...[
                          if (i > 0) const Divider(height: 1),
                          ListTile(
                            dense: true,
                            leading: const Icon(
                              Icons.location_on_outlined,
                              size: MoxtonIconSize.small,
                              color: MoxtonColors.accentBright,
                            ),
                            title: Text(
                              (_addressSuggestions[i]['main_text'] as String?)
                                          ?.isNotEmpty ==
                                      true
                                  ? _addressSuggestions[i]['main_text']
                                        as String
                                  : (_addressSuggestions[i]['description']
                                            as String? ??
                                        ''),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle:
                                (_addressSuggestions[i]['secondary_text']
                                            as String?)
                                        ?.isNotEmpty ==
                                    true
                                ? Text(
                                    _addressSuggestions[i]['secondary_text']
                                        as String,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  )
                                : null,
                            onTap: _busy
                                ? null
                                : () => _selectAddressSuggestion(
                                    _addressSuggestions[i],
                                  ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              if (_latitude != null && _longitude != null)
                Padding(
                  padding: const EdgeInsets.only(top: MoxtonSpacing.iconGap),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.gps_fixed,
                        size: 14,
                        color: MoxtonColors.success,
                      ),
                      const SizedBox(width: MoxtonSpacing.inline),
                      Expanded(
                        child: Text(
                          identityText(context, 'addressLocationPinned', {
                            'lat': _latitude!.toStringAsFixed(4),
                            'lng': _longitude!.toStringAsFixed(4),
                          }),
                          style:
                              (Theme.of(context).textTheme.bodySmall ??
                                      const TextStyle())
                                  .copyWith(
                                    color: MoxtonColors.textSecondary,
                                    fontFeatures: MoxtonType.figures,
                                  ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: MoxtonSpacing.section),
              FilledButton(
                onPressed: _busy
                    ? null
                    : () => _run(() async {
                        if (!_form.currentState!.validate()) return;
                        await ref
                            .read(ranchIdentityControllerProvider)
                            .saveRanch({
                              'name': _name.text.trim(),
                              'state_code': _state,
                              'locality': _selectedLocality,
                              'time_zone': _timeZone,
                              'address': _address.text.trim(),
                              if (_latitude != null && _longitude != null) ...{
                                'latitude': _latitude,
                                'longitude': _longitude,
                              },
                            }, id: widget.membership?.id);
                        final editedId = widget.membership?.id;
                        final userId = ref
                            .read(ranchAuthSessionProvider)
                            ?.userId;
                        if (editedId != null &&
                            userId != null &&
                            _latitude != null &&
                            _longitude != null) {
                          ref.invalidate(
                            ranchMapViewProvider(
                              RanchScope(userId: userId, ranchId: editedId),
                            ),
                          );
                        }
                        if (context.mounted) Navigator.pop(context);
                      }),
                child: Text(identityText(context, 'save')),
              ),
            ],
          ),
        ),
      ),
    ],
  );
}

class RanchAccountPage extends ConsumerStatefulWidget {
  const RanchAccountPage({super.key});
  @override
  ConsumerState<RanchAccountPage> createState() => _RanchAccountPageState();
}

class _RanchAccountPageState extends ConsumerState<RanchAccountPage> {
  final _name = TextEditingController();
  String? _error;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    _name.text = ref.read(ranchUserProvider)?['display_name'] as String? ?? '';
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted &&
          error is RanchFailure &&
          error.code == 'RECENT_LOGIN_REQUIRED') {
        await identityReauthenticate(context);
      } else if (mounted) {
        setState(() => _error = identityFailure(context, error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openChangeIdentifier({required bool phone}) async {
    final saved = await showMoxtonSheet<bool>(
      context,
      (_) => _ChangeIdentifierSheet(phone: phone),
    );
    if (saved == true && mounted) {
      identityMessage(context, identityText(context, 'profileSaved'));
    }
  }

  Future<void> _leave(bool delete) => _run(() async {
    final controller = ref.read(ranchIdentityControllerProvider);
    final pending = await ref
        .read(ranchDatabaseProvider)
        .pendingAccountBackup(controller.accountId);
    if (!mounted) return;
    if (pending.records > 0 || pending.originals > 0) {
      setState(
        () => _error = identityText(context, 'backupBlocked', {
          'records': pending.records,
          'originals': pending.originals,
          'bytes': pending.bytes,
        }),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          identityText(context, delete ? 'deleteAccount' : 'signOut'),
        ),
        content: Text(
          identityText(context, delete ? 'deleteAccountNotice' : 'leaveNotice'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(identityText(context, 'cancel')),
          ),
          FilledButton(
            style: delete
                ? FilledButton.styleFrom(
                    backgroundColor: MoxtonColors.error,
                    foregroundColor: MoxtonColors.canvas,
                  )
                : null,
            onPressed: () => Navigator.pop(context, true),
            child: Text(identityText(context, 'confirm')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await controller.signOut(deleteAccount: delete);
    if (mounted) Navigator.popUntil(context, (route) => route.isFirst);
  });
  @override
  Widget build(BuildContext context) {
    final user = ref.watch(ranchUserProvider);
    final email = (user?['email'] as String?)?.trim() ?? '';
    final phone = (user?['phone_e164'] as String?)?.trim() ?? '';
    return IdentityScaffold(
      title: identityText(context, 'account'),
      busy: _busy,
      error: _error,
      children: [
        if (!ref.watch(ranchCloudAuthorizedProvider)) ...[
          MoxtonCard(
            backgroundColor: MoxtonColors.surfaceRaised,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  identityText(context, 'sessionPaused'),
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(color: MoxtonColors.warning),
                ),
                const SizedBox(height: MoxtonSpacing.iconGap),
                TextButton(
                  onPressed: () => identityReauthenticate(context),
                  child: Text(identityText(context, 'reauth')),
                ),
              ],
            ),
          ),
          const SizedBox(height: MoxtonSpacing.regular),
        ],
        MoxtonCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                identityText(context, 'accountProfileSection'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: MoxtonSpacing.tight),
              TextField(
                controller: _name,
                enabled: !_busy,
                maxLength: 80,
                decoration: InputDecoration(
                  labelText: identityText(context, 'displayName'),
                  prefixIcon: const Icon(Icons.badge_outlined),
                  counterText: '',
                ),
              ),
              const SizedBox(height: MoxtonSpacing.regular),
              FilledButton(
                onPressed: _busy
                    ? null
                    : () => _run(() async {
                        if (_name.text.trim().isEmpty) {
                          throw const RanchFailure(FailureKind.validation);
                        }
                        await ref
                            .read(ranchIdentityControllerProvider)
                            .updateProfile(
                              _name.text.trim(),
                              identityLocale(context),
                            );
                        if (context.mounted) {
                          identityMessage(
                            context,
                            identityText(context, 'profileSaved'),
                          );
                        }
                      }),
                child: Text(identityText(context, 'save')),
              ),
            ],
          ),
        ),
        const SizedBox(height: MoxtonSpacing.regular),
        MoxtonCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                identityText(context, 'accountContactSection'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: MoxtonSpacing.iconGap),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.email_outlined),
                title: Text(identityText(context, 'accountEmail')),
                subtitle: Text(
                  email.isNotEmpty ? email : identityText(context, 'unbound'),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: email.isNotEmpty
                        ? MoxtonColors.textPrimary
                        : MoxtonColors.textMuted,
                  ),
                ),
                trailing: TextButton(
                  onPressed: _busy
                      ? null
                      : () => _openChangeIdentifier(phone: false),
                  child: Text(
                    identityText(
                      context,
                      email.isNotEmpty
                          ? 'accountChangeAction'
                          : 'accountBindAction',
                    ),
                  ),
                ),
              ),
              const Divider(),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.phone_outlined),
                title: Text(identityText(context, 'accountPhone')),
                subtitle: Text(
                  phone.isNotEmpty ? phone : identityText(context, 'unbound'),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: phone.isNotEmpty
                        ? MoxtonColors.textPrimary
                        : MoxtonColors.textMuted,
                  ),
                ),
                trailing: TextButton(
                  onPressed: _busy
                      ? null
                      : () => _openChangeIdentifier(phone: true),
                  child: Text(
                    identityText(
                      context,
                      phone.isNotEmpty
                          ? 'accountChangeAction'
                          : 'accountBindAction',
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: MoxtonSpacing.section),
        OutlinedButton(
          onPressed: _busy ? null : () => _leave(false),
          child: Text(identityText(context, 'signOut')),
        ),
        const SizedBox(height: MoxtonSpacing.tight),
        TextButton(
          onPressed: _busy ? null : () => _leave(true),
          child: Text(
            identityText(context, 'deleteAccount'),
            style: const TextStyle(color: MoxtonColors.error),
          ),
        ),
      ],
    );
  }
}

class _ChangeIdentifierSheet extends ConsumerStatefulWidget {
  const _ChangeIdentifierSheet({required this.phone});
  final bool phone;

  @override
  ConsumerState<_ChangeIdentifierSheet> createState() =>
      _ChangeIdentifierSheetState();
}

class _ChangeIdentifierSheetState
    extends ConsumerState<_ChangeIdentifierSheet> {
  final _identifier = TextEditingController();
  final _code = TextEditingController();
  String? _challengeId;
  String? _error;
  bool _busy = false;
  int _retrySeconds = 0;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    _identifier.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _sendCode() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final challenge = await ref
          .read(ranchIdentityControllerProvider)
          .identifierChallenge(_identifier.text);
      if (!mounted) return;
      _challengeId = challenge['challenge_id'] as String;
      _retrySeconds = challenge['retry_after'] as int;
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted || _retrySeconds <= 1) {
          timer.cancel();
          if (mounted) setState(() => _retrySeconds = 0);
        } else {
          setState(() => _retrySeconds--);
        }
      });
    } catch (error) {
      if (mounted &&
          error is RanchFailure &&
          error.code == 'RECENT_LOGIN_REQUIRED') {
        await identityReauthenticate(context);
      } else if (mounted) {
        setState(() => _error = identityFailure(context, error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_challengeId == null || !RegExp(r'^[0-9]{6}$').hasMatch(_code.text)) {
      setState(() => _error = identityText(context, 'failureValidation'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(ranchIdentityControllerProvider)
          .changeIdentifier(_challengeId!, _code.text);
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted &&
          error is RanchFailure &&
          error.code == 'RECENT_LOGIN_REQUIRED') {
        await identityReauthenticate(context);
      } else if (mounted) {
        setState(() => _error = identityFailure(context, error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final codeWidth = MediaQuery.textScalerOf(context).scale(116);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MoxtonSheetTitle(identityText(context, 'changeIdentifier')),
        if (_busy) ...[
          const SizedBox(height: MoxtonSpacing.tight),
          const LinearProgressIndicator(),
        ],
        const SizedBox(height: MoxtonSpacing.regular),
        TextField(
          controller: _identifier,
          enabled: !_busy,
          keyboardType: widget.phone
              ? TextInputType.phone
              : TextInputType.emailAddress,
          onChanged: (_) => _challengeId = null,
          decoration: InputDecoration(
            labelText: identityText(context, 'newIdentifier'),
            prefixIcon: Icon(
              widget.phone ? Icons.phone_outlined : Icons.email_outlined,
            ),
          ),
        ),
        const SizedBox(height: MoxtonSpacing.tight),
        TextField(
          controller: _code,
          enabled: !_busy,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: identityText(context, 'code'),
            prefixIcon: const Icon(Icons.pin_outlined),
            suffixIcon: SizedBox(
              width: codeWidth,
              child: TextButton(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: MoxtonSpacing.iconGap,
                  ),
                ),
                onPressed: _busy || _retrySeconds > 0 ? null : _sendCode,
                child: Text(
                  identityText(
                    context,
                    _retrySeconds > 0 ? 'retryCode' : 'getCode',
                    {'seconds': _retrySeconds},
                  ),
                ),
              ),
            ),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: MoxtonSpacing.tight),
          Semantics(
            liveRegion: true,
            child: Text(
              _error!,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: MoxtonColors.error),
            ),
          ),
        ],
        const SizedBox(height: MoxtonSpacing.section),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(identityText(context, 'save')),
        ),
      ],
    );
  }
}

class RanchManagementPage extends ConsumerWidget {
  const RanchManagementPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final membership = ref.watch(activeRanchMembershipProvider);
    final scope = ref.watch(activeRanchScopeProvider);
    final canEdit = membership?.role.canEditRanch ?? false;
    final canMembers =
        (membership?.role.canManageMembers ?? false) && scope != null;
    const menuDivider = Divider(
      indent: MoxtonSpacing.card + MoxtonIconSize.regular + MoxtonSpacing.tight,
      endIndent: MoxtonSpacing.card,
    );
    return IdentityScaffold(
      title: identityText(context, 'ranchManagement'),
      children: [
        if (membership != null)
          MoxtonCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        membership.name,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    const SizedBox(width: MoxtonSpacing.tight),
                    MoxtonStatusBadge(
                      label: identityText(context, membership.role.name),
                      color: MoxtonColors.accentBright,
                    ),
                  ],
                ),
                const SizedBox(height: MoxtonSpacing.iconGap),
                Text(
                  '${membership.ranch['locality']} · ${membership.ranch['time_zone']}',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
            ),
          ),
        const SizedBox(height: MoxtonSpacing.regular),
        MoxtonCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.swap_horiz_outlined),
                title: Text(identityText(context, 'selectRanch')),
                trailing: const Icon(
                  Icons.chevron_right,
                  color: MoxtonColors.textMuted,
                ),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const RanchSelectionPage(),
                  ),
                ),
              ),
              if (canEdit) ...[
                menuDivider,
                ListTile(
                  leading: const Icon(Icons.edit_location_alt_outlined),
                  title: Text(identityText(context, 'editRanch')),
                  trailing: const Icon(
                    Icons.chevron_right,
                    color: MoxtonColors.textMuted,
                  ),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => RanchEditPage(membership: membership),
                    ),
                  ),
                ),
              ],
              if (canMembers) ...[
                menuDivider,
                ListTile(
                  leading: const Icon(Icons.group_outlined),
                  title: Text(identityText(context, 'members')),
                  trailing: const Icon(
                    Icons.chevron_right,
                    color: MoxtonColors.textMuted,
                  ),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => RanchMembersPage(scope: scope),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (membership?.role == RanchRole.owner && scope != null) ...[
          const SizedBox(height: MoxtonSpacing.section),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: MoxtonColors.error,
              side: BorderSide(
                color: MoxtonColors.error.withValues(alpha: 0.45),
              ),
            ),
            onPressed: () async {
              final confirmed = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: Text(identityText(context, 'deleteRanch')),
                  content: Text(identityText(context, 'deleteRanchNotice')),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: Text(identityText(context, 'cancel')),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: MoxtonColors.error,
                        foregroundColor: MoxtonColors.canvas,
                      ),
                      onPressed: () => Navigator.pop(context, true),
                      child: Text(identityText(context, 'confirm')),
                    ),
                  ],
                ),
              );
              if (confirmed != true) return;
              try {
                await ref
                    .read(ranchIdentityControllerProvider)
                    .deleteRanch(scope);
                if (context.mounted) Navigator.pop(context);
              } catch (error) {
                if (context.mounted) {
                  identityMessage(
                    context,
                    error is RanchFailure && error.kind == FailureKind.conflict
                        ? identityText(context, 'ranchNotEmpty')
                        : identityFailure(context, error),
                  );
                }
              }
            },
            child: Text(identityText(context, 'deleteRanch')),
          ),
        ],
      ],
    );
  }
}

class RanchMembersPage extends ConsumerStatefulWidget {
  const RanchMembersPage({required this.scope, super.key});
  final RanchScope scope;
  @override
  ConsumerState<RanchMembersPage> createState() => _RanchMembersPageState();
}

class _RanchMembersPageState extends ConsumerState<RanchMembersPage> {
  final _identifier = TextEditingController();
  List<Map<String, dynamic>> _members = [];
  RanchRole _role = RanchRole.operator;
  bool _busy = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    Future.microtask(_refresh);
  }

  @override
  void dispose() {
    _identifier.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _error = identityFailure(context, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refresh() => _run(() async {
    final rows = await ref
        .read(ranchIdentityControllerProvider)
        .members(widget.scope);
    if (mounted) setState(() => _members = rows);
  });
  String _memberDisplayName(
    BuildContext context,
    Map<String, dynamic> member,
    Map<String, dynamic>? profile,
  ) {
    for (final key in const [
      'display_name',
      'email',
      'phone_e164',
      'phone',
      'identifier',
    ]) {
      final value = (member[key] as String?)?.trim();
      if (value != null && value.isNotEmpty) return value;
    }
    if (profile != null && member['user_id'] == profile['id']) {
      for (final key in const ['display_name', 'email', 'phone_e164']) {
        final value = (profile[key] as String?)?.trim();
        if (value != null && value.isNotEmpty) return value;
      }
    }
    return identityText(context, 'currentAccount');
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(ranchUserProvider);
    final ownRole = ref.watch(activeRanchRoleProvider);
    if (!(ownRole?.canManageMembers ?? false)) {
      return IdentityScaffold(
        title: identityText(context, 'members'),
        children: [Text(identityText(context, 'permissionDenied'))],
      );
    }
    final allowed = RanchRole.values.where(ownRole!.canManageRole).toList();
    return IdentityScaffold(
      title: identityText(context, 'members'),
      busy: _busy,
      error: _error,
      children: [
        if (_members.isEmpty && !_busy)
          MoxtonCard(
            child: RanchEmptyState(
              title: identityText(context, 'noMembers'),
              icon: Icons.group_outlined,
            ),
          ),
        for (final (index, member) in _members.indexed) ...[
          if (index > 0) const SizedBox(height: MoxtonSpacing.tight),
          MoxtonCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _memberDisplayName(context, member, profile),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    const SizedBox(width: MoxtonSpacing.tight),
                    MoxtonStatusBadge(
                      label: identityText(context, member['role'] as String),
                      color: MoxtonColors.accentBright,
                    ),
                  ],
                ),
                const SizedBox(height: MoxtonSpacing.inline),
                Text(
                  identityText(context, member['status'] as String),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (ownRole.canManageRole(
                  RanchRole.parse(member['role'] as String),
                )) ...[
                  const SizedBox(height: MoxtonSpacing.tight),
                  Wrap(
                    spacing: MoxtonSpacing.tight,
                    runSpacing: MoxtonSpacing.iconGap,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      PopupMenuButton<RanchRole>(
                        enabled: !_busy,
                        tooltip: identityText(context, 'role'),
                        position: PopupMenuPosition.under,
                        onSelected: (role) => _run(() async {
                          await ref
                              .read(ranchIdentityControllerProvider)
                              .changeMember(widget.scope, member, role: role);
                          await _refresh();
                        }),
                        itemBuilder: (_) => [
                          for (final role in allowed)
                            PopupMenuItem(
                              value: role,
                              child: MoxtonMenuItem(
                                Icons.manage_accounts_outlined,
                                identityText(context, role.name),
                                selected: member['role'] == role.name,
                              ),
                            ),
                        ],
                        child: Container(
                          constraints: const BoxConstraints(
                            minHeight: kMinInteractiveDimension,
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: MoxtonSpacing.tight,
                          ),
                          decoration: BoxDecoration(
                            color: MoxtonColors.surfaceRaised,
                            borderRadius: BorderRadius.circular(
                              MoxtonRadius.control,
                            ),
                            border: Border.all(color: MoxtonColors.border),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.manage_accounts_outlined,
                                size: MoxtonIconSize.small,
                              ),
                              const SizedBox(width: MoxtonSpacing.iconGap),
                              Text(
                                identityText(context, 'role'),
                                style: Theme.of(context).textTheme.labelLarge,
                              ),
                              const SizedBox(width: MoxtonSpacing.inline),
                              const Icon(
                                Icons.expand_more,
                                size: MoxtonIconSize.small,
                              ),
                            ],
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () async {
                                final name = _memberDisplayName(
                                  context,
                                  member,
                                  profile,
                                );
                                final confirmed = await showDialog<bool>(
                                  context: context,
                                  builder: (dialogContext) => AlertDialog(
                                    title: Text(
                                      identityText(
                                        dialogContext,
                                        'removeMember',
                                      ),
                                    ),
                                    content: Text(
                                      identityText(
                                        dialogContext,
                                        'removeMemberConfirm',
                                        {'name': name},
                                      ),
                                    ),
                                    actions: [
                                      TextButton(
                                        onPressed: () =>
                                            Navigator.pop(dialogContext, false),
                                        child: Text(
                                          identityText(dialogContext, 'cancel'),
                                        ),
                                      ),
                                      FilledButton(
                                        style: FilledButton.styleFrom(
                                          backgroundColor: MoxtonColors.error,
                                          foregroundColor: MoxtonColors.canvas,
                                        ),
                                        onPressed: () =>
                                            Navigator.pop(dialogContext, true),
                                        child: Text(
                                          identityText(
                                            dialogContext,
                                            'removeMember',
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                                if (confirmed != true || !mounted) return;
                                await _run(() async {
                                  await ref
                                      .read(ranchIdentityControllerProvider)
                                      .changeMember(widget.scope, member);
                                  await _refresh();
                                });
                              },
                        style: TextButton.styleFrom(
                          foregroundColor: MoxtonColors.error,
                        ),
                        child: Text(identityText(context, 'removeMember')),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: MoxtonSpacing.section),
        MoxtonCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                identityText(context, 'inviteMember'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: MoxtonSpacing.tight),
              TextField(
                controller: _identifier,
                decoration: InputDecoration(
                  labelText: identityText(context, 'identifier'),
                  prefixIcon: const Icon(Icons.person_add_alt_outlined),
                ),
              ),
              const SizedBox(height: MoxtonSpacing.tight),
              DropdownButtonFormField<RanchRole>(
                initialValue: _role,
                decoration: InputDecoration(
                  labelText: identityText(context, 'role'),
                ),
                items: [
                  for (final role in allowed)
                    DropdownMenuItem(
                      value: role,
                      child: Text(identityText(context, role.name)),
                    ),
                ],
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _role = value!),
              ),
              const SizedBox(height: MoxtonSpacing.regular),
              FilledButton(
                onPressed: _busy
                    ? null
                    : () => _run(() async {
                        await ref
                            .read(ranchIdentityControllerProvider)
                            .inviteMember(
                              widget.scope,
                              _identifier.text,
                              _role,
                            );
                        _identifier.clear();
                        await _refresh();
                      }),
                child: Text(identityText(context, 'inviteMember')),
              ),
            ],
          ),
        ),
        const SizedBox(height: MoxtonSpacing.regular),
        OutlinedButton(
          onPressed: _busy ? null : _refresh,
          child: Text(identityText(context, 'refresh')),
        ),
      ],
    );
  }
}
