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
    if (rows == null && failure == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: MoxtonSpacing.section),
      child: MoxtonCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              label('socialSettings'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (rows != null)
              for (final key in _providers.keys.where(
                (k) =>
                    availableProviders.contains(k) ||
                    rows!.any((e) => e['provider'] == k),
              ))
                Builder(
                  builder: (context) {
                    final row = rows!
                        .where((e) => e['provider'] == key)
                        .firstOrNull;
                    final action = label(
                      row == null ? 'socialBind' : 'socialRemove',
                    );
                    final locked = row != null && row['can_unlink'] != true;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(label('${_providers[key]}Name')),
                            ),
                            TextButton(
                              onPressed: busy || locked || provider != null
                                  ? null
                                  : () => start(key, row == null),
                              child: Text(action),
                            ),
                          ],
                        ),
                        if (row?['provider_email'] != null)
                          Text(
                            row!['provider_email'] as String,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        if (locked)
                          Text(
                            label('socialLast'),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        if (provider == key) ...[
                          Text(label('socialVerify')),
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
                      ],
                    );
                  },
                ),
            MoxtonErrorBanner(
              notice: failure,
              onDismiss: () => setState(() => failure = null),
            ),
          ],
        ),
      ),
    );
  }
}
