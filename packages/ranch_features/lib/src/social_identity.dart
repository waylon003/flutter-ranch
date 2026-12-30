part of 'identity_pages.dart';

const _providers = {'google': 'socialGoogle', 'apple': 'socialApple'};
Future<Map<String, String>> _authorize(
  RanchIdentityController controller,
  String provider,
) async {
  final start = await controller.startSocial(provider);
  const scheme = 'com.moxton.ranch.auth';
  const failure = RanchFailure(FailureKind.unauthorized, code: 'SOCIAL_FAILED');
  try {
    final url = Uri.parse(
      await FlutterWebAuth2.authenticate(
        url: start['url'] as String,
        callbackUrlScheme: scheme,
      ),
    );
    final ticket = Uri.splitQueryString(url.fragment)['ticket'];
    if (url.scheme != scheme || url.host != 'callback' || ticket == null) {
      throw failure;
    }
    return {'ticket': ticket, 'proof': start['proof'] as String};
  } catch (_) {
    throw failure;
  }
}

class _SocialSettings extends ConsumerStatefulWidget {
  const _SocialSettings({required this.email, super.key});
  final String email;
  @override
  ConsumerState<_SocialSettings> createState() => _SocialSettingsState();
}

class _SocialSettingsState extends ConsumerState<_SocialSettings> {
  RanchIdentityController get controller =>
      ref.read(ranchIdentityControllerProvider);
  List<Map<String, dynamic>>? rows;
  List<String> availableProviders = const [];
  bool busy = false;
  String? provider, challenge;
  Map<String, String>? ticket;
  final code = TextEditingController();
  MoxtonFailureNotice? failure;
  @override
  void initState() {
    super.initState();
    unawaited(
      _run(() async {
        final enabled = await controller.socialProviders();
        if (enabled.isNotEmpty && mounted) {
          availableProviders = enabled;
          rows = await controller.linkedIdentities();
        }
      }),
    );
  }

  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() task) async {
    if (busy) return;
    setState(() {
      busy = true;
      failure = null;
    });
    try {
      await task();
    } catch (error) {
      if (mounted) failure = identityFailure(context, error);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void clear() {
    provider = null;
    challenge = null;
    ticket = null;
    failure = null;
    code.clear();
  }

  void start(String key, bool bind) => _run(() async {
    final locale = identityLocale(context);
    clear();
    if (bind) ticket = await _authorize(controller, key);
    if (!mounted) return;
    final result = await controller.challenge(
      widget.email,
      locale,
      purpose: 'manage_identity',
    );
    if (!mounted) return;
    provider = key;
    challenge = result['challenge_id'] as String;
  });
  void confirm(String? id) => _run(() async {
    await controller.manageIdentity(
      id: id,
      ticket: ticket,
      challengeId: challenge!,
      code: code.text.trim(),
    );
    if (!mounted) return;
    clear();
    rows = await controller.linkedIdentities();
  });
  @override
  Widget build(BuildContext context) {
    String label(String key) => identityText(context, key);
    final visibleKeys = rows == null
        ? const <String>[]
        : _providers.keys
              .where(
                (k) =>
                    availableProviders.contains(k) ||
                    rows!.any((e) => e['provider'] == k),
              )
              .toList(growable: false);
    if (visibleKeys.isEmpty && failure == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final key in visibleKeys)
          Builder(
            builder: (context) {
              final row = rows!.where((e) => e['provider'] == key).firstOrNull;
              final action = label(row == null ? 'socialBind' : 'socialRemove');
              final locked = row != null && row['can_unlink'] != true;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _AccountGroupDivider(),
                  _AccountSettingRow(
                    key: ValueKey('account-social-$key-row'),
                    leading: key == 'google'
                        ? const MoxtonGoogleLogo(size: 20)
                        : key == 'apple'
                        ? const MoxtonAppleLogo(size: 20)
                        : const Icon(
                            Icons.link,
                            size: MoxtonIconSize.regular,
                            color: MoxtonColors.textSecondary,
                          ),
                    title: label('${_providers[key]}Name'),
                    value: row?['provider_email'] as String?,
                    actionLabel: action,
                    onAction: busy || locked || provider != null
                        ? null
                        : () => start(key, row == null),
                  ),
                  if (locked)
                    Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        MoxtonSpacing.card + 24 + MoxtonSpacing.tight,
                        0,
                        MoxtonSpacing.card,
                        MoxtonSpacing.tight,
                      ),
                      child: Text(
                        label('socialLast'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  if (provider == key)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        MoxtonSpacing.card,
                        0,
                        MoxtonSpacing.card,
                        MoxtonSpacing.card,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            label('socialVerify'),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: MoxtonSpacing.tight),
                          TextFormField(
                            controller: code,
                            keyboardType: TextInputType.number,
                            autofillHints: const [AutofillHints.oneTimeCode],
                            maxLength: 6,
                            decoration: InputDecoration(
                              labelText: label('code'),
                            ),
                          ),
                          Wrap(
                            alignment: WrapAlignment.end,
                            spacing: MoxtonSpacing.iconGap,
                            children: [
                              TextButton(
                                onPressed: busy ? null : () => setState(clear),
                                child: Text(label('socialCancel')),
                              ),
                              FilledButton(
                                onPressed: busy
                                    ? null
                                    : () => confirm(row?['id'] as String?),
                                child: Text(action),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        if (failure != null) ...[
          if (visibleKeys.isEmpty) const _AccountGroupDivider(),
          Padding(
            padding: const EdgeInsets.all(MoxtonSpacing.card),
            child: MoxtonErrorBanner(
              notice: failure,
              onDismiss: () => setState(() => failure = null),
            ),
          ),
        ],
      ],
    );
  }
}
