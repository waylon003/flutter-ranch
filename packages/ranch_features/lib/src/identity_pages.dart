import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';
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
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => const RanchSignInPage(reauthentication: true),
      ),
    );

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
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(
            padding: const EdgeInsets.all(20),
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
                const SizedBox(height: 16),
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
            const SizedBox(height: 24),
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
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
  bool _accepted = false, _password = false, _reset = false, _busy = false;
  int _retrySeconds = 0;
  Timer? _timer;
  RanchIdentityController get controller =>
      ref.read(ranchIdentityControllerProvider);
  @override
  void initState() {
    super.initState();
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
  @override
  Widget build(BuildContext context) => IdentityScaffold(
    title: identityText(
      context,
      _reset
          ? 'forgotPassword'
          : widget.reauthentication
          ? 'reauth'
          : 'signInTitle',
    ),
    busy: _busy,
    error: _error,
    children: [
      MoxtonCard(
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Center(child: MoxtonBrandMark(size: 84)),
              const SizedBox(height: 20),
              Text(
                identityText(context, 'signInRequired'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _identifier,
                enabled: !_busy,
                autofillHints: const [AutofillHints.username],
                keyboardType: TextInputType.emailAddress,
                decoration: InputDecoration(
                  labelText: identityText(context, 'identifier'),
                  helperText: identityText(context, 'identifierHint'),
                  helperMaxLines: 3,
                ),
                onChanged: (_) {
                  _challengeId = null;
                },
                validator: (value) {
                  try {
                    LoginIdentifier.parse(value ?? '');
                    return null;
                  } catch (_) {
                    return identityText(context, 'failureValidation');
                  }
                },
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _secret,
                enabled: !_busy,
                obscureText: _password && !_reset,
                autofillHints: _password && !_reset
                    ? const [AutofillHints.password]
                    : const [AutofillHints.oneTimeCode],
                keyboardType: _password && !_reset
                    ? TextInputType.visiblePassword
                    : TextInputType.number,
                decoration: InputDecoration(
                  labelText: identityText(
                    context,
                    _password && !_reset ? 'password' : 'code',
                  ),
                ),
                validator: (value) {
                  if (_password && !_reset) {
                    return (value?.isNotEmpty ?? false)
                        ? null
                        : identityText(context, 'failureValidation');
                  }
                  if (!RegExp(r'^[0-9]{6}$').hasMatch(value ?? '') ||
                      _challengeId == null ||
                      LoginIdentifier.parse(_identifier.text).value !=
                          _challengeIdentifier) {
                    return identityText(context, 'failureValidation');
                  }
                  return null;
                },
              ),
              if (!_password || _reset)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(
                    onPressed: _busy || _retrySeconds > 0 ? null : _requestCode,
                    child: Text(
                      identityText(
                        context,
                        _retrySeconds > 0 ? 'retryCode' : 'getCode',
                        {'seconds': _retrySeconds},
                      ),
                    ),
                  ),
                ),
              if (_reset)
                TextFormField(
                  controller: _newPassword,
                  obscureText: true,
                  enabled: !_busy,
                  decoration: InputDecoration(
                    labelText: identityText(context, 'newPassword'),
                  ),
                  validator: (value) =>
                      value != null && value.length >= 12 && value.length <= 128
                      ? null
                      : identityText(context, 'failureValidation'),
                ),
              if (!_reset) ...[
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _accepted,
                  onChanged: _busy
                      ? null
                      : (value) => setState(() => _accepted = value!),
                  title: Text(identityText(context, 'acceptLegal')),
                ),
                TextButton(
                  onPressed: _legal == null
                      ? () => _loadLegal(identityLocale(context))
                      : () => Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                            builder: (_) => RanchLegalPage(documents: _legal),
                          ),
                        ),
                  child: Text(
                    identityText(
                      context,
                      _legal == null ? 'legalLoading' : 'legal',
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _busy || (!_reset && (!_accepted || _legal == null))
                    ? null
                    : _submit,
                child: Text(
                  identityText(context, _reset ? 'forgotPassword' : 'signIn'),
                ),
              ),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => _mode(password: !_password, reset: false),
                child: Text(
                  identityText(context, _password ? 'useCode' : 'usePassword'),
                ),
              ),
              if (!_reset)
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => _mode(password: false, reset: true),
                  child: Text(identityText(context, 'forgotPassword')),
                ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 20),
      Text(identityText(context, 'firstLoginOnline')),
    ],
  );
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
            padding: const EdgeInsets.only(bottom: 16),
            child: Text(identityText(context, 'sessionPaused')),
          ),
        Text(identityText(context, 'switchRanchNotice')),
        const SizedBox(height: 16),
        if (ranches.isEmpty)
          MoxtonCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  identityText(context, 'noRanches'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Text(identityText(context, 'ranchOnboarding')),
              ],
            ),
          ),
        for (final ranch in ranches)
          ListTile(
            title: Text(ranch.name),
            subtitle: Text(identityText(context, ranch.role.name)),
            trailing: ref.watch(activeRanchIdProvider) == ranch.id
                ? const Icon(Icons.check)
                : const Icon(Icons.chevron_right),
            onTap: _busy ? null : () => _select(ranch),
          ),
        const SizedBox(height: 16),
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
        const SizedBox(height: 24),
        MoxtonSectionTitle(title: identityText(context, 'invitation')),
        if (!_busy && _invitations.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(identityText(context, 'noInvitations')),
          ),
        for (final invite in _invitations)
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

class _RanchEditPageState extends ConsumerState<RanchEditPage> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name, _locality, _address;
  late String _state, _timeZone;
  String? _selectedLocality, _error;
  List<Map<String, dynamic>> _results = [];
  bool _busy = false;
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
  }

  @override
  void dispose() {
    _name.dispose();
    _locality.dispose();
    _address.dispose();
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
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? identityText(context, 'failureValidation')
                    : null,
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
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
              const SizedBox(height: 16),
              TextFormField(
                controller: _locality,
                maxLength: 120,
                decoration: InputDecoration(
                  labelText: identityText(context, 'locality'),
                ),
                onChanged: (_) => _selectedLocality = null,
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
              const SizedBox(height: 16),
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
              const SizedBox(height: 16),
              TextFormField(
                controller: _address,
                maxLength: 300,
                decoration: InputDecoration(
                  labelText: identityText(context, 'address'),
                ),
              ),
              const SizedBox(height: 20),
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
                            }, id: widget.membership?.id);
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
  final _name = TextEditingController(),
      _identifier = TextEditingController(),
      _code = TextEditingController();
  String? _error, _challengeId;
  bool _busy = false;
  int _retrySeconds = 0;
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    _name.text = ref.read(ranchUserProvider)?['display_name'] as String? ?? '';
  }

  @override
  void dispose() {
    _timer?.cancel();
    _name.dispose();
    _identifier.dispose();
    _code.dispose();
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
          TextButton(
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
    return IdentityScaffold(
      title: identityText(context, 'account'),
      busy: _busy,
      error: _error,
      children: [
        if (!ref.watch(ranchCloudAuthorizedProvider)) ...[
          Text(identityText(context, 'sessionPaused')),
          TextButton(
            onPressed: () => identityReauthenticate(context),
            child: Text(identityText(context, 'reauth')),
          ),
        ],
        MoxtonCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${user?['email'] ?? identityText(context, 'unbound')}\n${user?['phone_e164'] ?? identityText(context, 'unbound')}',
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _name,
                maxLength: 80,
                decoration: InputDecoration(
                  labelText: identityText(context, 'displayName'),
                ),
              ),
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
        const SizedBox(height: 20),
        MoxtonCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                identityText(context, 'changeIdentifier'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _identifier,
                keyboardType: TextInputType.emailAddress,
                onChanged: (_) => _challengeId = null,
                decoration: InputDecoration(
                  labelText: identityText(context, 'newIdentifier'),
                ),
              ),
              TextButton(
                onPressed: _busy || _retrySeconds > 0
                    ? null
                    : () => _run(() async {
                        final challenge = await ref
                            .read(ranchIdentityControllerProvider)
                            .identifierChallenge(_identifier.text);
                        _challengeId = challenge['challenge_id'] as String;
                        _retrySeconds = challenge['retry_after'] as int;
                        _timer?.cancel();
                        _timer = Timer.periodic(const Duration(seconds: 1), (
                          timer,
                        ) {
                          if (!mounted || _retrySeconds <= 1) {
                            timer.cancel();
                            if (mounted) setState(() => _retrySeconds = 0);
                          } else {
                            setState(() => _retrySeconds--);
                          }
                        });
                      }),
                child: Text(
                  identityText(
                    context,
                    _retrySeconds > 0 ? 'retryCode' : 'getCode',
                    {'seconds': _retrySeconds},
                  ),
                ),
              ),
              TextField(
                controller: _code,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: identityText(context, 'code'),
                ),
              ),
              FilledButton(
                onPressed: _busy
                    ? null
                    : () => _run(() async {
                        if (_challengeId == null ||
                            !RegExp(r'^[0-9]{6}$').hasMatch(_code.text)) {
                          throw const RanchFailure(FailureKind.validation);
                        }
                        await ref
                            .read(ranchIdentityControllerProvider)
                            .changeIdentifier(_challengeId!, _code.text);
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
        const SizedBox(height: 28),
        OutlinedButton(
          onPressed: _busy ? null : () => _leave(false),
          child: Text(identityText(context, 'signOut')),
        ),
        const SizedBox(height: 12),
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

class RanchManagementPage extends ConsumerWidget {
  const RanchManagementPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final membership = ref.watch(activeRanchMembershipProvider);
    final scope = ref.watch(activeRanchScopeProvider);
    return IdentityScaffold(
      title: identityText(context, 'ranchManagement'),
      children: [
        if (membership != null)
          MoxtonCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  membership.name,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                Text(identityText(context, membership.role.name)),
                Text(
                  '${membership.ranch['locality']} · ${membership.ranch['time_zone']}',
                ),
              ],
            ),
          ),
        const SizedBox(height: 16),
        ListTile(
          title: Text(identityText(context, 'selectRanch')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(builder: (_) => const RanchSelectionPage()),
          ),
        ),
        if (membership?.role.canEditRanch ?? false)
          ListTile(
            title: Text(identityText(context, 'editRanch')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => RanchEditPage(membership: membership),
              ),
            ),
          ),
        if ((membership?.role.canManageMembers ?? false) && scope != null)
          ListTile(
            title: Text(identityText(context, 'members')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => RanchMembersPage(scope: scope),
              ),
            ),
          ),
        if (membership?.role == RanchRole.owner && scope != null) ...[
          const SizedBox(height: 24),
          OutlinedButton(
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
                    TextButton(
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
  @override
  Widget build(BuildContext context) {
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
          Text(identityText(context, 'noMembers')),
        for (final member in _members)
          MoxtonCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  member['display_name'] as String,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(
                  '${identityText(context, member['role'] as String)} · ${identityText(context, member['status'] as String)}',
                ),
                if (ownRole.canManageRole(
                  RanchRole.parse(member['role'] as String),
                ))
                  Wrap(
                    spacing: 12,
                    children: [
                      PopupMenuButton<RanchRole>(
                        enabled: !_busy,
                        tooltip: identityText(context, 'role'),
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
                              child: Text(identityText(context, role.name)),
                            ),
                        ],
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(identityText(context, 'role')),
                        ),
                      ),
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => _run(() async {
                                await ref
                                    .read(ranchIdentityControllerProvider)
                                    .changeMember(widget.scope, member);
                                await _refresh();
                              }),
                        child: Text(identityText(context, 'removeMember')),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        const SizedBox(height: 20),
        TextField(
          controller: _identifier,
          decoration: InputDecoration(
            labelText: identityText(context, 'identifier'),
          ),
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<RanchRole>(
          initialValue: _role,
          decoration: InputDecoration(labelText: identityText(context, 'role')),
          items: [
            for (final role in allowed)
              DropdownMenuItem(
                value: role,
                child: Text(identityText(context, role.name)),
              ),
          ],
          onChanged: _busy ? null : (value) => setState(() => _role = value!),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _busy
              ? null
              : () => _run(() async {
                  await ref
                      .read(ranchIdentityControllerProvider)
                      .inviteMember(widget.scope, _identifier.text, _role);
                  _identifier.clear();
                  await _refresh();
                }),
          child: Text(identityText(context, 'inviteMember')),
        ),
        OutlinedButton(
          onPressed: _busy ? null : _refresh,
          child: Text(identityText(context, 'refresh')),
        ),
      ],
    );
  }
}
