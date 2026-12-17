import 'package:flutter/material.dart';
import 'package:ranch_ui/ranch_ui.dart';

Future<bool> confirmWoolPhotoData(BuildContext context, int bytes) async {
  if (!context.mounted) return false;
  return await showMoxtonConfirmDialog(
    context,
    title: RanchStrings.of(context).text('cellularTitle'),
    message: RanchStrings.of(context).text('cellularBytes', {'bytes': bytes}),
    confirmLabel: RanchStrings.of(context).text('useCellular'),
  );
}
