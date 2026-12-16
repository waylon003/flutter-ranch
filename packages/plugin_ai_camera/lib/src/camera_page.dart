import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';
import 'camera_album.dart';
import 'camera_board.dart';
import 'camera_cloud.dart';
import 'camera_video.dart';

enum _Source { device, cloud }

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
  // 仅指定序列号的验收机可使用独立模拟端口，真实设备沿用固件地址。
  static const _simSn = String.fromEnvironment('COUNTER_SIM_SN');
  static const _simHost = String.fromEnvironment('COUNTER_SIM_HOST');
  static const _simPort = int.fromEnvironment(
    'COUNTER_SIM_PORT',
    defaultValue: 8080,
  );
  bool get _simulated =>
      kDebugMode &&
      _simHost.isNotEmpty &&
      _simSn.isNotEmpty &&
      widget.device?.deviceSn == _simSn;
  final _host = TextEditingController(text: '10.42.0.1');
  CameraBoard? _board;
  CameraArchive? _archive;
  StreamSubscription<CameraJson>? _subscription;
  Timer? _again;
  CameraJson _status = {};
  String? _sdp, _error, _cloudNotice;
  bool _busy = false, _recording = false, _stale = false;
  double? _progress;
  _Source _source = _Source.cloud;
  bool _hasMore = false, _album = false, _editNetwork = false;
  int _revision = 0;
  CameraJson? _transfer;
  final _localIndex = <(int, int, int), CameraJson>{};
  (int, int, int) _key(CameraJson session, int id) =>
      (session['session_id'] as int, session['started_at_ms'] ?? 0, id);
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
    _editNetwork = d == null;
    if (d != null) {
      _archive = _create(d.deviceSn);
      Future.microtask(
        () => _run(() async {
          final ip = await _archive!.address();
          if (mounted) {
            _editNetwork = !_simulated && ip == null;
            _host.text = _simulated ? _simHost : ip ?? _host.text;
          }
          await _load(_Source.cloud);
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
          _transfer = null;
        });
      }
    }
  }

  Future<void> _connect() async {
    if (!_control) return;
    final host = _host.text.trim();
    final board = CameraBoard(
      host,
      port: _simulated && host == _simHost ? _simPort : 8080,
    );
    try {
      final info = await board.identify(expected: _archive?.sn);
      if (!_control) return;
      final sn = info['device_sn'] as String;
      final store = _archive ??= _create(sn);
      await store.remember(board.origin.host, _t('sheepCounter'));
      if (!_control) return;
      setState(() {
        _board = board;
        _editNetwork = false;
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
      await _load(_Source.cloud);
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
      if (!more) {
        _sessions = [];
        _hasMore = false;
        _cloudNotice = null;
        _revision++;
      }
    });
    final store = _archive;
    if (store == null) return;
    final local = await store.local();
    if (!_active) return;
    _localIndex.clear();
    for (final session in local) {
      for (final video in (session['videos'] as List).cast<CameraJson>()) {
        _localIndex[_key(session, video['id'])] = video;
      }
    }
    List<CameraJson> data;
    String? notice;
    if (source == _Source.device) {
      data = await _board?.sessions(offset: _sessions.length) ?? <CameraJson>[];
      if (_board?.collector == true) {
        for (final item in data) {
          item['total'] = null;
        }
      }
    } else {
      try {
        final remote = await store.history();
        data = CameraArchive.mergeCloudAndLocal(remote, local);
      } catch (e) {
        if (local.isEmpty) rethrow;
        data = CameraArchive.mergeCloudAndLocal(const [], local);
        notice = e is RanchFailure && e.code == 'CAMERA_UNCLAIMED'
            ? 'cameraUnclaimed'
            : 'cameraCloudOfflineNotice';
      }
    }
    if (mounted) {
      setState(() {
        _hasMore = source == _Source.device && data.length == 50;
        _cloudNotice = notice;
        _sessions = [..._sessions, ...data];
      });
      if (source == _Source.device && _board != null) {
        unawaited(_discover(_board!, data, _revision));
      }
    }
  }

  // 顺序查询板端分段信息，不占用录像控制。切换来源或刷新后丢弃旧结果。
  Future<void> _discover(
    CameraBoard board,
    List<CameraJson> sessions,
    int revision,
  ) async {
    for (final session in sessions) {
      if (!_control || board != _board || revision != _revision) return;
      try {
        final videos =
            session['video_kept_count'] == 0 || session['video_count'] == 0
            ? <CameraJson>[]
            : await board.videos(session['session_id']);
        if (!mounted || revision != _revision) return;
        setState(() => session['videos'] = videos);
      } catch (_) {
        if (!mounted || revision != _revision) return;
        setState(() => session['videoError'] = true);
      }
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

  bool _canSave(CameraJson s) =>
      (s['started_at_ms'] ?? 0) > 0 &&
      (s['ended_at_ms'] ?? 0) > 0 &&
      s['total'] != null;
  bool _canBackUp(CameraJson s) =>
      _canSave(s) || ((s['started_at_ms'] ?? 0) == 0 && s['total'] == null);

  Future<void> _openClip(CameraClip clip, ClipMedia media) async {
    if (!_active || _busy) return;
    final s = clip.session;
    final source = _source;
    final saved = _localIndex[_key(s, clip.id)];
    final backedUp = clip.backedUp || saved?['backed_up'] == true;
    final action = await Navigator.of(context, rootNavigator: true)
        .push<ClipAction>(
          MaterialPageRoute(
            builder: (_) => CameraClipPage(
              clip: clip,
              media: media,
              sn: _archive!.sn,
              actions: [
                if (_control &&
                    media.path == null &&
                    (source == _Source.device || backedUp))
                  ClipAction.download,
                if (_control &&
                    !backedUp &&
                    _canBackUp(s) &&
                    media.path != null)
                  ClipAction.backup,
                if (_control && source == _Source.device && _canSave(s))
                  ClipAction.keepCount,
                if (_control &&
                    source == _Source.device &&
                    ref.read(activeRanchRoleProvider)?.canManageDevices == true)
                  ClipAction.delete,
              ],
            ),
          ),
        );
    if (action == null || !_control || source != _source) return;
    await _run(() => _handleAction(action, s, clip.video));
  }

  Future<void> _handleAction(
    ClipAction action,
    CameraJson s, [
    CameraJson? video,
  ]) async {
    if (!_control) return;
    final source = _source;
    final store = _archive!;
    if (action == ClipAction.keepCount) {
      await store.saveSession(s);
      await _load(source);
      _message('cameraSaved');
      return;
    }
    if (action == ClipAction.backup) {
      await _upload(s);
      return;
    }
    final v = video!;
    if (action == ClipAction.delete) {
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
    setState(() => _transfer = v);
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
      await _load(source);
    }
  }

  Future<void> _upload(CameraJson session) async {
    final saved = (await _archive!.local())
        .where(
          (item) =>
              CameraArchive.sessionIdentity(item) ==
              CameraArchive.sessionIdentity(session),
        )
        .firstOrNull;
    final pendingVideos = ((saved?['videos'] ?? session['videos']) as List)
        .cast<CameraJson>()
        .where((v) => v['id'] is int && v['backed_up'] != true);
    final bytes = pendingVideos.fold<int>(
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
    setState(() => _transfer = session);
    await _archive!.upload(session);
    if (_active) await _load(_source);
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
  Widget _storage(({int total, int used}) disk) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _t('cameraStorage', {
            'used': (disk.used / 1e9).toStringAsFixed(1),
            'total': (disk.total / 1e9).toStringAsFixed(1),
          }),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: MoxtonSpacing.iconGap),
        LinearProgressIndicator(
          value: disk.used / disk.total,
          color: MoxtonColors.info,
        ),
      ],
    );
  }

  Widget _countOnly(CameraJson s) {
    final retry = s['videoError'] == true;
    final loading = !retry && s['videos'] == null;
    final stamp = s['started_at_ms'] ?? 0;
    final keep = _source == _Source.device && _canSave(s);
    final backup =
        _source == _Source.cloud && s['cloud_synced'] != true && _canBackUp(s);
    return MoxtonCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MoxtonSectionTitle(
            title: stamp > 0
                ? DateTime.fromMillisecondsSinceEpoch(
                    stamp,
                  ).toString().substring(11, 19)
                : _t('cameraClipNumber', {'number': s['session_id']}),
            subtitle: loading
                ? null
                : _t(retry ? 'cameraTransferError' : 'cameraNoVideos'),
            trailing: s['total'] == null
                ? null
                : MoxtonMeasurement('${s['total']}', unit: _t('cameraSheep')),
          ),
          if (loading) const LinearProgressIndicator(),
          if (_control && !loading)
            Wrap(
              children: [
                if (retry)
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () {
                            setState(() => s.remove('videoError'));
                            unawaited(_discover(_board!, [s], _revision));
                          },
                    child: Text(_t('refresh')),
                  ),
                if (keep || backup)
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => _run(
                            () => _handleAction(
                              keep ? ClipAction.keepCount : ClipAction.backup,
                              s,
                            ),
                          ),
                    child: Text(_t(keep ? 'cameraKeepCount' : 'cameraBackup')),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _tile(CameraClip clip) {
    final s = clip.session;
    final cloud = _source == _Source.cloud;
    final saved = _localIndex[_key(s, clip.id)];
    final cached =
        saved != null &&
        (clip.bytes == 0 || saved['byte_size'] == clip.bytes) &&
        (clip.video['sha256'] == null ||
            saved['sha256'] == clip.video['sha256']);
    final backedUp = clip.backedUp || saved?['backed_up'] == true;
    final canBackup =
        _control && !backedUp && _canBackUp(s) && (cloud || cached);
    final canDownload = _control && !cached && (!cloud || backedUp);
    final quick = canBackup ? ClipAction.backup : ClipAction.download;
    return CameraAlbumTile(
      key: ObjectKey(clip.video),
      clip: clip,
      cloud: cloud,
      enabled: !_busy && (cached || _control),
      busy: _transfer == clip.video || _transfer == s,
      progress: _progress,
      load: () => clip.media(
        _archive!,
        _source == _Source.device ? _board : null,
        saved,
      ),
      open: (media) => _openClip(clip, media),
      action: !canBackup && !canDownload
          ? null
          : IconButton(
              tooltip: _t(canBackup ? 'cameraBackupSession' : 'cameraDownload'),
              onPressed: _busy
                  ? null
                  : () => _run(() => _handleAction(quick, s, clip.video)),
              icon: Icon(
                canBackup
                    ? Icons.cloud_upload_outlined
                    : Icons.download_outlined,
              ),
            ),
    );
  }

  Widget _summary(List<CameraClip> clips) {
    final cloud = _source == _Source.cloud;
    final done = clips.where((clip) {
      if (cloud) return clip.backedUp;
      final saved = _localIndex[_key(clip.session, clip.id)];
      return saved != null &&
          (clip.bytes == 0 || saved['byte_size'] == clip.bytes) &&
          (clip.video['sha256'] == null ||
              saved['sha256'] == clip.video['sha256']);
    }).length;
    return MoxtonCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _t(cloud ? 'cameraBackupSummary' : 'cameraDownloadSummary'),
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
              Text('$done / ${clips.length}', style: MoxtonType.tooltip),
            ],
          ),
          const SizedBox(height: MoxtonSpacing.iconGap),
          LinearProgressIndicator(
            value: done / clips.length,
            color: MoxtonColors.success,
          ),
        ],
      ),
    );
  }

  List<Widget> _history(BuildContext context) {
    final rows = <Widget>[];
    final compact =
        MediaQuery.sizeOf(context).width < 360 ||
        MediaQuery.textScalerOf(context).scale(16) > 19;
    final columns = compact ? 1 : 2;
    final groups = <String, List<CameraClip>>{};
    final counts = <String, List<CameraJson>>{};
    for (final s in _sessions) {
      final stamp = s['started_at_ms'] ?? 0;
      final date = stamp > 0
          ? DateTime.fromMillisecondsSinceEpoch(
              stamp,
            ).toString().substring(0, 10)
          : _t('cameraUndated');
      final clips = groups.putIfAbsent(date, () => []);
      final videos = (s['videos'] as List?)?.cast<CameraJson>();
      if (videos == null || videos.isEmpty) {
        (counts[date] ??= []).add(s);
      } else {
        clips.addAll(videos.map((v) => CameraClip(s, v)));
      }
    }
    if (_album) {
      final clips = groups.values.expand((group) => group).toList();
      if (clips.isNotEmpty) {
        rows.add(_summary(clips));
        rows.add(const SizedBox(height: MoxtonSpacing.regular));
      }
    }
    for (final group in groups.entries) {
      final clips = group.value;
      rows.add(
        Padding(
          padding: const EdgeInsets.only(bottom: MoxtonSpacing.tight),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  group.key,
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
              if (clips.isNotEmpty)
                Text(
                  _t('cameraClips', {'number': clips.length}),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
        ),
      );
      for (var i = 0; i < clips.length; i += columns) {
        rows.add(
          Padding(
            padding: const EdgeInsets.only(bottom: MoxtonSpacing.tight),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: MoxtonSpacing.tight,
              children: [
                for (int j = 0; j < columns; j++)
                  Expanded(
                    child: i + j < clips.length
                        ? _tile(clips[i + j])
                        : const SizedBox.shrink(),
                  ),
              ],
            ),
          ),
        );
      }
      for (final session in counts[group.key] ?? <CameraJson>[]) {
        rows.add(
          Padding(
            padding: const EdgeInsets.only(bottom: MoxtonSpacing.tight),
            child: _countOnly(session),
          ),
        );
      }
    }
    return rows;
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
      canPop: !_recording && !_album,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        if (_album) {
          setState(() => _album = false);
          return;
        }
        if (_busy || !_recording) return;
        if (await _confirm(_t('cameraLeave'), _t('cameraStop'), danger: true) &&
            mounted) {
          await _run(_disconnect);
          if (context.mounted && !_recording) Navigator.pop(context);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_t(_album ? 'cameraHistory' : 'sheepCounter')),
          leading: _album
              ? BackButton(onPressed: () => setState(() => _album = false))
              : null,
          actions: [
            if (!_album && _archive != null)
              IconButton(
                tooltip: _t('cameraAlbum'),
                onPressed: _recording
                    ? null
                    : () => setState(() => _album = true),
                icon: const Icon(Icons.video_library_outlined),
              ),
            if (connected && !_album)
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
                  key: ValueKey(_album),
                  padding: MoxtonSpacing.pageInsets(context),
                  children: [
                    if (!_album) ...[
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
                              Row(
                                children: [
                                  const Icon(
                                    Icons.wifi_outlined,
                                    color: MoxtonColors.accentBright,
                                  ),
                                  const SizedBox(width: MoxtonSpacing.tight),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          _t('cameraHotspotTitle'),
                                          style: Theme.of(
                                            context,
                                          ).textTheme.titleSmall,
                                        ),
                                        Text(
                                          _host.text,
                                          style: Theme.of(
                                            context,
                                          ).textTheme.bodySmall,
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: _t('cameraIp'),
                                    onPressed: _busy
                                        ? null
                                        : () => setState(
                                            () => _editNetwork = !_editNetwork,
                                          ),
                                    icon: Icon(
                                      _editNetwork
                                          ? Icons.expand_less
                                          : Icons.settings_outlined,
                                    ),
                                  ),
                                ],
                              ),
                              if (_editNetwork) ...[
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
                                                ).invokeMethod<bool>(
                                                  'openWifi',
                                                );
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
                              ],
                              const SizedBox(height: MoxtonSpacing.iconGap),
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
                          borderRadius: BorderRadius.circular(
                            MoxtonRadius.card,
                          ),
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
                                    recording: _recording && !_stale,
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
                    ],
                    MoxtonSectionTitle(
                      title: _album ? _archive!.sn : _t('cameraHistory'),
                      trailing: IconButton(
                        onPressed: _busy
                            ? null
                            : () => _run(() => _load(_source)),
                        tooltip: _t('refresh'),
                        icon: const Icon(Icons.refresh),
                      ),
                    ),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<_Source>(
                        showSelectedIcon: false,
                        segments: [
                          for (final source in _Source.values)
                            ButtonSegment<_Source>(
                              value: source,
                              label: Text(
                                _t(switch (source) {
                                  _Source.device => 'counterDeviceHistory',
                                  _Source.cloud => 'cameraCloud',
                                }),
                              ),
                            ),
                        ],
                        selected: {_source},
                        onSelectionChanged: (selection) {
                          if (!_busy && selection.isNotEmpty) {
                            _run(() => _load(selection.first));
                          }
                        },
                      ),
                    ),
                    const SizedBox(height: MoxtonSpacing.tight),
                    if (_source == _Source.cloud && _cloudNotice != null) ...[
                      Text(
                        _t(_cloudNotice!),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: MoxtonColors.warning,
                        ),
                      ),
                      const SizedBox(height: MoxtonSpacing.tight),
                    ],
                    if (_source == _Source.device &&
                        connected &&
                        _board?.storage != null) ...[
                      _storage(_board!.storage!),
                      const SizedBox(height: MoxtonSpacing.tight),
                    ],
                    if (_sessions.isEmpty && !_busy && _error == null)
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
                    ..._history(context),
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
