import 'package:flutter/material.dart';
import 'package:ranch_ui/ranch_ui.dart';

Future<bool> confirmWoolPhotoData(BuildContext context, int bytes) async {
  if (!context.mounted) return false;
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(RanchStrings.of(context).text('cellularTitle')),
          content: Text(
            RanchStrings.of(context).text('cellularBytes', {'bytes': bytes}),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(RanchStrings.of(context).text('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(RanchStrings.of(context).text('confirm')),
            ),
          ],
        ),
      ) ??
      false;
}
