import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ranch_ui/ranch_ui.dart';

String cameraClock(int milliseconds) {
  final d = Duration(milliseconds: milliseconds);
  String two(int n) => n.toString().padLeft(2, '0');
  final minutes = two(d.inMinutes.remainder(60));
  final seconds = two(d.inSeconds.remainder(60));
  return d.inHours == 0
      ? '$minutes:$seconds'
      : '${two(d.inHours)}:$minutes:$seconds';
}

class CameraVideo extends StatefulWidget {
  const CameraVideo({
    this.sdp,
    this.path,
    this.onRetry,
    this.recording = false,
    this.expanded = false,
    this.onExpand,
    this.liveHud,
    super.key,
  }) : assert((sdp == null) != (path == null));
  final String? sdp, path;
  final bool recording;
  final bool expanded;
  final VoidCallback? onExpand;
  final VoidCallback? onRetry;
  final Widget? liveHud;
  @override
  State<CameraVideo> createState() => _CameraVideoState();
}

class _CameraVideoState extends State<CameraVideo> {
  MethodChannel? channel;
  Timer? timeout, ticker;
  bool loading = true, failed = false, paused = false, ended = false;
  int position = 0, duration = 0;
  double? seeking;
  int generation = 0;
  void update(bool error) {
    if (!mounted) return;
    timeout?.cancel();
    setState(() {
      loading = false;
      failed = error;
    });
  }

  Future<void> start(int id) async {
    final c = channel = MethodChannel('moxton.counter/player/$id');
    c.setMethodCallHandler((call) async {
      if (!mounted || channel != c) return;
      if (call.arguments == 'ended' && widget.sdp != null) {
        update(true);
        return;
      }
      if (call.arguments == 'ended') {
        ticker?.cancel();
        ended = true;
        position = duration;
      }
      update(call.arguments == 'error');
    });
    timeout = Timer(const Duration(seconds: 12), () => update(true));
    try {
      await c.invokeMethod<void>('start');
      if (mounted && channel == c && widget.path != null) {
        ticker?.cancel();
        ticker = Timer.periodic(
          const Duration(milliseconds: 400),
          (_) => _sync(c),
        );
      }
    } catch (_) {
      if (channel == c) update(true);
    }
  }

  Future<void> _sync(MethodChannel c) async {
    if (failed || ended || paused || seeking != null) return;
    try {
      final times = await c.invokeListMethod<int>('position');
      if (mounted &&
          c == channel &&
          !ended &&
          seeking == null &&
          times != null) {
        setState(() {
          position = times.first;
          duration = times.last;
        });
      }
    } catch (_) {
      if (c == channel) update(true);
    }
  }

  void _restart() {
    ticker?.cancel();
    channel?.setMethodCallHandler(null);
    channel = null;
    setState(() {
      generation++;
      failed = paused = ended = false;
      loading = true;
      seeking = null;
      position = 0;
    });
  }

  Future<void> _command(String name, [int? value]) async {
    final c = channel;
    try {
      await c?.invokeMethod<void>(name, value);
      if (!mounted || c != channel) return;
      setState(() {
        if (value == null) {
          paused = name == 'pause';
        } else {
          position = value;
          seeking = null;
        }
      });
    } catch (_) {
      if (c == channel) update(true);
    }
  }

  @override
  void dispose() {
    timeout?.cancel();
    ticker?.cancel();
    channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = RanchStrings.of(context);
    if (!Platform.isAndroid) {
      return Center(child: Text(s.text('cameraPlatform')));
    }
    return ColoredBox(
      color: MoxtonColors.canvas,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: AndroidView(
                key: ValueKey(generation),
                viewType: 'moxton.counter/video',
                creationParams: {'sdp': widget.sdp, 'path': widget.path},
                creationParamsCodec: const StandardMessageCodec(),
                onPlatformViewCreated: start,
              ),
            ),
          ),
          if (loading) const Center(child: CircularProgressIndicator()),
          if (!failed && !loading && widget.sdp != null)
            CameraViewfinder(
              recording: widget.recording,
              expanded: widget.expanded,
              onExpand: widget.onExpand,
            ),
          if (widget.expanded && widget.sdp != null && widget.liveHud != null)
            Positioned(
              top: 0,
              left: 64,
              right: 0,
              child: SafeArea(
                bottom: false,
                left: false,
                minimum: const EdgeInsets.all(MoxtonSpacing.iconGap),
                child: widget.liveHud!,
              ),
            ),
          if (failed)
            Center(
              child: FilledButton.tonalIcon(
                onPressed: widget.onRetry ?? _restart,
                icon: const Icon(Icons.refresh),
                label: Text(s.text('cameraRetryVideo')),
              ),
            ),
          if (widget.expanded && widget.onExpand != null)
            Positioned(
              top: 0,
              left: 0,
              child: SafeArea(
                bottom: false,
                right: false,
                minimum: const EdgeInsets.all(MoxtonSpacing.iconGap),
                child: MoxtonMapControl(
                  child: IconButton(
                    tooltip: s.text('cameraCollapse'),
                    icon: const Icon(Icons.arrow_back),
                    onPressed: widget.onExpand,
                  ),
                ),
              ),
            ),
          if (!failed && !loading && widget.path != null)
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: ColoredBox(
                color: MoxtonColors.overlay,
                child: SafeArea(
                  top: false,
                  left: widget.expanded,
                  right: widget.expanded,
                  bottom: widget.expanded,
                  child: SizedBox(
                    height: kMinInteractiveDimension,
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: s.text(
                            ended
                                ? 'cameraReplay'
                                : paused
                                ? 'cameraPlay'
                                : 'cameraPause',
                          ),
                          icon: Icon(
                            ended
                                ? Icons.replay
                                : paused
                                ? Icons.play_arrow
                                : Icons.pause,
                          ),
                          onPressed: ended
                              ? _restart
                              : () => _command(paused ? 'play' : 'pause'),
                        ),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 116),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '${cameraClock(seeking?.round() ?? position)} / ${cameraClock(duration)}',
                              style: MoxtonType.tooltip,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Slider(
                            min: 0,
                            max: duration.toDouble(),
                            value: (seeking ?? position.toDouble()).clamp(
                              0,
                              duration.toDouble(),
                            ),
                            onChanged: ended || duration == 0
                                ? null
                                : (v) => setState(() => seeking = v),
                            onChangeEnd: (v) => _command('seek', v.round()),
                          ),
                        ),
                        if (widget.onExpand != null)
                          IconButton(
                            tooltip: s.text(
                              widget.expanded
                                  ? 'cameraCollapse'
                                  : 'cameraExpand',
                            ),
                            icon: Icon(
                              widget.expanded
                                  ? Icons.fullscreen_exit
                                  : Icons.fullscreen,
                            ),
                            onPressed: widget.onExpand,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 取景线只叠加在实时画面上，不写入录像或本地回放。
class CameraViewfinder extends StatefulWidget {
  const CameraViewfinder({
    required this.recording,
    this.expanded = false,
    this.onExpand,
    super.key,
  });
  final bool recording;
  final bool expanded;
  final VoidCallback? onExpand;

  @override
  State<CameraViewfinder> createState() => _CameraViewfinderState();
}

class _CameraViewfinderState extends State<CameraViewfinder> {
  bool _guides = true;

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (_guides)
          for (final y in [-0.2, 0.2])
            Align(
              alignment: Alignment(0, y),
              child: const Divider(
                height: 1,
                thickness: 1,
                color: MoxtonColors.error,
              ),
            ),
        if (widget.recording && !widget.expanded)
          Positioned(
            top: MoxtonSpacing.iconGap,
            left: MoxtonSpacing.iconGap,
            child: MoxtonMapControl(
              child: MoxtonStatusBadge(
                label: strings.text('cameraRecording'),
                icon: Icons.fiber_manual_record,
                color: MoxtonColors.error,
              ),
            ),
          ),
        Positioned(
          bottom: MoxtonSpacing.iconGap,
          right: MoxtonSpacing.iconGap,
          child: SafeArea(
            top: false,
            left: false,
            bottom: widget.expanded,
            right: widget.expanded,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                MoxtonMapControl(
                  child: IconButton(
                    tooltip: strings.text(
                      _guides ? 'cameraHideGuides' : 'cameraShowGuides',
                    ),
                    icon: Icon(
                      _guides
                          ? Icons.grid_off_outlined
                          : Icons.grid_on_outlined,
                    ),
                    onPressed: () => setState(() => _guides = !_guides),
                  ),
                ),
                if (widget.onExpand != null) ...[
                  const SizedBox(width: MoxtonSpacing.inline),
                  MoxtonMapControl(
                    child: IconButton(
                      tooltip: strings.text(
                        widget.expanded ? 'cameraCollapse' : 'cameraExpand',
                      ),
                      icon: Icon(
                        widget.expanded
                            ? Icons.fullscreen_exit
                            : Icons.fullscreen,
                      ),
                      onPressed: widget.onExpand,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
