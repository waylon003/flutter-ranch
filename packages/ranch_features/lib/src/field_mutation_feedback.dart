import 'package:flutter/widgets.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';

void showFieldMutationToast(BuildContext context, OfflineFieldQueueData? row) {
  final strings = RanchStrings.of(context);
  final tr = strings.text;
  final (message, type) = switch (row?.status) {
    'synced' => (tr('fieldMutationSynced'), MoxtonToastType.success),
    'pending' => (tr('fieldMutationPending'), MoxtonToastType.info),
    'failed' => (
      _failureMessage(strings, row?.errorCode),
      MoxtonToastType.error,
    ),
    _ => (tr('fieldMutationUnknown'), MoxtonToastType.error),
  };
  showMoxtonToast(context, message, type: type);
}

String _failureMessage(RanchStrings strings, String? code) {
  final tr = strings.text;
  return switch (code?.toUpperCase()) {
    'INSUFFICIENT_STOCK' => tr('inventoryInsufficientStock'),
    'FLOCK_IN_WITHHOLDING' => tr('fieldMutationWithholding'),
    'INSUFFICIENT_HEADCOUNT' => tr('fieldMutationHeadcount'),
    'VERSION_CONFLICT' => tr('fieldMutationVersionConflict'),
    'CONFLICT' || 'TRANSACTION_STATE_CONFLICT' => tr('failureConflict'),
    'FORBIDDEN' ||
    'PERMISSION_DENIED' ||
    'ACCOUNT_SCOPE_MISMATCH' => tr('permissionDenied'),
    'UNAUTHORIZED' || 'SESSION_EXPIRED' => tr('failureAuth'),
    'NOT_FOUND' || 'NOTFOUND' => tr('fieldMutationNotFound'),
    'VALIDATION_FAILED' || 'VALIDATION' => tr('failureValidation'),
    'QUEUED_PHOTO_MISSING' ||
    'QUEUED_PHOTO_INVALID' => tr('fieldMutationPhoto'),
    null || '' => tr('cloudErrorGeneric'),
    final value => tr('fieldMutationErrorCode', {'code': value}),
  };
}
