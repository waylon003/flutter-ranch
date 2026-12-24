import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_device_api/ranch_device_api.dart';

class WoolSyncResult {
  const WoolSyncResult({required this.imported, required this.duplicates});

  final int imported;
  final int duplicates;
}

class WoolAnalyzerSyncService {
  const WoolAnalyzerSyncService(this.database);

  final RanchDatabase database;

  Future<WoolSyncResult> synchronize(
    DeviceSession session, {
    bool includeDelivered = false,
    int? expectedWriteEpoch,
  }) async {
    final writeEpoch =
        expectedWriteEpoch ?? database.accountWriteEpoch(session.scope.userId);
    database.checkAccountWriteEpoch(session.scope.userId, writeEpoch);
    if (session.isCancelled) {
      throw const RanchFailure(
        FailureKind.conflict,
        code: 'ACCOUNT_OPERATION_CANCELLED',
      );
    }
    var imported = 0;
    var duplicates = 0;
    var restartedExpiredCursor = false;
    var cursor = await database.loadBoardSyncCursor(
      session.scope,
      session.identity.deviceSn,
      includeDelivered: includeDelivered,
    );
    final visited = <String>{};
    try {
      await _sendPendingAcks(session);
      while (!session.isCancelled) {
        if (cursor != null && !visited.add(cursor)) {
          throw const RanchFailure(
            FailureKind.validation,
            code: 'SYNC_CURSOR_CYCLE',
          );
        }
        final query = <String, String>{
          'limit': '50',
          'include_delivered': includeDelivered.toString(),
        };
        if (cursor != null) query['cursor'] = cursor;
        final path = Uri(
          path: '/api/sync/unsynced',
          queryParameters: query,
        ).toString();
        late final http.Response response;
        try {
          response = await session.transport.request('GET', path);
        } on RanchFailure catch (failure) {
          if (cursor != null &&
              !restartedExpiredCursor &&
              failure.code == 'SYNC_CURSOR_EXPIRED') {
            restartedExpiredCursor = true;
            cursor = null;
            visited.clear();
            await database.saveBoardSyncCursor(
              session.scope,
              session.identity.deviceSn,
              null,
              includeDelivered: includeDelivered,
            );
            continue;
          }
          rethrow;
        }
        final page = _jsonObject(response.body, 'BoardSyncPage');
        if (page['protocol_version'] != '1.0' ||
            page['device_sn'] != session.identity.deviceSn ||
            page['items'] is! List ||
            page['next_cursor'] != null &&
                (page['next_cursor'] is! String ||
                    (page['next_cursor'] as String).isEmpty)) {
          throw const RanchFailure(
            FailureKind.validation,
            code: 'INVALID_SYNC_PAGE',
          );
        }
        final rawItems = page['items'] as List;
        if (rawItems.length > 100 ||
            rawItems.any((item) => item is! Map<String, dynamic>)) {
          throw const RanchFailure(
            FailureKind.validation,
            code: 'INVALID_SYNC_PAGE',
          );
        }
        final items = rawItems.cast<Map<String, dynamic>>();
        for (final item in items) {
          if (session.isCancelled) break;
          late final BoardImport boardImport;
          try {
            boardImport = BoardImport.fromJson(
              scope: session.scope,
              deviceSn: session.identity.deviceSn,
              item: item,
            );
          } on FormatException {
            throw const RanchFailure(
              FailureKind.validation,
              code: 'INVALID_BOARD_RECORD',
            );
          }
          final outcome = await database.persistBoardImport(
            boardImport,
            expectedWriteEpoch: writeEpoch,
          );
          if (outcome == ImportOutcome.inserted) {
            imported++;
          } else {
            duplicates++;
          }
        }
        if (session.isCancelled) break;
        cursor = page['next_cursor'] as String?;
        await database.saveBoardSyncCursor(
          session.scope,
          session.identity.deviceSn,
          cursor,
          includeDelivered: includeDelivered,
        );
        await _sendPendingAcks(session);
        if (cursor == null) break;
      }
      return WoolSyncResult(imported: imported, duplicates: duplicates);
    } on RanchFailure catch (failure) {
      if (failure.kind == FailureKind.network ||
          failure.kind == FailureKind.server ||
          failure.kind == FailureKind.redirect) {
        session.updateState(DeviceConnectionState.interrupted);
      }
      rethrow;
    }
  }

  Future<void> _sendPendingAcks(DeviceSession session) async {
    final pending = await database.pendingAcks(
      session.scope,
      session.identity.deviceSn,
    );
    pending.sort((left, right) => left.recordId.compareTo(right.recordId));
    for (var offset = 0; offset < pending.length; offset += 100) {
      if (session.isCancelled) return;
      final chunk = pending.skip(offset).take(100).toList(growable: false);
      final payload = {
        'client_id': _ackClientId(session, chunk),
        'items': [
          for (final item in chunk)
            {
              'record_id': item.recordId,
              'batch_id': item.sourceBatchId,
              if (item.payloadSha256 != null)
                'payload_sha256': item.payloadSha256,
            },
        ],
      };
      final response = await session.transport.request(
        'POST',
        '/api/sync/ack',
        body: payload,
      );
      final decoded = _jsonObject(response.body, 'BoardAckResponse');
      final results = decoded['items'];
      if (results is! List ||
          results.length != chunk.length ||
          results.any((item) => item is! Map<String, dynamic>)) {
        throw const RanchFailure(
          FailureKind.validation,
          code: 'INVALID_ACK_RESPONSE',
        );
      }
      final expected = {for (final item in chunk) item.recordId};
      final received = <String>{};
      RanchFailure? rejected;
      for (final result in results.cast<Map<String, dynamic>>()) {
        final recordId = result['record_id'];
        final status = result['status'];
        if (recordId is! String ||
            !expected.contains(recordId) ||
            !received.add(recordId)) {
          throw const RanchFailure(
            FailureKind.validation,
            code: 'INVALID_ACK_RESPONSE',
          );
        }
        if (status == 'delivered' || status == 'already_delivered') {
          if (result['delivery_state'] != 'MC_SYNC_DELIVERED' ||
              result['error'] != null) {
            throw const RanchFailure(
              FailureKind.validation,
              code: 'INVALID_ACK_RESPONSE',
            );
          }
          await database.markAckConfirmed(
            session.scope,
            session.identity.deviceSn,
            recordId,
          );
        } else if (status == 'rejected' && result['error'] is Map) {
          final error = (result['error'] as Map).cast<String, dynamic>();
          await database.markAckFailed(
            session.scope,
            session.identity.deviceSn,
            recordId,
            error['code'] as String? ?? 'ACK_REJECTED',
          );
          rejected ??= RanchErrorMapper().map(409, error);
        } else {
          throw const RanchFailure(
            FailureKind.validation,
            code: 'INVALID_ACK_RESPONSE',
          );
        }
      }
      if (received.length != expected.length) {
        throw const RanchFailure(
          FailureKind.validation,
          code: 'INVALID_ACK_RESPONSE',
        );
      }
      if (rejected != null) throw rejected;
    }
  }
}

class WoolAnalyzerConnectionService {
  WoolAnalyzerConnectionService({
    RanchSecureTokenStore? tokenStore,
    http.Client Function()? clientFactory,
  }) : _tokenStore = tokenStore ?? RanchSecureTokenStore(),
       _clientFactory = clientFactory ?? http.Client.new;

  final RanchSecureTokenStore _tokenStore;
  final http.Client Function() _clientFactory;

  Future<DeviceSession> connect(
    DeviceConnectionTarget target,
    DeviceConnectContext context,
  ) async {
    if (target.productType != DeviceProductType.woolAnalyzer ||
        target.expectedDeviceSn == null ||
        target.shortLivedToken == null ||
        target.expectedDeviceSn!.isEmpty ||
        target.expectedDeviceSn!.length > 128 ||
        target.shortLivedToken!.length < 32 ||
        target.shortLivedToken!.length > 512 ||
        target.mode == DeviceConnectionMode.ap &&
            (target.localBaseUri.host != '10.42.0.1' ||
                target.hotspot != null &&
                    (target.hotspot!.ssid.isEmpty ||
                        utf8.encode(target.hotspot!.ssid).length > 32))) {
      throw const RanchFailure(
        FailureKind.validation,
        code: 'RESCAN_UPDATED_DEVICE_CODE',
      );
    }
    try {
      DeviceLocalHttpClient(target.localBaseUri).close();
    } on ArgumentError {
      throw const RanchFailure(
        FailureKind.validation,
        code: 'INVALID_DEVICE_ORIGIN',
      );
    }
    final clientId = _newUuid();
    final transport = _clientFactory();
    try {
      final request =
          http.Request(
              'POST',
              target.localBaseUri.replace(path: '/api/sync/session'),
            )
            ..followRedirects = false
            ..headers['content-type'] = 'application/json'
            ..body = jsonEncode({
              'device_sn': target.expectedDeviceSn,
              'token': target.shortLivedToken,
              'client_id': clientId,
              'protocol_version': '1.0',
            });
      final response = await http.Response.fromStream(
        await transport.send(request),
      );
      if (response.isRedirect) {
        throw const RanchFailure(FailureKind.redirect);
      }
      if (response.statusCode >= 400) {
        throw const RanchErrorMapper().fromResponse(
          response.statusCode,
          response.body,
          retryAfter: response.headers['retry-after'],
        );
      }
      final body = _jsonObject(response.body, 'DEVICE_SESSION');
      final sessionToken = body['session_token'];
      final deviceSn = body['device_sn'];
      final now = DateTime.now().toUtc();
      final rawExpiresIn = body['expires_in'];
      final parsedExpiry = DateTime.tryParse(
        body['expires_at'] as String? ?? '',
      );
      final DateTime? expiry = rawExpiresIn is int && rawExpiresIn > 0
          ? now.add(Duration(seconds: rawExpiresIn))
          : parsedExpiry == null
          ? null
          : parsedExpiry.isAfter(now)
          ? parsedExpiry
          : now.add(const Duration(hours: 1));
      if (sessionToken is! String ||
          sessionToken.length < 32 ||
          deviceSn != target.expectedDeviceSn ||
          body['protocol_version'] != '1.0' ||
          expiry == null) {
        throw const RanchFailure(
          FailureKind.validation,
          code: 'INVALID_DEVICE_SESSION',
        );
      }
      await _tokenStore.writeDeviceToken(
        accountId: context.scope.userId,
        deviceSn: deviceSn,
        token: sessionToken,
        expiresAt: expiry,
      );
      await _tokenStore.writeLastDeviceTarget(
        accountId: context.scope.userId,
        deviceSn: deviceSn,
        origin: target.localBaseUri,
        mode: target.mode.name,
      );
      final deviceTransport = DeviceLocalHttpClient(
        target.localBaseUri,
        credentials: DeviceCredential(sessionToken, expiresAt: expiry),
      );
      return DeviceSession(
        id: clientId,
        scope: context.scope,
        identity: DeviceIdentity(
          productType: target.productType,
          deviceSn: deviceSn,
        ),
        transport: deviceTransport,
      );
    } on RanchFailure {
      rethrow;
    } catch (_) {
      throw const RanchFailure(FailureKind.network);
    } finally {
      transport.close();
    }
  }

  Future<({String deviceSn, Uri origin, DeviceConnectionMode mode})?>
  readLastDeviceTarget(String accountId) async {
    final target = await _tokenStore.readLastDeviceTarget(accountId);
    if (target == null) return null;
    return (
      deviceSn: target.deviceSn,
      origin: target.origin,
      mode: DeviceConnectionMode.values.byName(target.mode),
    );
  }

  Future<DeviceSession> resume({
    required RanchScope scope,
    required Uri origin,
    required String deviceSn,
  }) async {
    final stored = await _tokenStore.readDeviceToken(
      accountId: scope.userId,
      deviceSn: deviceSn,
    );
    if (stored == null) {
      throw const RanchFailure(
        FailureKind.unauthorized,
        code: 'DEVICE_SESSION_EXPIRED',
      );
    }
    late final DeviceLocalHttpClient client;
    try {
      client = DeviceLocalHttpClient(
        origin,
        credentials: DeviceCredential(
          stored.token,
          expiresAt: stored.expiresAt,
        ),
      );
    } on ArgumentError {
      throw const RanchFailure(
        FailureKind.validation,
        code: 'INVALID_STORED_DEVICE_TARGET',
      );
    }
    try {
      final response = await client.request(
        'GET',
        '/api/sync/unsynced?limit=1',
      );
      final page = _jsonObject(response.body, 'BOARD_SYNC_PAGE');
      if (page['protocol_version'] != '1.0' || page['device_sn'] != deviceSn) {
        throw const RanchFailure(
          FailureKind.validation,
          code: 'DEVICE_IDENTITY_CHANGED',
        );
      }
      return DeviceSession(
        id: _newUuid(),
        scope: scope,
        identity: DeviceIdentity(
          productType: DeviceProductType.woolAnalyzer,
          deviceSn: deviceSn,
        ),
        transport: client,
      );
    } catch (_) {
      client.close();
      rethrow;
    }
  }

  Future<void> disconnect(DeviceSession session) async {
    await session.close();
    await _tokenStore.deleteDeviceToken(
      accountId: session.scope.userId,
      deviceSn: session.identity.deviceSn,
    );
  }
}

Map<String, dynamic> _jsonObject(String body, String schema) {
  try {
    final value = jsonDecode(body);
    if (value is Map<String, dynamic>) return value;
  } on FormatException {
    // The caller receives the same safe protocol error as a non-object JSON body.
  }
  throw RanchFailure(FailureKind.validation, code: 'INVALID_$schema');
}

String _newUuid() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

String _ackClientId(DeviceSession session, List<AckQueueData> items) {
  final recordIds = items.map((item) => item.recordId).toList()..sort();
  final digest = sha256
      .convert(
        utf8.encode(
          '${session.scope.userId}:${session.scope.ranchId}:${session.identity.deviceSn}:${recordIds.join(',')}',
        ),
      )
      .bytes;
  final bytes = digest.take(16).toList();
  bytes[6] = (bytes[6] & 0x0f) | 0x50;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

const woolNetworkSettingsChannel = MethodChannel(
  'moxton.ranch/network_settings',
);

Future<bool> openDeviceWifiSettings() async {
  final observer = _WifiSettingsReturnObserver();
  WidgetsBinding.instance.addObserver(observer);
  try {
    final opened =
        await woolNetworkSettingsChannel.invokeMethod<bool>('openWifi') ??
        false;
    if (!opened) return false;
    try {
      return await observer.returned.future.timeout(
        const Duration(minutes: 2),
        onTimeout: () => false,
      );
    } on Exception {
      return false;
    }
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  } finally {
    WidgetsBinding.instance.removeObserver(observer);
  }
}

class _WifiSettingsReturnObserver extends WidgetsBindingObserver {
  final returned = Completer<bool>();
  bool _leftApp = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _leftApp = true;
    } else if (state == AppLifecycleState.resumed &&
        _leftApp &&
        !returned.isCompleted) {
      returned.complete(true);
    }
  }
}
