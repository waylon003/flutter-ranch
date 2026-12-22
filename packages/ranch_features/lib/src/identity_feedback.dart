import 'package:flutter/material.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_ui/ranch_ui.dart';

String identityText(
  BuildContext context,
  String key, [
  Map<String, Object> args = const {},
]) => RanchStrings.of(context).text(key, args);

String identityLocale(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'zh' ? 'zh-CN' : 'en-AU';

MoxtonFailureNotice identityFailure(BuildContext context, Object error) {
  if (error is! RanchFailure) {
    return MoxtonFailureNotice(identityText(context, 'failureGeneric'));
  }
  final key = switch (error.code) {
    'ACCOUNT_EXISTS' => 'existingEmail',
    'VERIFIED_EMAIL_REQUIRED' => 'socialNoMail',
    'IDENTITY_IN_USE' => 'socialUsed',
    'IDENTITY_VERIFICATION_FAILED' => 'identityVerificationFailed',
    'LAST_LOGIN_METHOD' => 'socialLast',
    'SOCIAL_FAILED' => 'socialFailed',
    'REGISTRATION_REQUIRED' => 'registerFirst',
    'LEGAL_VERSION_REQUIRED' => 'confirmUpdate',
    'INVALID_CREDENTIALS' => 'invalidCredentials',
    'RECENT_LOGIN_REQUIRED' => 'reauthRequired',
    'RANCH_NOT_EMPTY' => 'ranchNotEmpty',
    'INVITATION_INVALID' => 'inviteInvalid',
    'INVITATION_EXPIRED' => 'inviteExpired',
    _ => switch (error.kind) {
      FailureKind.network => 'failureNetwork',
      FailureKind.unauthorized => 'failureAuth',
      FailureKind.forbidden => 'permissionDenied',
      FailureKind.validation => 'failureValidation',
      FailureKind.rateLimited => 'failureRateLimit',
      FailureKind.conflict => 'failureConflict',
      _ => 'failureGeneric',
    },
  };
  final diagnostic =
      error.kind == FailureKind.server || error.kind == FailureKind.unknown;
  return MoxtonFailureNotice(
    identityText(context, key),
    code: error.code,
    requestId: diagnostic ? error.requestId : null,
    showDiagnostic: diagnostic && (error.requestId?.trim().isNotEmpty ?? false),
    retryable: diagnostic || error.kind == FailureKind.network,
  );
}

String identityFailureText(BuildContext context, Object error) =>
    identityFailure(context, error).message;

void identityMessage(
  BuildContext context,
  String text, {
  MoxtonToastType type = MoxtonToastType.info,
}) => showMoxtonToast(context, text, type: type);
