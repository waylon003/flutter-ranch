import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/src/field_mutation_sync.dart';

void main() {
  const scope = RanchScope(userId: 'user-a', ranchId: 'ranch-a');

  test('offline flock movement replays through scoped v2 endpoint', () async {
    final database = RanchDatabase.memory();
    addTearDown(database.close);
    final requests = <http.Request>[];
    final client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('access'),
      transport: MockClient((request) async {
        requests.add(request);
        return http.Response('{}', 200);
      }),
    );
    addTearDown(client.close);
    final media = SignedMediaTransport(
      transport: MockClient((_) async => http.Response('', 200)),
    );
    addTearDown(media.close);
    await database.queueFieldMutation(
      scope,
      mutationId: 'mutation-a',
      kind: 'livestock_movement',
      targetId: 'flock-a',
      clientUuid: 'stable-client-uuid',
      payload: const {
        'client_uuid': 'stable-client-uuid',
        'event_type': 'BIRTH',
        'headcount_delta': 3,
      },
    );
    await RanchFieldMutationSync(database, client, media).sync(scope);
    expect(
      requests.single.url.path,
      '/api/v2/ranches/ranch-a/flocks/flock-a/movements',
    );
    expect(
      jsonDecode(requests.single.body)['client_uuid'],
      'stable-client-uuid',
    );
    expect(
      (await database.fieldMutationHistory(scope)).single.status,
      'synced',
    );
  });

  test('queued asset issue uploads the private photo before reporting', () async {
    final database = RanchDatabase.memory();
    addTearDown(database.close);
    final temp = await Directory.systemTemp.createTemp('ranch-field-photo-');
    addTearDown(() => temp.delete(recursive: true));
    final photo = File('${temp.path}/fault.jpg');
    await photo.writeAsBytes([1, 2, 3, 4, 5]);
    final calls = <String>[];
    final client = CloudHttpClient(
      Uri.parse('https://api.example.test'),
      credentials: const CloudCredential('access'),
      transport: MockClient((request) async {
        calls.add(request.url.path);
        if (request.url.path.endsWith('/photo-uploads')) {
          return http.Response(
            jsonEncode({
              'upload_id': 'photo-upload-id',
              'upload_url': 'https://storage.example.test/staging',
              'method': 'PUT',
              'headers': {'Content-Type': 'image/jpeg'},
              'completion_token': 'signed-completion-token',
            }),
            201,
          );
        }
        if (request.url.path.endsWith('/complete')) {
          return http.Response(
            jsonEncode({
              'photo_id': 'photo-id',
              'object_key': 'verified/fixed-assets/asset-a/photo-id',
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/report-issue')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['client_uuid'], 'stable-issue-id');
          expect(body['photos'], ['verified/fixed-assets/asset-a/photo-id']);
          return http.Response('{}', 200);
        }
        fail('Unexpected request ${request.url.path}');
      }),
    );
    addTearDown(client.close);
    final media = SignedMediaTransport(
      transport: MockClient((request) async {
        expect(request.url.host, 'storage.example.test');
        expect(request.headers.containsKey('authorization'), isFalse);
        expect(request.bodyBytes, [1, 2, 3, 4, 5]);
        return http.Response('', 200);
      }),
    );
    addTearDown(media.close);
    await database.queueFieldMutation(
      scope,
      mutationId: 'issue-queue-id',
      kind: 'fixed_asset_issue',
      targetId: 'asset-a',
      clientUuid: 'stable-issue-id',
      payload: const {
        'version': 1,
        'client_uuid': 'stable-issue-id',
        'notes': 'Flat tyre',
      },
      photoPaths: [photo.path],
    );
    await RanchFieldMutationSync(database, client, media).sync(scope);
    expect(calls, [
      '/api/v2/ranches/ranch-a/fixed-assets/asset-a/photo-uploads',
      '/api/v2/ranches/ranch-a/fixed-assets/asset-a/photo-uploads/photo-upload-id/complete',
      '/api/v2/ranches/ranch-a/fixed-assets/asset-a/report-issue',
    ]);
    expect(
      (await database.fieldMutationHistory(scope)).single.status,
      'synced',
    );
    expect(await photo.exists(), isFalse);
  });
}
