import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_ui/ranch_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'identity_pages.dart';
import 'app_version.dart';

class RanchLegalPage extends ConsumerStatefulWidget {
  const RanchLegalPage({this.documents, super.key});
  final Map<String, dynamic>? documents;
  @override
  ConsumerState<RanchLegalPage> createState() => _RanchLegalPageState();
}

class _RanchLegalPageState extends ConsumerState<RanchLegalPage> {
  Map<String, dynamic>? _documents;
  MoxtonFailureNotice? _error;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    _documents = widget.documents;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_documents == null && !_busy) _load();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final documents = await ref
          .read(ranchIdentityControllerProvider)
          .legal(identityLocale(context));
      if (mounted) setState(() => _documents = documents);
    } catch (error) {
      if (mounted) setState(() => _error = identityFailure(context, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => IdentityScaffold(
    title: identityText(context, 'legal'),
    busy: _busy,
    error: _error,
    children: [
      if (_documents != null) ...[
        Text(
          '${_documents!['version']}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: MoxtonSpacing.regular),
        Text(
          identityText(context, 'terms'),
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: MoxtonSpacing.tight),
        _LegalMarkdown(_documents!['terms_markdown'] as String),
        const SizedBox(height: MoxtonSpacing.section),
        Text(
          identityText(context, 'privacy'),
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: MoxtonSpacing.tight),
        _LegalMarkdown(_documents!['privacy_markdown'] as String),
      ],
      if (_error != null)
        OutlinedButton(
          onPressed: _busy ? null : _load,
          child: Text(identityText(context, 'retry')),
        ),
    ],
  );
}

/// 仅解析法务文档需要的排版。链接保留文字，绝不加载远程媒体或执行 HTML。
class _LegalMarkdown extends StatelessWidget {
  const _LegalMarkdown(this.source);
  final String source;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final heading = RegExp(r'^(#{1,6})\s+');
    final bullet = RegExp(r'^[-+*]\s+');
    final bold = RegExp(r'\*\*([^*\n]+)\*\*');
    final link = RegExp(r'!?\[([^\]]*)\]\([^)]*\)');
    final lines = const LineSplitter().convert(source);
    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: lines.where((l) => l.trim().isNotEmpty).map((line) {
          final raw = line.trim();
          final title = heading.hasMatch(raw);
          final item = bullet.hasMatch(raw);
          final text = raw
              .replaceFirst(heading, '')
              .replaceFirst(bullet, '•  ')
              .replaceAllMapped(link, (m) => m[1]!);
          final spans = <InlineSpan>[];
          var start = 0;
          for (final m in bold.allMatches(text)) {
            spans.add(TextSpan(text: text.substring(start, m.start)));
            spans.add(
              TextSpan(
                text: m[1],
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  color: MoxtonColors.textPrimary,
                ),
              ),
            );
            start = m.end;
          }
          spans.add(TextSpan(text: text.substring(start)));
          return Padding(
            padding: EdgeInsets.only(
              left: item ? MoxtonSpacing.iconGap : 0,
              top: title ? MoxtonSpacing.tight : 0,
              bottom: MoxtonSpacing.iconGap,
            ),
            child: Semantics(
              header: title,
              child: Text.rich(
                TextSpan(children: spans),
                style: title
                    ? theme.titleMedium
                    : theme.bodyMedium?.copyWith(height: 1.6),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

class RanchFeedbackPage extends ConsumerStatefulWidget {
  const RanchFeedbackPage({super.key});
  @override
  ConsumerState<RanchFeedbackPage> createState() => _RanchFeedbackPageState();
}

class _RanchFeedbackPageState extends ConsumerState<RanchFeedbackPage> {
  final _message = TextEditingController();
  final _files = <XFile>[];
  MoxtonFailureNotice? _error;
  String _category = 'other';
  int _uploaded = 0;
  bool _busy = false;
  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    try {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'JPEG / PNG',
            extensions: ['jpg', 'jpeg', 'png'],
            mimeTypes: ['image/jpeg', 'image/png'],
            uniformTypeIdentifiers: ['public.jpeg', 'public.png'],
          ),
        ],
      );
      if (file == null) return;
      if (await file.length() > 10485760) {
        throw const RanchFailure(
          FailureKind.validation,
          code: 'INVALID_ATTACHMENT',
        );
      }
      if (mounted) {
        setState(() {
          _error = null;
          _files.add(file);
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = identityFailure(context, error));
    }
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _uploaded = 0;
      _error = null;
    });
    final uploader = FeedbackAttachmentUploader(
      ref.read(cloudHttpClientProvider),
    );
    try {
      final locale = identityLocale(context);
      if (_message.text.trim().isEmpty || _message.text.length > 4000) {
        throw const RanchFailure(FailureKind.validation);
      }
      final attachments = <Map<String, String>>[];
      for (final file in _files) {
        if (!mounted) return;
        final bytes = await file.readAsBytes();
        final isPng =
            bytes.length >= 8 &&
            bytes[0] == 0x89 &&
            bytes[1] == 0x50 &&
            bytes[2] == 0x4e &&
            bytes[3] == 0x47;
        final isJpeg =
            bytes.length >= 3 &&
            bytes[0] == 0xff &&
            bytes[1] == 0xd8 &&
            bytes[2] == 0xff;
        if (!isPng && !isJpeg) {
          throw const RanchFailure(
            FailureKind.validation,
            code: 'INVALID_ATTACHMENT',
          );
        }
        attachments.add(
          await uploader.upload(
            bytes,
            contentType: isPng ? 'image/png' : 'image/jpeg',
            sha256: sha256.convert(bytes).toString(),
          ),
        );
        if (!mounted) return;
        setState(() => _uploaded = attachments.length);
      }
      await ref
          .read(cloudHttpClientProvider)
          .accountRequest(
            'POST',
            '/me/feedback',
            body: {
              'message': _message.text.trim(),
              'category': _category,
              'locale': locale,
              'attachments': attachments,
            },
          );
      if (mounted) {
        identityMessage(
          context,
          identityText(context, 'feedbackSent'),
          type: MoxtonToastType.success,
        );
        Navigator.pop(context);
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error =
              error is RanchFailure && error.code == 'INVALID_ATTACHMENT'
              ? MoxtonFailureNotice(identityText(context, 'attachmentInvalid'))
              : identityFailure(context, error),
        );
      }
    } finally {
      uploader.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => IdentityScaffold(
    title: identityText(context, 'feedback'),
    busy: _busy,
    error: _error,
    onDismiss: () => setState(() => _error = null),
    children: [
      Text(
        identityText(context, 'feedbackCategory'),
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const SizedBox(height: MoxtonSpacing.iconGap),
      Wrap(
        spacing: MoxtonSpacing.iconGap,
        runSpacing: MoxtonSpacing.inline,
        children: [
          for (final kind in ['bug', 'hardware', 'feature', 'ux', 'other'])
            MoxtonZoneTab(
              label: identityText(context, 'feedback_$kind'),
              selected: kind == _category,
              onTap: _busy
                  ? () {}
                  : () {
                      setState(() {
                        _category = kind;
                        _error = null;
                      });
                    },
            ),
        ],
      ),
      const SizedBox(height: MoxtonSpacing.regular),
      TextField(
        controller: _message,
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        maxLength: 4000,
        minLines: 5,
        maxLines: 12,
        enabled: !_busy,
        decoration: InputDecoration(
          labelText: identityText(context, 'feedbackMessage'),
          alignLabelWithHint: true,
          counterText: '',
        ),
      ),
      for (final file in _files)
        ListTile(
          title: Text(file.name),
          trailing: IconButton(
            onPressed: _busy
                ? null
                : () => setState(() {
                    _error = null;
                    _files.remove(file);
                  }),
            tooltip: identityText(context, 'cancel'),
            icon: const Icon(Icons.close),
          ),
        ),
      const SizedBox(height: MoxtonSpacing.regular),
      OutlinedButton.icon(
        onPressed: _busy || _files.length >= 5 ? null : _pick,
        icon: const Icon(Icons.attach_file),
        label: Text(identityText(context, 'addAttachment')),
      ),
      const SizedBox(height: MoxtonSpacing.regular),
      MoxtonButton(
        onPressed: _submit,
        loading: _busy,
        label: identityText(context, 'submitFeedback'),
        loadingLabel: _files.isNotEmpty && _uploaded < _files.length
            ? identityText(context, 'uploadingAttachment', {
                'current': _uploaded + 1,
                'total': _files.length,
              })
            : identityText(context, 'submitting'),
      ),
    ],
  );
}

class RanchVersionPage extends ConsumerStatefulWidget {
  const RanchVersionPage({this.initialVersion, super.key}) : _verified = false;
  const RanchVersionPage._checked(this.initialVersion) : _verified = true;
  final bool _verified;
  final Map<String, dynamic>? initialVersion;
  @override
  ConsumerState<RanchVersionPage> createState() => _RanchVersionPageState();
}

class _RanchVersionPageState extends ConsumerState<RanchVersionPage> {
  Map<String, dynamic>? _version;
  String? _installedVersion;
  MoxtonFailureNotice? _error;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    if (widget._verified) {
      _version = widget.initialVersion;
      Future.microtask(_loadInstalled);
    } else {
      Future.microtask(_load);
    }
  }

  Future<void> _loadInstalled() async {
    final installed = await readInstalledVersion();
    if (mounted) setState(() => _installedVersion = installed);
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final installed = await readInstalledVersion();
      final source =
          widget.initialVersion ??
          jsonDecode(
                (await ref
                        .read(cloudHttpClientProvider)
                        .publicRequest('GET', '/system/app-version'))
                    .body,
              )
              as Map<String, dynamic>;
      final checked = await checkedRanchVersion(source);
      if (mounted) {
        setState(() {
          _installedVersion = installed;
          _version = checked;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = identityFailure(context, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open() async {
    final field = defaultTargetPlatform == TargetPlatform.iOS
        ? 'ios_store_url'
        : 'android_download_url';
    final url = Uri.tryParse(_version?[field] as String? ?? '');
    try {
      if (url == null ||
          url.scheme != 'https' ||
          url.userInfo.isNotEmpty ||
          !await launchUrl(url, mode: LaunchMode.externalApplication)) {
        throw const RanchFailure(FailureKind.validation);
      }
    } catch (error) {
      if (mounted) setState(() => _error = identityFailure(context, error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final latest = _version?['latest_version'] as String?;
    final hasUpdate =
        latest != null &&
        (_installedVersion == null ||
            requiresRanchUpdate(
              installed: _installedVersion!,
              latest: latest,
              forceUpdate: true,
            ));
    return PopScope(
      canPop: _version?['force_update'] != true,
      child: IdentityScaffold(
        title: identityText(context, 'version'),
        busy: _busy,
        error: _error,
        children: [
          if (_version != null) ...[
            MoxtonFlatSection(
              children: [
                if (_installedVersion != null)
                  MoxtonFlatListRow(
                    title: identityText(context, 'currentAppVersion', {
                      'version': _installedVersion!,
                    }),
                  ),
                MoxtonFlatListRow(
                  title: identityText(context, 'latestVersion', {
                    'version': latest!,
                  }),
                  subtitle: _version!['force_update'] == true
                      ? identityText(context, 'forceUpdate')
                      : !hasUpdate
                      ? identityText(context, 'versionUpToDate')
                      : null,
                ),
              ],
            ),
            if (hasUpdate) ...[
              const SizedBox(height: MoxtonSpacing.section),
              FilledButton(
                onPressed: _open,
                child: Text(identityText(context, 'openUpdate')),
              ),
            ],
          ],
          if (_error != null)
            OutlinedButton(
              onPressed: _busy ? null : _load,
              child: Text(identityText(context, 'retry')),
            ),
        ],
      ),
    );
  }
}

/// 在线版本检查失败不遮挡离线工作；服务器强制升级时阻止继续使用旧版本。
class RanchVersionGuard extends ConsumerStatefulWidget {
  const RanchVersionGuard({required this.child, super.key});
  final Widget child;
  @override
  ConsumerState<RanchVersionGuard> createState() => _RanchVersionGuardState();
}

class _RanchVersionGuardState extends ConsumerState<RanchVersionGuard> {
  Map<String, dynamic>? _version;
  @override
  void initState() {
    super.initState();
    Future.microtask(_check);
  }

  Future<void> _check() async {
    try {
      final response = await ref
          .read(cloudHttpClientProvider)
          .publicRequest('GET', '/system/app-version');
      final version = await checkedRanchVersion(
        jsonDecode(response.body) as Map<String, dynamic>,
      );
      if (!mounted) return;
      setState(() => _version = version);
    } catch (_) {
      /* 版本服务不可达时继续使用授权缓存。 */
    }
  }

  @override
  Widget build(BuildContext context) => _version?['force_update'] == true
      ? RanchVersionPage._checked(_version)
      : widget.child;
}
