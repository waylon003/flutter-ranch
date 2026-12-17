import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as basic_crypto;
import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// 复刻旧版 moxton-camera 的离线绑定与本地 OPS 加密通道协议：
/// X25519 ECDH + HKDF-SHA256 + HMAC-SHA256 双向认证 + Ed25519 本地 OPS 密钥 + AES-256-GCM 加密信封。

class CameraEstablishedSession {
  const CameraEstablishedSession({
    required this.sessionId,
    required this.sessionKey,
    required this.noncePrefix,
    this.apSsid = '',
    this.apPsk = '',
    this.apiBase = '',
  });

  final String sessionId;
  final List<int> sessionKey;
  final List<int> noncePrefix;
  final String apSsid;
  final String apPsk;
  final String apiBase;
}

class CameraHandshakeEngine {
  final X25519 _x25519 = X25519();
  final Hkdf _hkdf32 = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  final Hmac _hmac = Hmac.sha256();
  final Random _random = Random.secure();

  SimpleKeyPair? _clientKeyPair;
  List<int>? _clientNonce;
  List<int>? _clientPub;

  String? _purpose;
  String? _deviceSn;
  String? _skuId;

  List<int>? _handshakeKey;
  List<int>? _sessionKey;
  List<int>? _transcriptHash;

  Future<Map<String, dynamic>> buildHandshakeHello({
    required String purpose,
    required String deviceSn,
    required String skuId,
  }) async {
    final keyPair = await _x25519.newKeyPair();
    final publicKey = await keyPair.extractPublicKey();
    final clientNonce = _randomBytes(16);

    _clientKeyPair = keyPair;
    _clientNonce = clientNonce;
    _clientPub = publicKey.bytes;
    _purpose = purpose;
    _deviceSn = deviceSn;
    _skuId = skuId;
    _handshakeKey = null;
    _sessionKey = null;
    _transcriptHash = null;

    return <String, dynamic>{
      'purpose': purpose,
      'client_nonce': cameraBase64UrlNoPadEncode(clientNonce),
      'client_pub': cameraBase64UrlNoPadEncode(publicKey.bytes),
      'device_sn': deviceSn,
      'sku_id': skuId,
    };
  }

  Future<Map<String, dynamic>> buildHandshakeAuth({
    required Map<String, dynamic> challengeEvent,
    required String authType,
    String? setupCode,
    String? oneTimeCode,
    Map<String, dynamic>? offlineAssertion,
    Map<String, dynamic>? localOpsAuth,
    Future<String> Function(List<int> transcriptHash)? signTranscriptHash,
  }) async {
    final clientKeyPair = _clientKeyPair;
    final clientNonce = _clientNonce;
    final clientPub = _clientPub;
    final purpose = _purpose;
    final deviceSn = _deviceSn;
    final skuId = _skuId;
    if (clientKeyPair == null ||
        clientNonce == null ||
        clientPub == null ||
        purpose == null ||
        deviceSn == null ||
        skuId == null) {
      throw StateError('handshake_hello must be built before handshake_auth');
    }

    final challengeData = _extractEventData(challengeEvent);
    final deviceNonce = cameraBase64UrlNoPadDecode(
      challengeData['device_nonce']?.toString() ?? '',
    );
    final devicePub = cameraBase64UrlNoPadDecode(
      challengeData['device_pub']?.toString() ?? '',
    );
    if (deviceNonce.length != 16 || devicePub.length != 32) {
      throw const FormatException('invalid HANDSHAKE_CHALLENGE fields');
    }

    final sharedSecret = await _x25519.sharedSecretKey(
      keyPair: clientKeyPair,
      remotePublicKey: SimplePublicKey(devicePub, type: KeyPairType.x25519),
    );
    final sharedSecretBytes = await sharedSecret.extractBytes();
    final salt = basic_crypto.sha256.convert(<int>[
      ...clientNonce,
      ...deviceNonce,
    ]).bytes;

    final handshakeKey = await _deriveHkdf(
      salt: salt,
      secret: sharedSecretBytes,
      info: 'sheep/local/handshake_key',
    );
    final sessionKey = await _deriveHkdf(
      salt: salt,
      secret: sharedSecretBytes,
      info: 'sheep/local/session_key',
    );

    final transcript = <String, dynamic>{
      'purpose': purpose,
      'device_sn': deviceSn,
      'sku_id': skuId,
      'client_nonce': cameraBase64UrlNoPadEncode(clientNonce),
      'device_nonce': cameraBase64UrlNoPadEncode(deviceNonce),
      'client_pub': cameraBase64UrlNoPadEncode(clientPub),
      'device_pub': cameraBase64UrlNoPadEncode(devicePub),
      'auth.type': authType,
    };
    if (authType == 'SETUP_CODE') {
      transcript['proof_context'] = 'setup_code';
    } else if (authType == 'ONE_TIME_CODE') {
      transcript['proof_context'] = 'one_time_code';
    } else if (authType == 'OFFLINE_ASSERTION') {
      transcript['proof_context'] = 'offline_assertion';
    } else if (authType == 'LOCAL_OPS_KEY') {
      transcript['proof_context'] = 'local_ops_key';
    }

    final transcriptHash = basic_crypto.sha256
        .convert(utf8.encode(cameraCanonicalJson(transcript)))
        .bytes;
    final clientProof = await _hmacSha256(handshakeKey, transcriptHash);

    final auth = <String, dynamic>{'type': authType};
    if (authType == 'SETUP_CODE' || authType == 'ONE_TIME_CODE') {
      final code = authType == 'SETUP_CODE'
          ? (setupCode ?? '')
          : (oneTimeCode ?? '');
      if (code.trim().isEmpty) {
        throw StateError('missing code for $authType');
      }
      final info = authType == 'SETUP_CODE'
          ? 'sheep/local/setup_code_proof'
          : 'sheep/local/one_time_code_proof';
      final codeKey = await _deriveHkdf(
        salt: salt,
        secret: utf8.encode(code),
        info: info,
      );
      final proof = await _hmacSha256(codeKey, transcriptHash);
      auth['proof'] = cameraBase64UrlNoPadEncode(proof);
    } else if (authType == 'OFFLINE_ASSERTION') {
      if (offlineAssertion == null || offlineAssertion.isEmpty) {
        throw StateError('missing offline_assertion');
      }
      auth['assertion'] = offlineAssertion;
    } else if (authType == 'LOCAL_OPS_KEY') {
      if (localOpsAuth == null || localOpsAuth.isEmpty) {
        throw StateError('missing local_ops auth');
      }
      if (signTranscriptHash == null) {
        throw StateError('missing local_ops signer');
      }
      auth.addAll(localOpsAuth);
      auth['signature'] = await signTranscriptHash(transcriptHash);
    } else {
      throw StateError('unsupported auth type: $authType');
    }

    _handshakeKey = handshakeKey;
    _sessionKey = sessionKey;
    _transcriptHash = transcriptHash;

    return <String, dynamic>{
      'auth': auth,
      'client_proof': cameraBase64UrlNoPadEncode(clientProof),
    };
  }

  Future<CameraEstablishedSession> consumeHandshakeOk(
    Map<String, dynamic> handshakeOkEvent,
  ) async {
    final handshakeKey = _handshakeKey;
    final sessionKey = _sessionKey;
    final transcriptHash = _transcriptHash;
    if (handshakeKey == null || sessionKey == null || transcriptHash == null) {
      throw StateError('handshake_auth must be built before HANDSHAKE_OK');
    }

    final data = _extractEventData(handshakeOkEvent);
    final sessionId = data['session_id']?.toString() ?? '';
    final noncePrefixText = data['nonce_prefix']?.toString() ?? '';
    final serverProofText = data['server_proof']?.toString() ?? '';
    final apRaw = data['ap'];
    if (sessionId.isEmpty ||
        noncePrefixText.isEmpty ||
        serverProofText.isEmpty) {
      throw const FormatException('invalid HANDSHAKE_OK payload');
    }

    var apSsid = '';
    var apPsk = '';
    var apiBase = '';
    if (apRaw is Map) {
      final ap = apRaw.map((k, v) => MapEntry(k.toString(), v));
      apSsid = ap['ssid']?.toString() ?? '';
      apPsk = ap['psk']?.toString() ?? '';
      apiBase = ap['api_base']?.toString() ?? '';
    }

    final noncePrefix = cameraBase64UrlNoPadDecode(noncePrefixText);
    if (noncePrefix.length != 4) {
      throw const FormatException('invalid nonce_prefix length');
    }

    final expectedServerProof = await _hmacSha256(handshakeKey, <int>[
      ...transcriptHash,
      ...utf8.encode('server'),
    ]);
    final serverProof = cameraBase64UrlNoPadDecode(serverProofText);
    if (!_constantTimeEquals(serverProof, expectedServerProof)) {
      throw StateError('server_proof verification failed');
    }

    return CameraEstablishedSession(
      sessionId: sessionId,
      sessionKey: List<int>.unmodifiable(sessionKey),
      noncePrefix: List<int>.unmodifiable(noncePrefix),
      apSsid: apSsid,
      apPsk: apPsk,
      apiBase: apiBase,
    );
  }

  Future<List<int>> _deriveHkdf({
    required List<int> salt,
    required List<int> secret,
    required String info,
  }) async {
    final derived = await _hkdf32.deriveKey(
      secretKey: SecretKey(secret),
      nonce: salt,
      info: utf8.encode(info),
    );
    return derived.extractBytes();
  }

  Future<List<int>> _hmacSha256(List<int> key, List<int> data) async {
    final mac = await _hmac.calculateMac(data, secretKey: SecretKey(key));
    return mac.bytes;
  }

  Map<String, dynamic> _extractEventData(Map<String, dynamic> event) {
    final data = event['data'];
    if (data is Map) {
      return data.map((k, v) => MapEntry(k.toString(), v));
    }
    return event;
  }

  List<int> _randomBytes(int length) =>
      List<int>.generate(length, (_) => _random.nextInt(256));

  bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}

class CameraLocalOpsKey {
  const CameraLocalOpsKey({
    required this.kid,
    required this.publicKeyB64,
    required this.keyPair,
  });

  final String kid;
  final String publicKeyB64;
  final SimpleKeyPair keyPair;
}

class CameraLocalOpsKeyStore {
  CameraLocalOpsKeyStore({
    Future<String?> Function(String key)? readSeed,
    Future<void> Function(String key, String value)? writeSeed,
  }) : _readSeed = readSeed,
       _writeSeed = writeSeed;

  static const String _seedKey = 'camera_local_ops_ed25519_seed_v1';
  final Ed25519 _ed25519 = Ed25519();
  final Future<String?> Function(String key)? _readSeed;
  final Future<void> Function(String key, String value)? _writeSeed;

  Future<CameraLocalOpsKey> ensureKey({
    required String userId,
    required String ranchId,
    required String deviceSn,
  }) async {
    final namespace = basic_crypto.sha256.convert(
      utf8.encode(jsonEncode([userId, ranchId, deviceSn])),
    );
    final storageKey = '${_seedKey}_$namespace';
    var seedB64 = '';
    if (_readSeed != null) {
      seedB64 = (await _readSeed(storageKey)) ?? '';
    } else {
      final prefs = await SharedPreferences.getInstance();
      seedB64 = prefs.getString(storageKey) ?? '';
    }
    if (seedB64.isEmpty) {
      final generated = await _ed25519.newKeyPair();
      final seed = await generated.extractPrivateKeyBytes();
      seedB64 = cameraBase64UrlNoPadEncode(seed);
      if (_writeSeed != null) {
        await _writeSeed(storageKey, seedB64);
      } else {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(storageKey, seedB64);
      }
    }

    final seed = cameraBase64UrlNoPadDecode(seedB64);
    final keyPair = await _ed25519.newKeyPairFromSeed(seed);
    final publicKey = await keyPair.extractPublicKey();
    final publicKeyB64 = cameraBase64UrlNoPadEncode(publicKey.bytes);
    final digest = basic_crypto.sha256.convert(publicKey.bytes).bytes;
    final kid = 'ops-${cameraBase64UrlNoPadEncode(digest).substring(0, 12)}';
    return CameraLocalOpsKey(
      kid: kid,
      publicKeyB64: publicKeyB64,
      keyPair: keyPair,
    );
  }

  Future<String> signBytes(CameraLocalOpsKey key, List<int> message) async {
    final signature = await _ed25519.sign(message, keyPair: key.keyPair);
    return cameraBase64UrlNoPadEncode(signature.bytes);
  }

  Future<String> signCanonical(
    CameraLocalOpsKey key,
    Map<String, dynamic> payload,
  ) => signBytes(key, utf8.encode(cameraCanonicalJson(payload)));
}

typedef CameraLocalEnvelopeSender =
    Future<CameraLocalEnvelopeResponse> Function({
      required String path,
      required Map<String, dynamic> envelope,
    });

class CameraLocalEnvelopeResponse {
  const CameraLocalEnvelopeResponse({
    required this.statusCode,
    required this.body,
  });

  final int statusCode;
  final Map<String, dynamic> body;
}

class CameraLocalSecureClient {
  CameraLocalSecureClient({
    required this.session,
    required this.sendEnvelope,
    this.timeout = const Duration(seconds: 8),
  });

  factory CameraLocalSecureClient.fromApiBase({
    required String apiBase,
    required CameraEstablishedSession session,
    http.Client? client,
    Duration timeout = const Duration(seconds: 8),
  }) {
    final uri = Uri.parse(apiBase);
    if (uri.host.isEmpty) {
      throw FormatException('invalid api_base: $apiBase');
    }
    final port = uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80);
    return CameraLocalSecureClient(
      session: session,
      timeout: timeout,
      sendEnvelope:
          ({
            required String path,
            required Map<String, dynamic> envelope,
          }) async {
            final httpClient = client ?? http.Client();
            try {
              final resp = await httpClient
                  .post(
                    Uri(scheme: 'http', host: uri.host, port: port, path: path),
                    headers: const <String, String>{
                      'Content-Type': 'application/json',
                    },
                    body: jsonEncode(envelope),
                  )
                  .timeout(timeout);
              return CameraLocalEnvelopeResponse(
                statusCode: resp.statusCode,
                body: _decodeMap(resp.body),
              );
            } finally {
              if (client == null) httpClient.close();
            }
          },
    );
  }

  final CameraEstablishedSession session;
  final CameraLocalEnvelopeSender sendEnvelope;
  final Duration timeout;
  final AesGcm _aesGcm = AesGcm.with256bits();
  int _seq = 0;

  Future<Map<String, dynamic>> sessionOpenBind({
    required dynamic bindAuthorization,
  }) => postEncrypted(
    path: '/api/local/session/open',
    plaintext: <String, dynamic>{
      'type': 'BIND',
      'bind_authorization': bindAuthorization,
    },
  );

  Future<Map<String, dynamic>> sessionOpenOps({
    required Map<String, dynamic> offlineAssertion,
  }) => postEncrypted(
    path: '/api/local/session/open',
    plaintext: <String, dynamic>{
      'type': 'OPS',
      'offline_assertion': offlineAssertion,
    },
  );

  Future<Map<String, dynamic>> sessionOpenOpsLocal({
    required String opsKid,
    required String signature,
  }) => postEncrypted(
    path: '/api/local/session/open',
    plaintext: <String, dynamic>{
      'type': 'OPS_LOCAL',
      'ops_kid': opsKid,
      'signature': signature,
    },
  );

  Future<Map<String, dynamic>> deviceInfo() => postEncrypted(
    path: '/api/local/device/info',
    plaintext: const <String, dynamic>{},
  );

  Future<Map<String, dynamic>> bindingApply({
    required String tenantId,
    required String deptId,
    required List<dynamic> tenantPubkeys,
    required int policyVersion,
    required int bindingVersion,
    String? opsKid,
    String? opsPublicKeyB64,
    List<String> opsScopes = const <String>[],
  }) {
    final plaintext = <String, dynamic>{
      'tenant_id': tenantId,
      'dept_id': deptId,
      'tenant_pubkeys': tenantPubkeys,
      'policy_version': policyVersion,
      'binding_version': bindingVersion,
    };
    if ((opsKid ?? '').trim().isNotEmpty &&
        (opsPublicKeyB64 ?? '').trim().isNotEmpty) {
      plaintext['ops_member'] = <String, dynamic>{
        'kid': opsKid,
        'public_key_b64': opsPublicKeyB64,
        'scopes': opsScopes,
      };
    }
    return postEncrypted(
      path: '/api/local/binding/apply',
      plaintext: plaintext,
    );
  }

  Future<Map<String, dynamic>> bindingUnbind({
    required bool physicalConfirmed,
    String reason = '',
  }) => postEncrypted(
    path: '/api/local/binding/unbind',
    plaintext: <String, dynamic>{
      'physical_confirmed': physicalConfirmed,
      'reason': reason,
    },
  );

  Future<Map<String, dynamic>> postEncrypted({
    required String path,
    required Map<String, dynamic> plaintext,
  }) async {
    final seq = ++_seq;
    final nonce = buildCameraEnvelopeNonce(session.noncePrefix, seq);
    final aad = utf8.encode('local|POST|$path|${session.sessionId}|$seq');
    final plainBytes = utf8.encode(cameraCanonicalJson(plaintext));

    final reqBox = await _aesGcm.encrypt(
      plainBytes,
      secretKey: SecretKey(session.sessionKey),
      nonce: nonce,
      aad: aad,
    );
    final reqEnvelope = <String, dynamic>{
      'sid': session.sessionId,
      'seq': seq,
      'nonce': cameraBase64UrlNoPadEncode(nonce),
      'ct': cameraBase64UrlNoPadEncode(reqBox.cipherText),
      'tag': cameraBase64UrlNoPadEncode(reqBox.mac.bytes),
    };

    final response = await sendEnvelope(path: path, envelope: reqEnvelope);
    if (response.statusCode != 200) {
      final error = response.body['error']?.toString() ?? '';
      final message = response.body['message']?.toString() ?? '';
      final detail = '$error $message'.trim();
      throw HttpException(
        'local call failed status=${response.statusCode}: ${detail.isEmpty ? jsonEncode(response.body) : detail}',
      );
    }

    final respEnvelope = response.body;
    final respSid = respEnvelope['sid']?.toString() ?? '';
    final respSeq = (respEnvelope['seq'] as num?)?.toInt() ?? 0;
    if (respSid != session.sessionId || respSeq != seq) {
      throw const FormatException('response envelope sid/seq mismatch');
    }

    final respBox = SecretBox(
      cameraBase64UrlNoPadDecode(respEnvelope['ct']?.toString() ?? ''),
      nonce: cameraBase64UrlNoPadDecode(
        respEnvelope['nonce']?.toString() ?? '',
      ),
      mac: Mac(
        cameraBase64UrlNoPadDecode(respEnvelope['tag']?.toString() ?? ''),
      ),
    );
    final plainResp = await _aesGcm.decrypt(
      respBox,
      secretKey: SecretKey(session.sessionKey),
      aad: aad,
    );
    final decoded = jsonDecode(utf8.decode(plainResp));
    if (decoded is! Map) {
      throw const FormatException('decrypted response is not an object');
    }
    return decoded.map((k, v) => MapEntry(k.toString(), v));
  }

  static Map<String, dynamic> _decodeMap(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry(k.toString(), v));
      }
    } catch (_) {}
    return <String, dynamic>{'error': body};
  }
}

List<int> buildCameraEnvelopeNonce(List<int> prefix, int seq) {
  if (prefix.length != 4) {
    throw const FormatException('nonce_prefix must be 4 bytes');
  }
  final data = ByteData(12);
  data.setUint8(0, prefix[0]);
  data.setUint8(1, prefix[1]);
  data.setUint8(2, prefix[2]);
  data.setUint8(3, prefix[3]);
  data.setUint64(4, seq);
  return data.buffer.asUint8List();
}

String cameraCanonicalJson(dynamic value) => jsonEncode(_canonicalValue(value));

dynamic _canonicalValue(dynamic value) {
  if (value is Map) {
    final entries =
        value.entries.map((e) => MapEntry(e.key.toString(), e.value)).toList()
          ..sort((a, b) => a.key.compareTo(b.key));
    return <String, dynamic>{
      for (final entry in entries) entry.key: _canonicalValue(entry.value),
    };
  }
  if (value is List) {
    return value.map(_canonicalValue).toList();
  }
  return value;
}

String cameraBase64UrlNoPadEncode(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');

List<int> cameraBase64UrlNoPadDecode(String text) {
  final remainder = text.length % 4;
  final normalized = remainder == 0
      ? text
      : text.padRight(text.length + (4 - remainder), '=');
  return base64Url.decode(normalized);
}
