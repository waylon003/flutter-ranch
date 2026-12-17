import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'camera_board.dart';
import 'camera_cloud.dart';
import 'camera_video.dart';

enum ClipAction { download, backup, keepCount, delete }

/// 云端 ID 为 UUID，查找本机副本时始终用板端原始视频号。
class CameraClip {
  const CameraClip(this.session, this.video);
  final CameraJson session, video;
  int get id => (video['source_video_id'] ?? video['id']) as int;
  int get bytes => video['byte_size'] ?? video['file_size_bytes'] ?? 0;
  int get duration => video['duration_ms'] ?? 0;
  bool get backedUp =>
      video['backed_up'] == true || video['source_video_id'] != null;
  int? get count => session['total'] == null ? null : video['count_total'];
  String get timestamp {
    final stamp = (video['started_at_ms'] ?? 0) > 0
        ? video['started_at_ms']
        : session['started_at_ms'];
    return stamp == null || stamp <= 0
        ? ''
        : DateTime.fromMillisecondsSinceEpoch(
            stamp,
          ).toString().split('.').first;
  }

  Future<ClipMedia> media(
    CameraArchive store,
    CameraBoard? board,
    CameraJson? saved,
  ) async {
    String? path;
    Uint8List? cover;
    if (saved != null &&
        (video['sha256'] == null || saved['sha256'] == video['sha256']) &&
        (bytes <= 0 || saved['byte_size'] == bytes)) {
      final f = await store.file(session, id);
      if (await f.exists() && await f.length() == saved['byte_size']) {
        path = f.path;
        if (Platform.isAndroid) {
          try {
            cover = await const MethodChannel(
              'moxton.counter/covers',
            ).invokeMethod<Uint8List>('frame', path);
          } on PlatformException {
            // 缺少封面不影响本地回放。
          }
        }
      }
    }
    if (cover == null && board != null) {
      try {
        cover = await board.cover(video);
      } catch (_) {
        // 部分固件不提供封面，仍可手动下载。
      }
    }
    return ClipMedia(path: path, cover: cover);
  }
}

class ClipMedia {
  const ClipMedia({this.path, this.cover});
  final String? path;
  final Uint8List? cover;
}

class _Cover extends StatelessWidget {
  const _Cover({required this.clip, required this.media, this.pending = false});
  final CameraClip clip;
  final ClipMedia media;
  final bool pending;

  @override
  Widget build(BuildContext context) {
    final image = media.cover;
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: ColoredBox(
        color: MoxtonColors.surfaceRaised,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (image != null)
              Image.memory(
                image,
                cacheWidth: 480,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            Center(
              child: pending
                  ? const MoxtonSpinner(size: 28)
                  : MoxtonCard(
                      backgroundColor: MoxtonColors.overlay,
                      borderRadius: MoxtonRadius.pill,
                      padding: const EdgeInsets.all(MoxtonSpacing.iconGap),
                      child: Icon(
                        media.path != null
                            ? Icons.play_arrow_rounded
                            : Icons.video_file_outlined,
                        color: MoxtonColors.textPrimary,
                        size: MoxtonIconSize.prominent,
                      ),
                    ),
            ),
            if (clip.duration > 0)
              Positioned(
                bottom: MoxtonSpacing.inline,
                right: MoxtonSpacing.inline,
                child: MoxtonCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: MoxtonSpacing.inline,
                  ),
                  backgroundColor: MoxtonColors.overlay,
                  borderRadius: MoxtonRadius.label,
                  child: Text(
                    cameraClock(clip.duration),
                    style: MoxtonType.tooltip,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class CameraAlbumTile extends StatefulWidget {
  const CameraAlbumTile({
    required this.clip,
    required this.load,
    required this.open,
    required this.action,
    required this.enabled,
    required this.cloud,
    required this.busy,
    this.progress,
    super.key,
  });
  final CameraClip clip;
  final Future<ClipMedia> Function() load;
  final ValueChanged<ClipMedia> open;
  final Widget? action;
  final bool enabled, cloud, busy;
  final double? progress;

  @override
  State<CameraAlbumTile> createState() => _CameraAlbumTileState();
}

class _CameraAlbumTileState extends State<CameraAlbumTile> {
  // 状态上报每秒刷新，封面只在列表项换片时重新读取。
  late final Future<ClipMedia> _media = widget.load();

  @override
  Widget build(BuildContext context) {
    final clip = widget.clip;
    final s = RanchStrings.of(context);
    final theme = Theme.of(context).textTheme;
    final time = clip.timestamp;
    return FutureBuilder<ClipMedia>(
      future: _media,
      builder: (context, snapshot) {
        final media = snapshot.data ?? const ClipMedia();
        final pending = snapshot.connectionState != ConnectionState.done;
        final missing = widget.cloud && !clip.backedUp && media.path == null;
        final pendingBackup =
            widget.cloud && !clip.backedUp && media.path != null;
        final label = pending
            ? 'cameraVideos'
            : missing
            ? 'cameraMissing'
            : pendingBackup
            ? 'cameraPendingBackup'
            : widget.cloud && clip.backedUp
            ? (media.path != null ? 'cameraBackedUp' : 'cameraCloudOnly')
            : media.path != null
            ? 'cameraOnPhone'
            : 'cameraRemote';
        final statusColor = missing
            ? MoxtonColors.warning
            : pendingBackup
            ? MoxtonColors.accentBright
            : media.path != null
            ? MoxtonColors.success
            : MoxtonColors.textSecondary;
        return MoxtonCard(
          padding: EdgeInsets.zero,
          onTap: widget.enabled && !pending ? () => widget.open(media) : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MoxtonTopProgressBar(
                visible: widget.busy,
                value: widget.progress,
                child: _Cover(clip: clip, media: media, pending: pending),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  MoxtonSpacing.tight,
                  MoxtonSpacing.iconGap,
                  MoxtonSpacing.tight,
                  0,
                ),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: MoxtonSpacing.inline,
                  children: [
                    Text(
                      time.isEmpty
                          ? s.text('cameraClipNumber', {'number': clip.id})
                          : time.substring(11),
                      style: theme.labelLarge,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (clip.count case final count?)
                      MoxtonMeasurement('$count', unit: s.text('cameraSheep')),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: MoxtonSpacing.tight),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: kMinInteractiveDimension,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          s.text(label),
                          style: theme.bodySmall?.copyWith(color: statusColor),
                        ),
                      ),
                      if (!missing &&
                          !(widget.cloud &&
                              clip.backedUp &&
                              media.path != null))
                        ?widget.action,
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class CameraClipPage extends StatefulWidget {
  const CameraClipPage({
    required this.clip,
    required this.media,
    required this.actions,
    required this.sn,
    super.key,
  });
  final CameraClip clip;
  final ClipMedia media;
  final List<ClipAction> actions;
  final String sn;

  @override
  State<CameraClipPage> createState() => _CameraClipPageState();
}

class _CameraClipPageState extends State<CameraClipPage> {
  bool _expanded = false;

  @visibleForTesting
  void setExpandedForTest(bool value) => _setExpanded(value);

  void _setExpanded(bool value) {
    if (_expanded == value) return;
    setState(() => _expanded = value);
    if (value) {
      unawaited(
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]),
      );
      unawaited(
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
      );
    } else {
      unawaited(
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.portraitUp,
        ]),
      );
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
  }

  @override
  void dispose() {
    unawaited(
      SystemChrome.setPreferredOrientations(
        _expanded ? const [DeviceOrientation.portraitUp] : const [],
      ),
    );
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = RanchStrings.of(context);
    final clip = widget.clip;
    final session = clip.session;
    final path = widget.media.path;
    final total = session['total'];
    final theme = Theme.of(context).textTheme;
    return PopScope(
      canPop: !_expanded,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _expanded) _setExpanded(false);
      },
      child: Scaffold(
        backgroundColor: _expanded ? MoxtonColors.canvas : null,
        appBar: _expanded ? null : AppBar(title: Text(s.text('cameraDetail'))),
        body: SafeArea(
          top: !_expanded,
          bottom: !_expanded,
          left: !_expanded,
          right: !_expanded,
          child: LayoutBuilder(
            builder: (context, size) {
              final padding = _expanded ? 0.0 : MoxtonSpacing.page;
              return SingleChildScrollView(
                physics: _expanded
                    ? const NeverScrollableScrollPhysics()
                    : null,
                padding: EdgeInsets.symmetric(horizontal: padding),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: _expanded
                          ? size.maxHeight
                          : (size.maxWidth - padding * 2) * 9 / 16,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(
                          _expanded ? 0 : MoxtonRadius.card,
                        ),
                        child: path == null
                            ? _Cover(clip: clip, media: widget.media)
                            : CameraVideo(
                                path: path,
                                expanded: _expanded,
                                onExpand: () => _setExpanded(!_expanded),
                              ),
                      ),
                    ),
                    if (!_expanded) ...[
                      const SizedBox(height: MoxtonSpacing.regular),
                      MoxtonCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              clip.timestamp.isEmpty
                                  ? widget.sn
                                  : clip.timestamp,
                              style: theme.titleMedium,
                            ),
                            const SizedBox(height: MoxtonSpacing.inline),
                            Text(
                              s.text('cameraSession', {
                                'number': session['session_id'],
                              }),
                              style: theme.bodySmall,
                            ),
                            const SizedBox(height: MoxtonSpacing.tight),
                            const Divider(),
                            const SizedBox(height: MoxtonSpacing.tight),
                            if (total != null)
                              Wrap(
                                spacing: MoxtonSpacing.section,
                                runSpacing: MoxtonSpacing.tight,
                                children: [
                                  if (clip.count case final count?)
                                    _stat(
                                      s.text('cameraClipTotal'),
                                      count,
                                      s.text('cameraSheep'),
                                    ),
                                  _stat(
                                    s.text('cameraSessionTotal'),
                                    total,
                                    s.text('cameraSheep'),
                                  ),
                                ],
                              ),
                            const SizedBox(height: MoxtonSpacing.tight),
                            Text(
                              clip.video['file_name'] ??
                                  s.text('cameraClipNumber', {
                                    'number': clip.id,
                                  }),
                              style: theme.labelLarge,
                            ),
                            Text(
                              [
                                if (clip.timestamp.isNotEmpty) widget.sn,
                                if (clip.duration > 0)
                                  cameraClock(clip.duration),
                                if (clip.bytes > 0)
                                  s.text('cameraSize', {
                                    'mb': (clip.bytes / 1048576)
                                        .toStringAsFixed(2),
                                  }),
                              ].join(' · '),
                              style: theme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: MoxtonSpacing.tight),
                      if (path == null &&
                          !widget.actions.contains(ClipAction.download))
                        Text(s.text('cameraMissing')),
                      for (final action in widget.actions) ...[
                        _action(action, s),
                        const SizedBox(height: MoxtonSpacing.iconGap),
                      ],
                    ],
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _stat(String label, int n, String unit) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label),
      MoxtonMeasurement('$n', unit: unit, primary: true),
    ],
  );

  Widget _action(ClipAction action, RanchStrings s) {
    void select() => Navigator.pop(context, action);
    return switch (action) {
      ClipAction.download => FilledButton.icon(
        onPressed: select,
        icon: const Icon(Icons.download_outlined),
        label: Text(s.text('cameraDownload')),
      ),
      ClipAction.backup => OutlinedButton.icon(
        onPressed: select,
        icon: const Icon(Icons.cloud_upload_outlined),
        label: Text(s.text('cameraBackupSession')),
      ),
      ClipAction.keepCount => OutlinedButton(
        onPressed: select,
        child: Text(s.text('cameraKeepCount')),
      ),
      ClipAction.delete => TextButton.icon(
        onPressed: select,
        style: TextButton.styleFrom(foregroundColor: MoxtonColors.error),
        icon: const Icon(Icons.delete_outline),
        label: Text(s.text('cameraDelete')),
      ),
    };
  }
}
