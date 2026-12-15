import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';
import 'camera_board.dart';
import 'camera_cloud.dart';
import 'camera_video.dart';

enum _Source { local, device, cloud }

class CounterPage extends ConsumerStatefulWidget {
  const CounterPage({
    required this.scope,
    required this.database,
    this.device,
    super.key,
  });
  final RanchScope scope;
  final RanchDatabase database;
  final LocalDevice? device;
  @override
  ConsumerState<CounterPage> createState() => _CounterPageState();
}

class _CounterPageState extends ConsumerState<CounterPage> {
  final _host = TextEditingController(text: '10.42.0.1');
  CameraBoard? _board;
  CameraArchive? _archive;
  StreamSubscription<CameraJson>? _subscription;
  Timer? _again;
  CameraJson _status = {};
  String? _sdp, _error;
  bool _busy = false, _recording = false, _stale = false;
  double? _progress;
  _Source _source = _Source.local;
  bool _hasMore = false;
  List<CameraJson> _sessions = [];
  String _t(String key, [Map<String, Object> args = const {}]) =>
      RanchStrings.of(context).text(key, args);
  bool get _active =>
      mounted &&
      ref.read(activeRanchScopeProvider) == widget.scope &&
      !ref.read(ranchAccountsLeavingProvider).contains(widget.scope.userId);
  bool get _control =>
      _active &&
      ref.read(activeRanchRoleProvider)?.canImport == true &&
      widget.device?.status != 'inactive';
  CameraArchive _create(String sn) => CameraArchive(
    widget.database,
    () => ref.read(cloudHttpClientProvider),
    widget.scope,
    sn,
  );
  @override
  void initState() {
    super.initState();
    final d = widget.device;
    if (d != null) {
      _archive = _create(d.deviceSn);
      Future.microtask(
        () => _run(() async {
          final ip = await _archive!.address();
          if (mounted && ip != null) _host.text = ip;
          await _load(_Source.local);
        }),
      );
    }
  }

  void _message(String key) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_t(key))));
    }
  }

  Future<void> _run(Future<void> Function() task) async {
    if (!mounted || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await task();
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = switch (e) {
            RanchFailure(code: 'CAMERA_UNCLAIMED') => 'cameraUnclaimed',
            RanchFailure(code: 'CAMERA_IDENTITY') => 'cameraIdentity',
            RanchFailure(kind: FailureKind.forbidden) => 'permissionDenied',
            RanchFailure(kind: FailureKind.conflict) => 'cameraConflict',
            FormatException() => 'cameraInvalid',
            _ =>
              _board == null && _source != _Source.cloud
                  ? 'cameraFailed'
                  : 'cameraTransferError',
          },
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
        });
      }
    }
  }

  Future<void> _connect() async {
    if (!_control) return;
    final board = CameraBoard(_host.text.trim());
    try {
      final info = await board.identify(expected: _archive?.sn);
      if (!_control) return;
      final sn = info['device_sn'] as String;
      final store = _archive ??= _create(sn);
      await store.remember(board.origin.host, _t('sheepCounter'));
      if (!_control) return;
      setState(() {
        _board = board;
        _stale = false;
        _source = _Source.device;
        _sessions = [];
      });
      final state = info['status'];
      if (state is CameraJson) {
        _status = state['data'] is CameraJson ? state['data'] : state;
        _recording =
            _status['counter_running'] == true || _status['recording'] == true;
      }
      if (!board.collector) _listen(board);
      await _preview();
      await _load(_Source.device);
    } finally {
      if (board != _board) board.close();
    }
  }

  void _listen(CameraBoard board) {
    if (!mounted || board != _board || !_control) return;
    _subscription = board.events().listen(
      (event) {
        if (_control && _board == board) {
          setState(() {
            _status = event;
            _stale = false;
            if (event['counter_running'] is bool) {
              _recording = event['counter_running'];
            }
          });
        }
      },
      onError: (Object error) {},
      onDone: () {
        if (mounted && board == _board) {
          setState(() {
            _status = {};
            _stale = true;
          });
          _again = Timer(const Duration(seconds: 2), () => _listen(board));
        }
      },
    );
  }

  Future<void> _retryPreview() async {
    setState(() => _sdp = null);
    await _preview();
  }

  Future<void> _preview() async {
    if (!_control || _board == null) return;
    try {
      final sdp = await _board!.preview();
      if (_control) setState(() => _sdp = sdp);
    } catch (_) {
      if (mounted) setState(() => _error = 'cameraRetryVideo');
    }
  }

  Future<void> _record() async {
    if (!_control || _board == null) return;
    final next = !_recording;
    await _board!.record(next);
    if (!mounted) return;
    setState(() => _recording = next);
    if (!_recording) await _load(_Source.device);
  }

  Future<void> _disconnect() async {
    final board = _board;
    if (board == null) return;
    if (_recording) {
      await board.record(false);
      if (!mounted) return;
      setState(() => _recording = false);
    }
    _again?.cancel();
    await _subscription?.cancel();
    if (!mounted) return;
    setState(() {
      _board = null;
      _status = {};
      _sdp = null;
    });
    try {
      await board.stopPreview();
    } finally {
      board.close();
      await _load(_Source.local);
    }
  }

  @override
  void dispose() {
    _again?.cancel();
    _subscription?.cancel();
    _archive?.close();
    final board = _board;
    if (board != null) {
      unawaited(
        board.stopPreview().catchError((_) {}).whenComplete(board.close),
      );
    }
    _host.dispose();
    super.dispose();
  }

  Future<void> _load(_Source source, {bool more = false}) async {
    if (!mounted) return;
    setState(() {
      _source = source;
      if (!more) _sessions = [];
    });
    final store = _archive;
    if (store == null) return;
    final data = switch (source) {
      _Source.local => await store.local(),
      _Source.device =>
        await _board?.sessions(offset: _sessions.length) ?? <CameraJson>[],
      _Source.cloud => await store.history(),
    };
    if (source == _Source.device && _board?.collector == true) {
      for (final item in data) {
        item['total'] = null;
      }
    }
    if (mounted) {
      setState(() {
        _hasMore = source == _Source.device && data.length == 50;
        _sessions = [..._sessions, ...data];
      });
    }
  }

  Future<bool> _confirm(
    String title,
    String action, {
    bool danger = false,
  }) async {
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(title),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(_t('cancel')),
              ),
              FilledButton(
                style: danger
                    ? FilledButton.styleFrom(
                        backgroundColor: MoxtonColors.error,
                      )
                    : null,
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(action),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _showVideos(CameraJson s) async {
    final source = _source;
    final videos = source == _Source.device
        ? await _board!.videos(s['session_id'])
        : (s['videos'] as List).cast<CameraJson>();
    if (!mounted) return;
    if (videos.isEmpty) {
      _message('cameraNoVideos');
      return;
    }
    final choice = await showModalBottomSheet<(CameraJson, bool)>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          padding: MoxtonSpacing.pageSides,
          children: [
            MoxtonSectionTitle(title: _t('cameraVideos')),
            for (final v in videos)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  source == _Source.local
                      ? Icons.play_circle_outline
                      : Icons.download_outlined,
                ),
                title: Text(
                  _t(
                    source == _Source.local
                        ? 'cameraPlayItem'
                        : 'cameraDownloadItem',
                    {'id': v['source_video_id'] ?? v['id']},
                  ),
                ),
                subtitle: s['total'] == null
                    ? null
                    : Text(
                        _t('cameraVideoInfo', {
                          'count': v['count_total'] ?? '—',
                          'seconds': ((v['duration_ms'] ?? 0) / 1000).round(),
                        }),
                      ),
                onTap: () => Navigator.pop(ctx, (v, false)),
                trailing:
                    source == _Source.device &&
                        ref.read(activeRanchRoleProvider)?.canManageDevices ==
                            true
                    ? IconButton(
                        tooltip: _t('cameraDelete'),
                        icon: const Icon(
                          Icons.delete_outline,
                          color: MoxtonColors.error,
                        ),
                        onPressed: () => Navigator.pop(ctx, (v, true)),
                      )
                    : null,
              ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    final (v, remove) = choice;
    final store = _archive!;
    if (remove) {
      if (!await _confirm(
        _t('cameraDeleteConfirm'),
        _t('cameraDelete'),
        danger: true,
      )) {
        return;
      }
      if (!_control ||
          ref.read(activeRanchRoleProvider)?.canManageDevices != true) {
        return;
      }
      await _board!.deleteVideo(v['id']);
      await _load(_Source.device);
      return;
    }
    if (source == _Source.local) {
      final f = await store.file(s, v['id']);
      if (!await f.exists()) throw const FormatException();
      if (_active && mounted) {
        await Navigator.of(context, rootNavigator: true).push(
          MaterialPageRoute<void>(
            builder: (ctx) => Scaffold(
              appBar: AppBar(title: Text(_t('cameraPlay'))),
              body: SafeArea(
                child: Center(
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: CameraVideo(path: f.path),
                  ),
                ),
              ),
            ),
          ),
        );
      }
      return;
    }
    if (!_control) return;
    if (source == _Source.device) {
      await store.download(_board!, s, v, (p) {
        if (mounted) setState(() => _progress = p);
      });
    } else {
      if (!await _confirm(
            _t('cameraDataUse', {
              'mb': (v['byte_size'] / 1048576).toStringAsFixed(1),
            }),
            _t('cameraDownload'),
          ) ||
          !_control) {
        return;
      }
      await store.fromCloud(s, v);
    }
    if (mounted) {
      _message('cameraSaved');
      await _load(_Source.local);
    }
  }

  Future<void> _upload(CameraJson session) async {
    final bytes = (session['videos'] as List).fold<int>(
      0,
      (n, v) => n + (v['byte_size'] as int),
    );
    if (bytes > 0 &&
        !await _confirm(
          _t('cameraDataUse', {'mb': (bytes / 1048576).toStringAsFixed(1)}),
          _t('cameraBackup'),
        )) {
      return;
    }
    if (!_control) return;
    await _archive!.upload(session);
    _message('cameraUploaded');
  }

  Widget _reading(String label, Object? n, [String? unit]) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(_t(label), style: Theme.of(context).textTheme.bodySmall),
      const SizedBox(height: MoxtonSpacing.inline),
      MoxtonMeasurement(
        n == null ? _t('deviceUnknownValue') : '$n',
        unit: n == null ? null : unit,
      ),
    ],
  );
  Widget _session(CameraJson s) {
    final stamp = s['started_at_ms'] as int? ?? 0;
    final ended = (s['ended_at_ms'] as int? ?? 0) > 0;
    final recordingOnly = stamp == 0 && s['total'] == null;
    final source = _source;
    return MoxtonCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MoxtonSectionTitle(
            title: _t(recordingOnly ? 'cameraClipNumber' : 'cameraSession', {
              'number': s['session_id'],
            }),
            subtitle: stamp > 0
                ? DateTime.fromMillisecondsSinceEpoch(
                    stamp,
                  ).toString().split('.').first
                : null,
            trailing: recordingOnly
                ? null
                : MoxtonMeasurement(
                    '${s['total'] ?? '—'}',
                    unit: _t('cameraSheep'),
                  ),
          ),
          const SizedBox(height: MoxtonSpacing.tight),
          Wrap(
            spacing: MoxtonSpacing.iconGap,
            children: [
              if (source == _Source.local || _control)
                TextButton.icon(
                  onPressed: _busy ? null : () => _run(() => _showVideos(s)),
                  icon: const Icon(Icons.video_library_outlined),
                  label: Text(_t('cameraVideos')),
                ),
              if (source == _Source.device &&
                  ended &&
                  stamp > 0 &&
                  s['total'] != null)
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                          await _archive!.saveSession(s);
                          await _load(_Source.local);
                          _message('cameraSaved');
                        }),
                  child: Text(_t('cameraKeepCount')),
                ),
              if (source == _Source.local &&
                  _control &&
                  ((ended && stamp > 0 && s['total'] != null) || recordingOnly))
                OutlinedButton(
                  onPressed: _busy ? null : () => _run(() => _upload(s)),
                  child: Text(_t('cameraBackup')),
                ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(activeRanchRoleProvider);
    final connected = _board != null && _control;
    if (ref.watch(activeRanchScopeProvider) case final current?
        when current != widget.scope) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(child: Text(_t('permissionDenied'))),
      );
    }
    return PopScope(
      canPop: !_recording,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop || _busy || !_recording) return;
        if (await _confirm(_t('cameraLeave'), _t('cameraStop'), danger: true) &&
            mounted) {
          await _run(_disconnect);
          if (context.mounted && !_recording) Navigator.pop(context);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_t('sheepCounter')),
          actions: [
            if (connected)
              IconButton(
                tooltip: _t('cameraDisconnect'),
                onPressed: _busy || _recording ? null : () => _run(_disconnect),
                icon: const Icon(Icons.link_off),
              ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              if (_busy) LinearProgressIndicator(value: _progress),
              if (_error != null)
                Padding(
                  padding: MoxtonSpacing.pageSides,
                  child: Text(
                    _t(_error!),
                    style: Theme.of(
                      context,
                    ).textTheme.bodyMedium?.copyWith(color: MoxtonColors.error),
                  ),
                ),
              Expanded(
                child: ListView(
                  padding: MoxtonSpacing.pageInsets(context),
                  children: [
                    MoxtonSectionTitle(
                      title: _t('counterPreview'),
                      subtitle: _archive?.sn,
                      trailing: MoxtonStatusBadge(
                        label: _t(
                          connected
                              ? (_stale
                                    ? 'uiConnectionInterrupted07f817'
                                    : 'homeConnected')
                              : 'homeDisconnected',
                        ),
                        color: connected
                            ? (_stale
                                  ? MoxtonColors.warning
                                  : MoxtonColors.success)
                            : MoxtonColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: MoxtonSpacing.tight),
                    if (!connected && _control)
                      MoxtonCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(_t('cameraGuide')),
                            const SizedBox(height: MoxtonSpacing.tight),
                            if (Platform.isAndroid)
                              OutlinedButton.icon(
                                icon: const Icon(Icons.wifi),
                                label: Text(_t('cameraWifi')),
                                onPressed: _busy
                                    ? null
                                    : () => _run(() async {
                                        final opened =
                                            await const MethodChannel(
                                              'moxton.ranch/network_settings',
                                            ).invokeMethod<bool>('openWifi');
                                        if (opened != true) {
                                          throw const RanchFailure(
                                            FailureKind.network,
                                          );
                                        }
                                      }),
                              ),
                            const SizedBox(height: MoxtonSpacing.tight),
                            TextField(
                              controller: _host,
                              enabled: !_busy,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              decoration: InputDecoration(
                                labelText: _t('cameraIp'),
                              ),
                            ),
                            const SizedBox(height: MoxtonSpacing.tight),
                            FilledButton.icon(
                              icon: const Icon(Icons.link),
                              onPressed: _busy ? null : () => _run(_connect),
                              label: Text(_t('cameraConnect')),
                            ),
                          ],
                        ),
                      ),
                    if (connected) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(MoxtonRadius.card),
                        child: AspectRatio(
                          aspectRatio: 16 / 9,
                          child: _sdp == null
                              ? Center(
                                  child: _busy
                                      ? const CircularProgressIndicator()
                                      : OutlinedButton(
                                          onPressed: () => _run(_preview),
                                          child: Text(_t('cameraRetryVideo')),
                                        ),
                                )
                              : CameraVideo(
                                  sdp: _sdp,
                                  onRetry: () => _run(_retryPreview),
                                ),
                        ),
                      ),
                      const SizedBox(height: MoxtonSpacing.tight),
                      MoxtonCard(
                        child: Wrap(
                          spacing: MoxtonSpacing.section,
                          runSpacing: MoxtonSpacing.tight,
                          children: [
                            _reading(
                              'homeCount',
                              _status['counter_total'] ??
                                  _status['total_count'] ??
                                  _status['total'],
                              _t('cameraSheep'),
                            ),
                            _reading(
                              'counterBattery',
                              _status['battery_percent'],
                              _t('metricPercent'),
                            ),
                            _reading(
                              'counterTemp',
                              _status['temperature'],
                              _t('cameraDegrees'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: MoxtonSpacing.tight),
                      FilledButton.icon(
                        onPressed: _busy || !_control
                            ? null
                            : () => _run(_record),
                        style: _recording
                            ? FilledButton.styleFrom(
                                backgroundColor: MoxtonColors.error,
                              )
                            : null,
                        icon: Icon(
                          _recording
                              ? Icons.stop_circle_outlined
                              : Icons.fiber_manual_record,
                        ),
                        label: Text(
                          _t(_recording ? 'cameraStop' : 'cameraStart'),
                        ),
                      ),
                    ],
                    const SizedBox(height: MoxtonSpacing.section),
                    MoxtonSectionTitle(
                      title: _t('cameraHistory'),
                      trailing: IconButton(
                        onPressed: _busy
                            ? null
                            : () => _run(() => _load(_source)),
                        tooltip: _t('refresh'),
                        icon: const Icon(Icons.refresh),
                      ),
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        spacing: MoxtonSpacing.iconGap,
                        children: [
                          for (final source in _Source.values)
                            MoxtonZoneTab(
                              label: _t(switch (source) {
                                _Source.local => 'counterLocalHistory',
                                _Source.device => 'counterDeviceHistory',
                                _Source.cloud => 'cameraCloud',
                              }),
                              selected: _source == source,
                              onTap: () {
                                if (!_busy) _run(() => _load(source));
                              },
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: MoxtonSpacing.tight),
                    if (_sessions.isEmpty && !_busy)
                      RanchEmptyState(
                        title: _t(
                          _source == _Source.device && !connected
                              ? 'counterDeviceOffline'
                              : _source == _Source.cloud && _archive == null
                              ? 'cameraUnclaimed'
                              : 'homeCountEmpty',
                        ),
                        icon: Icons.history,
                      ),
                    for (final s in _sessions) ...[
                      _session(s),
                      const SizedBox(height: MoxtonSpacing.regular),
                    ],
                    if (_source == _Source.device &&
                        _board?.collector != true &&
                        _sessions.isNotEmpty &&
                        _hasMore)
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => _run(() => _load(_source, more: true)),
                        child: Text(_t('cameraMore')),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
