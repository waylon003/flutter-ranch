import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ranch_ui/ranch_ui.dart';

class CameraVideo extends StatefulWidget {
  const CameraVideo({this.sdp, this.path, this.onRetry, super.key})
    : assert((sdp == null) != (path == null));
  final String? sdp, path;
  final VoidCallback? onRetry;
  @override
  State<CameraVideo> createState() => _CameraVideoState();
}

class _CameraVideoState extends State<CameraVideo> {
  MethodChannel? channel;
  Timer? timeout;
  bool loading = true, failed = false, paused = false;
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
        setState(() => paused = true);
      }
      update(call.arguments == 'error');
    });
    timeout = Timer(const Duration(seconds: 12), () => update(true));
    try {
      await c.invokeMethod<void>('start');
    } catch (_) {
      if (channel == c) update(true);
    }
  }

  @override
  void dispose() {
    timeout?.cancel();
    channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = RanchStrings.of(context);
    if (!Platform.isAndroid) {
      return Center(child: Text(s.text('cameraPlatform')));
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        AndroidView(
          key: ValueKey(generation),
          viewType: 'moxton.counter/video',
          creationParams: {'sdp': widget.sdp, 'path': widget.path},
          creationParamsCodec: const StandardMessageCodec(),
          onPlatformViewCreated: start,
        ),
        if (loading) const Center(child: CircularProgressIndicator()),
        if (failed)
          Center(
            child: FilledButton.tonalIcon(
              onPressed:
                  widget.onRetry ??
                  () {
                    channel?.setMethodCallHandler(null);
                    channel = null;
                    setState(() {
                      generation++;
                      failed = false;
                      loading = true;
                      paused = false;
                    });
                  },
              icon: const Icon(Icons.refresh),
              label: Text(s.text('cameraRetryVideo')),
            ),
          ),
        if (!failed && !loading && widget.path != null)
          Align(
            alignment: Alignment.bottomRight,
            child: MoxtonMapControl(
              child: IconButton(
                tooltip: s.text(paused ? 'cameraPlay' : 'cameraPause'),
                icon: Icon(paused ? Icons.play_arrow : Icons.pause),
                onPressed: () async {
                  await channel?.invokeMethod<void>(paused ? 'play' : 'pause');
                  if (mounted) setState(() => paused = !paused);
                },
              ),
            ),
          ),
      ],
    );
  }
}
