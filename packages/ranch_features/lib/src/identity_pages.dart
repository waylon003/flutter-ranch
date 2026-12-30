import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';
import 'map_interaction.dart';
import 'ranch_pages.dart';
import 'system_pages.dart';
import 'cloud_queue_page.dart';
import 'identity_feedback.dart';

export 'identity_feedback.dart';

part 'social_identity.dart';

Future<void> identityReauthenticate(BuildContext context) async =>
    Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute(
        builder: (_) => const RanchSignInPage(reauthentication: true),
      ),
    );

/// 首页日常切换牧场的底部选择器，覆盖底部 Tab；创建牧场与处理邀请进入完整页面。
Future<void> showRanchSwitcherSheet(BuildContext context) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final ranches = container.read(ranchMembershipsProvider);
  final active = container.read(activeRanchIdProvider);
  final authorized = container.read(ranchCloudAuthorizedProvider);
  final strings = RanchStrings.of(context);
  var manage = false;
  final selected = await showMoxtonPickerSheet<RanchMembership>(
    context,
    title: strings.text('switchRanch'),
    subtitle: authorized ? null : strings.text('sessionPaused'),
    items: ranches,
    selected: ranches.where((r) => r.id == active).firstOrNull,
    label: (r) => r.name,
    detail: (r) => strings.text(r.role.name),
    searchable: ranches.length > 6,
    footer: (sheet) => MoxtonButton(
      variant: MoxtonButtonVariant.secondary,
      icon: Icons.add,
      label: strings.text('manageRanchesAndInvites'),
      onPressed: () {
        manage = true;
        Navigator.pop(sheet);
      },
    ),
  );
  if (!context.mounted) return;
  if (selected != null && selected.id != active) {
    try {
      await runWithMoxtonLoading(
        context,
        strings.text('switchingRanch'),
        () => container
            .read(ranchIdentityControllerProvider)
            .selectRanch(selected.id),
      );
    } catch (error) {
      if (context.mounted) {
        identityMessage(
          context,
          identityFailureText(context, error),
          type: MoxtonToastType.error,
        );
      }
    }
  } else if (manage) {
    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(builder: (_) => const RanchSelectionPage()),
    );
  }
}

class IdentityScaffold extends StatelessWidget {
  const IdentityScaffold({
    required this.title,
    required this.children,
    this.busy = false,
    this.error,
    this.onDismiss,
    this.onRefresh,
    super.key,
  });
  final String title;
  final List<Widget> children;
  final bool busy;
  final MoxtonFailureNotice? error;
  final VoidCallback? onDismiss;
  final Future<void> Function()? onRefresh;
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
        child: RefreshIndicator(
          onRefresh: onRefresh ?? () async {},
          notificationPredicate: (_) => onRefresh != null,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: MoxtonSpacing.pageInsets(context),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                MoxtonErrorBanner(notice: error, onDismiss: onDismiss),
                ...children,
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class RanchSplashPage extends StatefulWidget {
  const RanchSplashPage({super.key});
  @override
  State<RanchSplashPage> createState() => _SplashState();
}

class _SplashState extends State<RanchSplashPage>
    with SingleTickerProviderStateMixin {
  late final _breath = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
    value: 1,
  );
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _breath.stop();
      _breath.value = 1;
    } else if (!_breath.isAnimating) {
      _breath.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Stack(
        children: [
          Center(
            child: FadeTransition(
              opacity: _breath
                  .drive(CurveTween(curve: Curves.easeOutCubic))
                  .drive(Tween(begin: .72, end: 1.0)),
              child: const MoxtonBrandMark(),
            ),
          ),
          const Positioned(
            left: MoxtonSpacing.page,
            right: MoxtonSpacing.page,
            bottom: MoxtonSpacing.section,
            child: MoxtonTopProgressBar(visible: true),
          ),
        ],
      ),
    ),
  );
}

const _smsAuth = bool.fromEnvironment('ENABLE_SMS_AUTH');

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
  final _invitationCode = TextEditingController();
  MoxtonFailureNotice? _error;
  bool _legalFailed = false;
  bool _register = false, _updated = false;
  bool _showInvitationCode = false;
  bool get _needsConsent => _register || _updated;
  List<String> _socialProviders = const [];
  bool _linking = false;
  Map<String, String>? _ticket;
  bool get _socialPending => _ticket != null && !_linking;
  int _legalLoad = 0;
  final _identifierFocus = FocusNode(),
      _secretFocus = FocusNode(),
      _newPasswordFocus = FocusNode();
  void _clearError() {
    if (_error != null) setState(() => _error = null);
  }

  Widget _suffix(
    TextEditingController field,
    FocusNode focus, {
    Widget? trailing,
  }) {
    return ListenableBuilder(
      listenable: Listenable.merge([field, focus]),
      builder: (context, _) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (focus.hasFocus && field.text.isNotEmpty && !_busy)
              IconButton(
                tooltip: identityText(context, 'clearField'),
                icon: const Icon(
                  Icons.cancel_outlined,
                  size: MoxtonIconSize.small,
                ),
                onPressed: () {
                  field.clear();
                  if (field == _identifier) _challengeId = null;
                  _clearError();
                  focus.requestFocus();
                },
              ),
            ?trailing,
          ],
        );
      },
    );
  }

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
    } else {
      controller.socialProviders().then((providers) {
        if (mounted && providers.isNotEmpty) {
          setState(() => _socialProviders = providers);
        }
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final locale = identityLocale(context);
    if (_legalLocale == locale) return;
    _legalLocale = locale;
    _legal = null;
    _legalFailed = false;
    _accepted = false;
    _loadLegal(locale);
  }

  Future<void> _loadLegal(String locale) async {
    final seq = ++_legalLoad;
    try {
      final legal = await controller
          .legal(locale)
          .timeout(const Duration(seconds: 8));
      if (mounted && seq == _legalLoad && _legalLocale == locale) {
        setState(() {
          _legal = legal;
          _legalFailed = false;
        });
      }
    } catch (error) {
      if (mounted && seq == _legalLoad && _legalLocale == locale) {
        setState(() {
          _legalFailed = true;
        });
      }
    }
  }

  @override
  void dispose() {
    _identifierFocus.dispose();
    _secretFocus.dispose();
    _newPasswordFocus.dispose();
    _legalTap.dispose();
    _timer?.cancel();
    _identifier.dispose();
    _secret.dispose();
    _newPassword.dispose();
    _invitationCode.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) {
        if (error is RanchFailure && error.code == 'LEGAL_VERSION_REQUIRED') {
          _accepted = false;
          _updated = true;
          _legal = null;
          unawaited(_loadLegal(identityLocale(context)));
        }
        if (error is RanchFailure && error.retryAfter != null) {
          _startCountdown(error.retryAfter!.inSeconds);
        }
        MoxtonHaptics.warning();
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
    if (!_smsAuth && identifier.kind != 'email') {
      throw const RanchFailure(FailureKind.validation);
    }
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
  Future<void> _startProvider(String provider) => _run(() async {
    final ticket = await _authorize(controller, provider);
    if (!mounted) return;
    setState(() {
      _ticket = ticket;
      _accepted = false;
      _updated = false;
    });
    try {
      await controller.socialLogin(
        ticket,
        identityLocale(context),
        invitationCode: _invitationCode.text,
      );
    } on RanchFailure catch (e) {
      if (e.code == 'ACCOUNT_EXISTS') {
        _linking = true;
        _password = true;
        _reset = false;
        _secret.clear();
        _challengeId = null;
        _accepted = false;
        _updated = false;
        _error = null;
        return;
      }
      if (e.code != 'LEGAL_VERSION_REQUIRED') _ticket = null;
      rethrow;
    }
  });
  void _cancelSocial() => setState(() {
    _ticket = null;
    _linking = _accepted = _updated = false;
    _error = null;
    _secret.clear();
    _challengeId = null;
  });
  Future<void> _submit() => _run(() async {
    if (_socialPending) {
      if (!_form.currentState!.validate()) return;
      await controller.socialLogin(
        _ticket!,
        identityLocale(context),
        version: _legal!['version'] as String,
        invitationCode: _invitationCode.text,
      );
      return;
    }
    if (!_form.currentState!.validate()) {
      MoxtonHaptics.warning();
      return;
    }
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
    if (_needsConsent && (!_accepted || _legal == null)) {
      throw const RanchFailure(FailureKind.validation);
    }
    if (_register) {
      await controller.register(
        input: _identifier.text,
        code: _secret.text,
        password: _newPassword.text,
        challengeId: _challengeId!,
        legalVersion: _legal!['version'] as String,
        invitationCode: _invitationCode.text,
      );
      return;
    }
    if (_linking) {
      await controller.bindAndSignIn(
        _ticket!,
        input: _identifier.text,
        secret: _secret.text,
        password: _password,
        challengeId: _challengeId,
        version: _updated ? _legal!['version'] as String : null,
      );
      return;
    }
    await controller.signIn(
      input: _identifier.text,
      secret: _secret.text,
      legalVersion: _needsConsent ? _legal!['version'] as String : '',
      password: _password,
      challengeId: _challengeId,
      expectedUserId: _expectedUserId,
    );
    if (mounted && widget.reauthentication) Navigator.pop(context);
  });
  void _mode({bool? password, bool? reset, bool register = false}) =>
      setState(() {
        _register = register;
        _linking = false;
        _accepted = false;
        _newPassword.clear();
        _invitationCode.clear();
        _showInvitationCode = register;
        _password = password ?? _password;
        _reset = reset ?? _reset;
        _challengeId = null;
        _challengeIdentifier = null;
        _secret.clear();
        _error = null;
      });
  void _retryLegal() {
    if (!_legalFailed) return;
    setState(() {
      _legalFailed = false;
      _error = null;
    });
    unawaited(_loadLegal(identityLocale(context)));
  }

  void _openLegal() {
    if (_legal == null) {
      _retryLegal();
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
          : _ticket != null && _linking
          ? 'socialBindExisting'
          : widget.reauthentication
          ? 'reauth'
          : _register
          ? 'createAccount'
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
                    identityText(
                      context,
                      _linking
                          ? 'socialBindExistingHint'
                          : _socialPending && !_updated
                          ? 'socialSigningIn'
                          : _register
                          ? 'registerIntro'
                          : 'loginIntro',
                    ),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  if (_ticket != null) ...[
                    TextButton(
                      onPressed: _busy ? null : _cancelSocial,
                      child: Text(identityText(context, 'socialCancel')),
                    ),
                  ] else
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => _mode(
                              password: _register,
                              reset: false,
                              register: !_register,
                            ),
                      child: Text(
                        identityText(
                          context,
                          _register ? 'backSignIn' : 'createAccount',
                        ),
                      ),
                    ),
                  const SizedBox(height: MoxtonSpacing.tight),
                ],
                Form(
                  key: _form,
                  autovalidateMode: AutovalidateMode.onUserInteractionIfError,
                  child: AutofillGroup(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!_socialPending) ...[
                          TextFormField(
                            controller: _identifier,
                            focusNode: _identifierFocus,
                            enabled: !_busy,
                            autofillHints: const [
                              AutofillHints.email,
                              AutofillHints.username,
                            ],
                            textInputAction: TextInputAction.next,
                            keyboardType: TextInputType.emailAddress,
                            style: Theme.of(context).textTheme.bodyLarge,
                            decoration: InputDecoration(
                              labelText: identityText(
                                context,
                                _smsAuth ? 'loginIdentifier' : 'loginEmail',
                              ),
                              helperText: _smsAuth
                                  ? identityText(context, 'identifierHint')
                                  : null,
                              helperMaxLines: 2,
                              prefixIcon: const Icon(Icons.person_outline),
                              suffixIcon: _suffix(
                                _identifier,
                                _identifierFocus,
                              ),
                            ),
                            onChanged: (_) {
                              _challengeId = null;
                              _clearError();
                            },
                            validator: (value) {
                              try {
                                final id = LoginIdentifier.parse(value ?? '');
                                if (!_smsAuth && id.kind != 'email') {
                                  return identityText(context, 'emailRequired');
                                }
                                return null;
                              } catch (_) {
                                return identityText(
                                  context,
                                  'failureValidation',
                                );
                              }
                            },
                          ),
                          const SizedBox(height: MoxtonSpacing.tight),
                          TextFormField(
                            controller: _secret,
                            focusNode: _secretFocus,
                            onChanged: (_) => _clearError(),
                            enabled: !_busy,
                            obscureText: passwordMode && !_showPassword,
                            autofillHints: passwordMode
                                ? const [AutofillHints.password]
                                : const [AutofillHints.oneTimeCode],
                            textInputAction: _reset || _register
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
                              suffixIcon: _suffix(
                                _secret,
                                _secretFocus,
                                trailing: passwordMode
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
                            ),
                            validator: (value) {
                              if (passwordMode) {
                                return value?.isNotEmpty == true
                                    ? null
                                    : identityText(
                                        context,
                                        'failureValidation',
                                      );
                              }
                              if (!RegExp(
                                    r'^[0-9]{6}$',
                                  ).hasMatch(value ?? '') ||
                                  _challengeId == null) {
                                return identityText(
                                  context,
                                  'failureValidation',
                                );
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
                                return identityText(
                                  context,
                                  'failureValidation',
                                );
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
                          if (_reset || _register) ...[
                            const SizedBox(height: MoxtonSpacing.tight),
                            TextFormField(
                              controller: _newPassword,
                              autofillHints: const [AutofillHints.newPassword],
                              focusNode: _newPasswordFocus,
                              onChanged: (_) => _clearError(),
                              enabled: !_busy,
                              obscureText: true,
                              decoration: InputDecoration(
                                labelText: identityText(context, 'password'),
                                helperText: identityText(
                                  context,
                                  'passwordLength',
                                ),
                                helperMaxLines: 2,
                                suffixIcon: _suffix(
                                  _newPassword,
                                  _newPasswordFocus,
                                ),
                                prefixIcon: const Icon(
                                  Icons.lock_reset_outlined,
                                ),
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
                          if (!_reset && !_register)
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
                                if (_password && !_linking)
                                  TextButton(
                                    onPressed: _busy
                                        ? null
                                        : () => _mode(
                                            password: false,
                                            reset: true,
                                          ),
                                    child: Text(
                                      identityText(context, 'forgotPassword'),
                                    ),
                                  ),
                              ],
                            ),
                        ],
                        MoxtonErrorBanner(
                          notice: _error,
                          onDismiss: () => setState(() => _error = null),
                        ),
                        if (!_reset) ...[
                          const SizedBox(height: MoxtonSpacing.tight),
                          if (!_needsConsent)
                            TextButton(
                              onPressed: _openLegal,
                              child: Text(identityText(context, 'legal')),
                            )
                          else
                            CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              controlAffinity: ListTileControlAffinity.leading,
                              value: _accepted,
                              onChanged: _busy || _legal == null
                                  ? null
                                  : (value) => setState(() {
                                      _accepted = value ?? false;
                                      _error = null;
                                    }),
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
                                        decoration: TextDecoration.underline,
                                        decorationColor:
                                            MoxtonColors.accentBright,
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
                              child: _legalFailed
                                  ? TextButton(
                                      onPressed: _retryLegal,
                                      child: Text(
                                        identityText(context, 'reloadLegal'),
                                      ),
                                    )
                                  : Text(
                                      identityText(context, 'legalLoading'),
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodySmall,
                                    ),
                            ),
                        ],
                        if (_register ||
                            (_socialProviders.isNotEmpty &&
                                !_reset &&
                                !_linking)) ...[
                          const SizedBox(height: MoxtonSpacing.tight),
                          TextButton.icon(
                            onPressed: _busy
                                ? null
                                : () => setState(() {
                                    _showInvitationCode = !_showInvitationCode;
                                    if (!_showInvitationCode) {
                                      _invitationCode.clear();
                                    }
                                    _clearError();
                                  }),
                            icon: Icon(
                              _showInvitationCode ? Icons.remove : Icons.add,
                              size: MoxtonIconSize.small,
                            ),
                            label: Text(
                              identityText(
                                context,
                                _showInvitationCode
                                    ? 'hideInviteCode'
                                    : 'haveInvite',
                              ),
                            ),
                          ),
                          if (_showInvitationCode) ...[
                            TextFormField(
                              controller: _invitationCode,
                              enabled: !_busy,
                              textCapitalization: TextCapitalization.characters,
                              maxLength: 8,
                              inputFormatters: [
                                FilteringTextInputFormatter.allow(
                                  RegExp('[0-9a-fA-F]'),
                                ),
                              ],
                              decoration: InputDecoration(
                                labelText: identityText(context, 'inviteCode'),
                                counterText: '',
                                prefixIcon: const Icon(Icons.mail_outline),
                              ),
                              onChanged: (_) => _clearError(),
                              validator: (value) =>
                                  value != null &&
                                      value.isNotEmpty &&
                                      !RegExp(
                                        r'^[A-Fa-f0-9]{8}$',
                                      ).hasMatch(value)
                                  ? identityText(context, 'inviteInvalid')
                                  : null,
                            ),
                            const SizedBox(height: MoxtonSpacing.inline),
                            Text(
                              identityText(context, 'joinOnSignup'),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ],
                        const SizedBox(height: MoxtonSpacing.regular),
                        if (!_socialPending || _needsConsent)
                          ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 54),
                            child: MoxtonButton(
                              loading: _busy,
                              onPressed:
                                  _busy ||
                                      (!_reset &&
                                          _needsConsent &&
                                          (!_accepted || _legal == null))
                                  ? null
                                  : _submit,
                              label: identityText(
                                context,
                                _socialPending
                                    ? 'socialContinue'
                                    : _linking
                                    ? 'socialConfirm'
                                    : _reset
                                    ? 'forgotPassword'
                                    : _register
                                    ? 'createAccount'
                                    : 'signIn',
                              ),
                            ),
                          ),
                        if (_socialProviders.isNotEmpty &&
                            !_register &&
                            !_reset &&
                            _ticket == null) ...[
                          Builder(
                            builder: (context) {
                              final enabledSocial = _providers.entries
                                  .where(
                                    (e) => _socialProviders.contains(e.key),
                                  )
                                  .toList(growable: false);
                              if (enabledSocial.isEmpty) {
                                return const SizedBox.shrink();
                              }
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  const SizedBox(height: MoxtonSpacing.section),
                                  Row(
                                    key: const ValueKey('social-login-divider'),
                                    children: [
                                      const Expanded(child: Divider()),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: MoxtonSpacing.tight,
                                        ),
                                        child: Text(
                                          identityText(
                                            context,
                                            'socialDivider',
                                          ),
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall
                                              ?.copyWith(
                                                color: MoxtonColors.textMuted,
                                              ),
                                        ),
                                      ),
                                      const Expanded(child: Divider()),
                                    ],
                                  ),
                                  const SizedBox(height: MoxtonSpacing.inline),
                                  for (final item in enabledSocial) ...[
                                    const SizedBox(height: MoxtonSpacing.tight),
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        minHeight: kMinInteractiveDimension,
                                      ),
                                      child: OutlinedButton(
                                        key: ValueKey(
                                          'social-login-btn-${item.key}',
                                        ),
                                        style: OutlinedButton.styleFrom(
                                          minimumSize: const Size(
                                            double.infinity,
                                            kMinInteractiveDimension,
                                          ),
                                          backgroundColor:
                                              MoxtonColors.surfaceRaised,
                                        ),
                                        onPressed: _busy
                                            ? null
                                            : () => _startProvider(item.key),
                                        child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            MoxtonSocialLogo(
                                              provider: item.key,
                                              size: 19,
                                            ),
                                            const SizedBox(width: 10),
                                            Flexible(
                                              child: Text(
                                                identityText(
                                                  context,
                                                  item.value,
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              );
                            },
                          ),
                        ],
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
  MoxtonFailureNotice? _error;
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
      await runWithMoxtonLoading(
        context,
        identityText(context, 'switchingRanch'),
        () => ref.read(ranchIdentityControllerProvider).selectRanch(ranch.id),
      );
      if (mounted && Navigator.canPop(context)) Navigator.pop(context);
    } catch (error) {
      if (mounted) setState(() => _error = identityFailure(context, error));
    }
  }

  Future<void> _joinWithCode() async {
    final joined = await showMoxtonSheet<bool>(
      context,
      (_) => const _JoinRanchCodeSheet(),
    );
    if (joined == true && mounted) {
      await _refresh();
      if (mounted) {
        identityMessage(
          context,
          identityText(context, 'invitationAccepted'),
          type: MoxtonToastType.success,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ranches = ref.watch(ranchMembershipsProvider);
    return IdentityScaffold(
      title: identityText(context, 'selectRanch'),
      busy: _busy,
      error: _error,
      onDismiss: () => setState(() => _error = null),
      onRefresh: _refresh,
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
        if (_invitations.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: MoxtonSpacing.section),
            child: MoxtonCard(
              borderColor: MoxtonColors.accent.withValues(alpha: 0.55),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  MoxtonSectionTitle(
                    title: identityText(context, 'invitation'),
                  ),
                  const SizedBox(height: MoxtonSpacing.tight),
                  for (final (index, invite) in _invitations.indexed) ...[
                    if (index > 0) const Divider(),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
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
          ),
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
                    subtitle: Text(
                      [
                        identityText(context, ranch.role.name),
                        if ((ranch.ranch['locality'] as String?)
                                    ?.trim()
                                    .isNotEmpty ==
                                true ||
                            (ranch.ranch['state_code'] as String?)
                                    ?.trim()
                                    .isNotEmpty ==
                                true)
                          [
                                (ranch.ranch['locality'] as String?)?.trim(),
                                (ranch.ranch['state_code'] as String?)?.trim(),
                              ]
                              .whereType<String>()
                              .where((value) => value.isNotEmpty)
                              .join(', '),
                      ].join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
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
        const SizedBox(height: MoxtonSpacing.section),
        if (ranches.isEmpty)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton.icon(
                onPressed: _busy
                    ? null
                    : () async {
                        await Navigator.push<void>(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const RanchEditPage(),
                          ),
                        );
                        if (mounted) _refresh();
                      },
                icon: const Icon(Icons.add),
                label: Text(identityText(context, 'createRanch')),
              ),
              const SizedBox(height: MoxtonSpacing.tight),
              FilledButton.icon(
                icon: const Icon(Icons.mail_outline),
                label: Text(identityText(context, 'enterInviteCode')),
                onPressed: _busy ? null : _joinWithCode,
              ),
            ],
          )
        else
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: MoxtonButton(
                    variant: MoxtonButtonVariant.secondary,
                    icon: Icons.add,
                    label: identityText(context, 'createRanch'),
                    onPressed: _busy
                        ? null
                        : () async {
                            await Navigator.push<void>(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const RanchEditPage(),
                              ),
                            );
                            if (mounted) _refresh();
                          },
                  ),
                ),
                const SizedBox(width: MoxtonSpacing.tight),
                Expanded(
                  child: MoxtonButton(
                    variant: MoxtonButtonVariant.secondary,
                    icon: Icons.mail_outline,
                    label: identityText(context, 'enterInviteCode'),
                    onPressed: _busy ? null : _joinWithCode,
                  ),
                ),
              ],
            ),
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

class _JoinRanchCodeSheet extends ConsumerStatefulWidget {
  const _JoinRanchCodeSheet();

  @override
  ConsumerState<_JoinRanchCodeSheet> createState() =>
      _JoinRanchCodeSheetState();
}

class _JoinRanchCodeSheetState extends ConsumerState<_JoinRanchCodeSheet> {
  final _code = TextEditingController();
  bool _busy = false;
  MoxtonFailureNotice? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final code = _code.text.trim().toUpperCase();
    if (!RegExp(r'^[A-F0-9]{8}$').hasMatch(code)) {
      setState(
        () => _error = MoxtonFailureNotice(
          identityText(context, 'inviteCodeLength'),
        ),
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(ranchIdentityControllerProvider)
          .acceptInvitationCode(code);
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() => _error = identityFailure(context, error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      MoxtonSheetTitle(
        identityText(context, 'joinByCode'),
        subtitle: identityText(context, 'joinCodeHelp'),
      ),
      const SizedBox(height: MoxtonSpacing.regular),
      TextField(
        controller: _code,
        autofocus: true,
        enabled: !_busy,
        textCapitalization: TextCapitalization.characters,
        textInputAction: TextInputAction.done,
        maxLength: 8,
        inputFormatters: [
          FilteringTextInputFormatter.allow(RegExp('[0-9a-fA-F]')),
        ],
        onChanged: (_) {
          setState(() => _error = null);
        },
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          labelText: identityText(context, 'inviteCode'),
          counterText: '',
          prefixIcon: const Icon(Icons.pin_outlined),
        ),
      ),
      MoxtonErrorBanner(
        notice: _error,
        onDismiss: () => setState(() => _error = null),
      ),
      const SizedBox(height: MoxtonSpacing.regular),
      MoxtonButton(
        loading: _busy,
        onPressed: _busy || _code.text.length != 8 ? null : _submit,
        label: identityText(context, 'joinByCode'),
      ),
    ],
  );
}

class RanchEditPage extends ConsumerStatefulWidget {
  const RanchEditPage({this.membership, super.key});
  final RanchMembership? membership;
  @override
  ConsumerState<RanchEditPage> createState() => _RanchEditPageState();
}

String newPlacesSessionToken() {
  final random = math.Random.secure();
  String hex(int count) =>
      List.generate(count, (_) => random.nextInt(16).toRadixString(16)).join();
  return '${hex(8)}-${hex(4)}-4${hex(3)}-${(8 + random.nextInt(4)).toRadixString(16)}${hex(3)}-${hex(12)}';
}

class _RanchEditPageState extends ConsumerState<RanchEditPage> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name, _locality, _address, _placeQuery;
  late String _state, _timeZone;
  String? _selectedLocality;
  MoxtonFailureNotice? _error;
  double? _latitude, _longitude;
  List<Map<String, dynamic>> _results = [];
  List<Map<String, dynamic>> _addressSuggestions = [];
  bool _busy = false;
  bool _searchingAddress = false;
  Timer? _searchDebounce;
  Timer? _addressDebounce;
  String _placesSessionToken = newPlacesSessionToken();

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
    _placeQuery = TextEditingController();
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
    _placeQuery.dispose();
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
        if (!mounted || _placeQuery.text.trim() != query) return;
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
          _placeQuery.text = fallbackDesc;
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
      _placesSessionToken = newPlacesSessionToken();
      if (!mounted) return;
      final formatted = (details['formatted_address'] as String?)?.trim() ?? '';
      final line1 = (details['address_line1'] as String?)?.trim() ?? '';
      final stateCode = (details['state_code'] as String?)?.trim() ?? '';
      final locality = (details['locality'] as String?)?.trim() ?? '';
      final tz = (details['time_zone'] as String?)?.trim() ?? '';
      final lat = details['latitude'];
      final lng = details['longitude'];
      setState(() {
        _placeQuery.text = fallbackDesc;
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
    onDismiss: () => setState(() => _error = null),
    children: [
      Form(
        key: _form,
        child: MoxtonCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _name,
                onChanged: (_) {
                  setState(() => _error = null);
                },
                enabled: !_busy,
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
              TextField(
                key: const ValueKey('ranch-place-search-field'),
                controller: _placeQuery,
                maxLength: 300,
                decoration: InputDecoration(
                  labelText: identityText(context, 'placeSearch'),
                  hintText: identityText(context, 'addressSearchHint'),
                  counterText: '',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _searchingAddress
                      ? const Padding(
                          padding: EdgeInsets.all(14),
                          child: SizedBox(
                            width: 16,
                            height: 16,
                            child: MoxtonSpinner(),
                          ),
                        )
                      : null,
                ),
                enabled: !_busy,
                onChanged: (value) {
                  if (_error != null) setState(() => _error = null);
                  _onAddressChanged(value);
                },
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
                              maxLines: 2,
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
              const SizedBox(height: MoxtonSpacing.regular),
              MoxtonSelectField<String>(
                key: ValueKey('state-$_state'),
                label: identityText(context, 'stateRegion'),
                value: _state,
                items: auStateCodes,
                itemLabel: (state) => state,
                enabled: !_busy,
                onChanged: _busy
                    ? null
                    : (value) => setState(() {
                        if (value == null) return;
                        _state = value;
                        _error = null;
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
                enabled: !_busy,
                onChanged: (value) {
                  if (_error != null) setState(() => _error = null);
                  _onLocalityChanged(value);
                },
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
                    _error = null;
                    _locality.text = _selectedLocality!;
                    _results = [];
                  }),
                ),
              const SizedBox(height: MoxtonSpacing.regular),
              TextFormField(
                controller: _address,
                maxLength: 300,
                maxLines: 2,
                minLines: 1,
                decoration: InputDecoration(
                  labelText: identityText(context, 'address'),
                  counterText: '',
                  prefixIcon: const Icon(Icons.place_outlined),
                ),
                enabled: !_busy,
              ),
              const SizedBox(height: MoxtonSpacing.tight),
              MoxtonSelectField<String>(
                key: ValueKey(_timeZone),
                label: identityText(context, 'timeZone'),
                value: _timeZone,
                items: auTimeZones,
                itemLabel: (zone) => zone,
                enabled: !_busy,
                onChanged: _busy
                    ? null
                    : (value) => setState(() {
                        if (value == null) return;
                        _error = null;
                        _timeZone = value;
                      }),
              ),
              const SizedBox(height: MoxtonSpacing.regular),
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
              MoxtonButton(
                loading: _busy,
                onPressed: _busy
                    ? null
                    : () => _run(() async {
                        if (!_form.currentState!.validate()) {
                          MoxtonHaptics.warning();
                          return;
                        }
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
                label: identityText(context, 'save'),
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
  MoxtonFailureNotice? _error;
  final _backupCardKey = GlobalKey();
  List<CloudBackupSummary> _backupSummaries = const [];
  bool _busy = false;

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

  Future<void> _openEditDisplayName(String currentName) async {
    final saved = await showMoxtonSheet<bool>(
      context,
      (_) => _EditDisplayNameSheet(initialName: currentName),
      title: identityText(context, 'accountEditNameTitle'),
    );
    if (saved == true && mounted) {
      identityMessage(context, identityText(context, 'profileSaved'));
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

  Future<void> _loadPendingBackup() async {
    final account = ref.read(ranchIdentityControllerProvider).accountId;
    final summaries = await ref
        .read(ranchDatabaseProvider)
        .pendingAccountBackupByRanch(account);
    if (!mounted) return;
    setState(
      () => _backupSummaries = summaries
          .where((item) => item.hasPending)
          .toList(),
    );
    if (_backupSummaries.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final card = _backupCardKey.currentContext;
      if (card != null) Scrollable.ensureVisible(card);
    });
  }

  Future<void> _refreshBackup() async {
    if (_busy) return;
    await _run(_loadPendingBackup);
  }

  Future<void> _openBackupQueue(CloudBackupSummary summary) async {
    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => RanchCloudQueuePage(
          scope: summary.scope,
          onRequestAccess: () => identityReauthenticate(context),
        ),
      ),
    );
    if (mounted) await _refreshBackup();
  }

  Future<void> _leave(bool delete) => _run(() async {
    final controller = ref.read(ranchIdentityControllerProvider);
    await _loadPendingBackup();
    if (!mounted || _backupSummaries.isNotEmpty) return;
    final action = identityText(context, delete ? 'deleteAccount' : 'signOut');
    final confirmed = await showMoxtonConfirmDialog(
      context,
      title: action,
      message: identityText(
        context,
        delete ? 'deleteAccountNotice' : 'leaveNotice',
      ),
      confirmLabel: action,
      destructive: true,
      barrierDismissible: false,
    );
    if (confirmed != true) return;
    await controller.signOut(deleteAccount: delete);
    if (mounted) Navigator.popUntil(context, (route) => route.isFirst);
  });

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(ranchUserProvider);
    final displayName = (user?['display_name'] as String?)?.trim() ?? '';
    final email = (user?['email'] as String?)?.trim() ?? '';
    final phone = (user?['phone_e164'] as String?)?.trim() ?? '';
    return IdentityScaffold(
      title: identityText(context, 'account'),
      busy: _busy,
      error: _error,
      onDismiss: () => setState(() => _error = null),
      children: [
        if (_backupSummaries.isNotEmpty) ...[
          _BackupProtectionCard(
            key: _backupCardKey,
            summaries: _backupSummaries,
            memberships: ref.watch(ranchMembershipsProvider),
            onOpenQueue: _openBackupQueue,
            onRefresh: _refreshBackup,
            busy: _busy,
          ),
          const SizedBox(height: MoxtonSpacing.regular),
        ],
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
        _AccountSectionHeader(identityText(context, 'accountProfileSection')),
        MoxtonCard(
          key: const ValueKey('account-profile-group'),
          padding: EdgeInsets.zero,
          child: _AccountSettingRow(
            key: const ValueKey('account-display-name-row'),
            leading: const Icon(
              Icons.badge_outlined,
              size: MoxtonIconSize.regular,
              color: MoxtonColors.textSecondary,
            ),
            title: identityText(context, 'displayName'),
            value: displayName.isNotEmpty
                ? displayName
                : identityText(context, 'unbound'),
            mutedValue: displayName.isEmpty,
            actionLabel: identityText(context, 'accountEditAction'),
            actionKey: const ValueKey('account-edit-name-btn'),
            onAction: _busy ? null : () => _openEditDisplayName(displayName),
          ),
        ),
        const SizedBox(height: MoxtonSpacing.section),
        _AccountSectionHeader(identityText(context, 'accountContactSection')),
        MoxtonCard(
          key: const ValueKey('account-signin-group'),
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _AccountSettingRow(
                key: const ValueKey('account-email-row'),
                leading: const Icon(
                  Icons.email_outlined,
                  size: MoxtonIconSize.regular,
                  color: MoxtonColors.textSecondary,
                ),
                title: identityText(context, 'accountEmail'),
                value: email.isNotEmpty
                    ? email
                    : identityText(context, 'unbound'),
                mutedValue: email.isEmpty,
                actionLabel: identityText(
                  context,
                  email.isNotEmpty
                      ? 'accountChangeAction'
                      : 'accountBindAction',
                ),
                onAction: _busy
                    ? null
                    : () => _openChangeIdentifier(phone: false),
              ),
              if (_smsAuth) ...[
                const _AccountGroupDivider(),
                _AccountSettingRow(
                  key: const ValueKey('account-phone-row'),
                  leading: const Icon(
                    Icons.phone_outlined,
                    size: MoxtonIconSize.regular,
                    color: MoxtonColors.textSecondary,
                  ),
                  title: identityText(context, 'accountPhone'),
                  value: phone.isNotEmpty
                      ? phone
                      : identityText(context, 'unbound'),
                  mutedValue: phone.isEmpty,
                  actionLabel: identityText(
                    context,
                    phone.isNotEmpty
                        ? 'accountChangeAction'
                        : 'accountBindAction',
                  ),
                  onAction: _busy
                      ? null
                      : () => _openChangeIdentifier(phone: true),
                ),
              ],
              if (email.isNotEmpty && ref.watch(ranchCloudAuthorizedProvider))
                _SocialSettings(key: ValueKey(email), email: email),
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

class _AccountSectionHeader extends StatelessWidget {
  const _AccountSectionHeader(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(
      left: MoxtonSpacing.inline,
      bottom: MoxtonSpacing.iconGap,
    ),
    child: Text(
      title,
      style: Theme.of(context).textTheme.labelMedium?.copyWith(
        color: MoxtonColors.textMuted,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

class _AccountGroupDivider extends StatelessWidget {
  const _AccountGroupDivider();

  @override
  Widget build(BuildContext context) => const Divider(
    indent: MoxtonSpacing.card + 24 + MoxtonSpacing.tight,
    endIndent: MoxtonSpacing.card,
  );
}

class _AccountSettingRow extends StatelessWidget {
  const _AccountSettingRow({
    required this.leading,
    required this.title,
    required this.actionLabel,
    this.value,
    this.mutedValue = false,
    this.onAction,
    this.actionKey,
    super.key,
  });

  final Widget leading;
  final String title;
  final String? value;
  final bool mutedValue;
  final String actionLabel;
  final VoidCallback? onAction;
  final Key? actionKey;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return InkWell(
      onTap: onAction,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            MoxtonSpacing.card,
            MoxtonSpacing.tight,
            MoxtonSpacing.iconGap,
            MoxtonSpacing.tight,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(width: 24, child: Center(child: leading)),
              const SizedBox(width: MoxtonSpacing.tight),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleSmall?.copyWith(
                        color: MoxtonColors.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (value != null && value!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        value!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodyMedium?.copyWith(
                          color: mutedValue
                              ? MoxtonColors.textMuted
                              : MoxtonColors.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: MoxtonSpacing.iconGap),
              TextButton(
                key: actionKey,
                onPressed: onAction,
                child: Text(actionLabel),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EditDisplayNameSheet extends ConsumerStatefulWidget {
  const _EditDisplayNameSheet({required this.initialName});

  final String initialName;

  @override
  ConsumerState<_EditDisplayNameSheet> createState() =>
      _EditDisplayNameSheetState();
}

class _EditDisplayNameSheetState extends ConsumerState<_EditDisplayNameSheet> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  );
  MoxtonFailureNotice? _error;
  String? _validationError;
  bool _busy = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final next = _controller.text.trim();
    if (next.isEmpty) {
      MoxtonHaptics.warning();
      setState(() {
        _validationError = identityText(context, 'accountNameRequired');
        _error = null;
      });
      return;
    }
    if (next == widget.initialName.trim()) {
      Navigator.pop(context, false);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _validationError = null;
    });
    try {
      await ref
          .read(ranchIdentityControllerProvider)
          .updateProfile(next, identityLocale(context));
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
    final trimmed = _controller.text.trim();
    final canSave =
        !_busy && trimmed.isNotEmpty && trimmed != widget.initialName.trim();
    return PopScope(
      canPop: !_busy,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MoxtonErrorBanner(
            notice: _error,
            onDismiss: () => setState(() => _error = null),
          ),
          TextField(
            key: const ValueKey('account-name-input'),
            controller: _controller,
            autofocus: true,
            enabled: !_busy,
            maxLength: 80,
            textInputAction: TextInputAction.done,
            onChanged: (_) {
              if (_validationError != null || _error != null) {
                setState(() {
                  _validationError = null;
                  _error = null;
                });
              } else {
                setState(() {});
              }
            },
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: identityText(context, 'displayName'),
              prefixIcon: const Icon(Icons.badge_outlined),
              errorText: _validationError,
              counterText: '',
            ),
          ),
          const SizedBox(height: MoxtonSpacing.regular),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _busy ? null : () => Navigator.pop(context, false),
                  child: Text(identityText(context, 'cancel')),
                ),
              ),
              const SizedBox(width: MoxtonSpacing.tight),
              Expanded(
                child: MoxtonButton(
                  key: const ValueKey('account-name-save-btn'),
                  loading: _busy,
                  onPressed: canSave ? _submit : null,
                  label: identityText(context, 'save'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BackupProtectionCard extends StatelessWidget {
  const _BackupProtectionCard({
    super.key,
    required this.summaries,
    required this.memberships,
    required this.onOpenQueue,
    required this.onRefresh,
    required this.busy,
  });

  final List<CloudBackupSummary> summaries;
  final List<RanchMembership> memberships;
  final Future<void> Function(CloudBackupSummary summary) onOpenQueue;
  final Future<void> Function() onRefresh;
  final bool busy;

  String _name(CloudBackupSummary summary) =>
      memberships
          .where((membership) => membership.id == summary.scope.ranchId)
          .map((membership) => membership.name)
          .firstOrNull ??
      summary.scope.ranchId;

  String _hint(BuildContext context, CloudBackupSummary summary) {
    final strings = RanchStrings.of(context);
    if (summary.conflicts > 0) {
      return strings.text('backupRanchConflict', {'count': summary.conflicts});
    }
    if (summary.storage > 0) return strings.text('backupRanchStorage');
    if (summary.permission > 0) return strings.text('backupRanchPermission');
    if (summary.network > 0) return strings.text('backupRanchNetwork');
    if (summary.blocked > 0) return strings.text('backupRanchPermission');
    if (summary.originals > 0) return strings.text('backupRanchPhotos');
    return strings.text('backupRanchNetwork');
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    return MoxtonCard(
      backgroundColor: MoxtonColors.surfaceRaised,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MoxtonInlineAlert(
            type: MoxtonAlertType.warning,
            message: strings.text('backupBlockedAction'),
            description: strings.text('backupBlocked', {
              'records': summaries.fold<int>(0, (n, item) => n + item.records),
              'originals': summaries.fold<int>(
                0,
                (n, item) => n + item.originals,
              ),
              'bytes': summaries.fold<int>(0, (n, item) => n + item.bytes),
            }),
          ),
          const SizedBox(height: MoxtonSpacing.tight),
          for (final (index, summary) in summaries.indexed) ...[
            if (index > 0) const Divider(height: MoxtonSpacing.section),
            Text(
              _name(summary),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: MoxtonSpacing.inline),
            Text(
              strings.text('backupRanchSummary', {
                'records': summary.records,
                'originals': summary.originals,
              }),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: MoxtonSpacing.inline),
            Text(
              _hint(context, summary),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: MoxtonSpacing.iconGap),
            MoxtonButton(
              variant: MoxtonButtonVariant.secondary,
              icon: Icons.cloud_queue_outlined,
              label: strings.text('backupRanchReview', {
                'name': _name(summary),
              }),
              onPressed: busy ? null : () => onOpenQueue(summary),
            ),
          ],
          const SizedBox(height: MoxtonSpacing.tight),
          MoxtonButton(
            variant: MoxtonButtonVariant.secondary,
            icon: Icons.sync,
            label: strings.text('backupCheckAgain'),
            loading: busy,
            onPressed: busy ? null : onRefresh,
          ),
        ],
      ),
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
  MoxtonFailureNotice? _error;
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
      if (LoginIdentifier.parse(_identifier.text).kind !=
          (widget.phone ? 'phone' : 'email')) {
        throw const RanchFailure(FailureKind.validation);
      }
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
      setState(
        () => _error = MoxtonFailureNotice(
          identityText(context, 'failureValidation'),
        ),
      );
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
        MoxtonSheetTitle(
          identityText(
            context,
            widget.phone ? 'changeIdentifier' : 'changeEmailOnly',
          ),
        ),
        const SizedBox(height: MoxtonSpacing.regular),
        TextField(
          controller: _identifier,
          enabled: !_busy,
          keyboardType: widget.phone
              ? TextInputType.phone
              : TextInputType.emailAddress,
          onChanged: (_) {
            _challengeId = null;
            if (_error != null) setState(() => _error = null);
          },
          decoration: InputDecoration(
            labelText: identityText(
              context,
              widget.phone ? 'newIdentifier' : 'loginEmail',
            ),
            prefixIcon: Icon(
              widget.phone ? Icons.phone_outlined : Icons.email_outlined,
            ),
          ),
        ),
        const SizedBox(height: MoxtonSpacing.tight),
        TextField(
          controller: _code,
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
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
        MoxtonErrorBanner(
          notice: _error,
          onDismiss: () => setState(() => _error = null),
        ),
        const SizedBox(height: MoxtonSpacing.section),
        MoxtonButton(
          loading: _busy,
          onPressed: _busy ? null : _save,
          label: identityText(context, 'save'),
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
              final confirmed = await showMoxtonConfirmDialog(
                context,
                title: identityText(context, 'deleteRanch'),
                message: identityText(context, 'deleteRanchNotice'),
                confirmLabel: identityText(context, 'deleteRanch'),
                destructive: true,
                barrierDismissible: false,
              );
              if (!confirmed || !context.mounted) return;
              try {
                await runWithMoxtonLoading(
                  context,
                  identityText(context, 'deletingRanch'),
                  () => ref
                      .read(ranchIdentityControllerProvider)
                      .deleteRanch(scope),
                );
                if (context.mounted) Navigator.pop(context);
              } catch (error) {
                if (context.mounted) {
                  identityMessage(
                    context,
                    error is RanchFailure && error.kind == FailureKind.conflict
                        ? identityText(context, 'ranchNotEmpty')
                        : identityFailureText(context, error),
                    type: MoxtonToastType.error,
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
  MoxtonFailureNotice? _error;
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
      'identifier_hint',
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
      onDismiss: () => setState(() => _error = null),
      onRefresh: _refresh,
      children: [
        if (_members.isEmpty && _busy) const MoxtonSkeletonList(count: 2),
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
                if ((member['email'] as String?)?.trim().isNotEmpty == true &&
                    _memberDisplayName(context, member, profile) !=
                        (member['email'] as String).trim()) ...[
                  const SizedBox(height: MoxtonSpacing.inline),
                  Text(
                    (member['email'] as String).trim(),
                    style: Theme.of(context).textTheme.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                const SizedBox(height: MoxtonSpacing.inline),
                Text(
                  identityText(context, member['status'] as String),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (member['status'] == 'invited' &&
                    member['invitation_code'] is String) ...[
                  const SizedBox(height: MoxtonSpacing.inline),
                  SelectableText(
                    '${identityText(context, 'inviteCode')}: ${member['invitation_code']}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: MoxtonColors.accentBright,
                      fontFeatures: MoxtonType.figures,
                    ),
                  ),
                ],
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
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minWidth: 240,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    MoxtonMenuItem(
                                      Icons.manage_accounts_outlined,
                                      identityText(context, role.name),
                                      selected: member['role'] == role.name,
                                    ),
                                    const SizedBox(
                                      height: MoxtonSpacing.inline,
                                    ),
                                    Text(
                                      identityText(
                                        context,
                                        'rolePermission${role.name[0].toUpperCase()}${role.name.substring(1)}',
                                      ),
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodySmall,
                                    ),
                                  ],
                                ),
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
                                final confirmed = await showMoxtonConfirmDialog(
                                  context,
                                  title: identityText(context, 'removeMember'),
                                  message: identityText(
                                    context,
                                    'removeMemberConfirm',
                                    {'name': name},
                                  ),
                                  confirmLabel: identityText(
                                    context,
                                    'removeAccess',
                                  ),
                                  destructive: true,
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
                keyboardType: TextInputType.emailAddress,
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
                enabled: !_busy,
                decoration: InputDecoration(
                  labelText: identityText(context, 'memberEmail'),
                  hintText: identityText(context, 'memberEmailHint'),
                  prefixIcon: const Icon(Icons.person_add_alt_outlined),
                ),
              ),
              const SizedBox(height: MoxtonSpacing.tight),
              MoxtonSelectField<RanchRole>(
                label: identityText(context, 'role'),
                value: _role,
                items: allowed,
                itemLabel: (role) => identityText(context, role.name),
                itemDetail: (role) => identityText(
                  context,
                  'rolePermission${role.name[0].toUpperCase()}${role.name.substring(1)}',
                ),
                sheetSubtitle: identityText(context, 'rolePermissionsWeb'),
                enabled: !_busy,
                onChanged: _busy
                    ? null
                    : (value) => setState(() {
                        if (value == null) return;
                        _error = null;
                        _role = value;
                      }),
              ),
              const SizedBox(height: MoxtonSpacing.regular),
              MoxtonButton(
                loading: _busy,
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
                label: identityText(context, 'inviteMember'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
