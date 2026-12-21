import 'package:flutter/material.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'cloud_photo_service.dart';

Future<bool> backUpWoolPhotos(
  BuildContext context,
  CloudWoolPhotoService service,
  RanchScope scope,
) async {
  try {
    return await runWithMoxtonLoading(
      context,
      RanchStrings.of(context).text('backupRunning'),
      () => service.uploadCached(
        scope,
        confirmCellular: (bytes) => _confirmWoolPhotoData(context, bytes),
      ),
    );
  } on RanchFailure catch (failure) {
    if (failure.code != 'OBJECT_STORAGE_UNAVAILABLE') rethrow;
    if (context.mounted) {
      showMoxtonToast(
        context,
        RanchStrings.of(context).text('photoStorageDisabled'),
        type: MoxtonToastType.warning,
      );
    }
    return false;
  }
}

Future<bool> _confirmWoolPhotoData(BuildContext context, int bytes) async {
  if (!context.mounted) return false;
  return await showMoxtonConfirmDialog(
    context,
    title: RanchStrings.of(context).text('cellularTitle'),
    message: RanchStrings.of(context).text('cellularBytes', {'bytes': bytes}),
    confirmLabel: RanchStrings.of(context).text('useCellular'),
  );
}
