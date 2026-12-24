import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/src/field_mutation_sync.dart';

void main() {
  const scope = RanchScope(userId: 'user-a', ranchId: 'ranch-a');

  test('inventory model accepts redacted costs and keeps WHP and ESI days', () {
    final redacted = FarmInventory.fromJson({
      'id': 'feed-a',
      'name': 'Hay',
      'category': 'FEED',
      'remaining_qty': 42.5,
      'unit': 'kg',
      'meat_whp_days': 0,
      'esi_days': 2,
    });
    expect(redacted.costPerUnit, isNull);
    expect(redacted.isFeed, isTrue);
    expect(redacted.esiDays, 2);
    final visible = FarmInventory.fromJson({
      'id': 'medicine-a',
      'name': 'Drench',
      'category': 'LIVESTOCK_TREATMENT',
      'remaining_qty': 8,
      'unit': 'L',
      'cost_per_unit': 50,
      'meat_whp_days': 14,
      'esi_days': 21,
    });
    expect(visible.costPerUnit, 50);
    expect(visible.meatWhpDays, 14);
  });

  test(
    'offline inventory application replays stable client UUID once',
    () async {
      final database = RanchDatabase.memory();
      addTearDown(database.close);
      final requests = <http.Request>[];
      final client = CloudHttpClient(
        Uri.parse('https://api.example.test'),
        credentials: const CloudCredential('access'),
        transport: MockClient((request) async {
          requests.add(request);
          return http.Response('{}', 201);
        }),
      );
      addTearDown(client.close);
      final media = SignedMediaTransport(
        transport: MockClient((_) async => http.Response('', 200)),
      );
      addTearDown(media.close);
      const uuid = 'stable-inventory-client-uuid';
      await database.queueFieldMutation(
        scope,
        mutationId: 'inventory-queue-a',
        kind: 'livestock_movement',
        targetId: 'inventory-a',
        clientUuid: uuid,
        payload: const {
          'operation': 'inventory_apply',
          'client_uuid': uuid,
          'target_type': 'FLOCK',
          'target_id': 'flock-a',
          'applied_date': '2026-12-24',
          'quantity_used': 2.5,
        },
      );
      final sync = RanchFieldMutationSync(database, client, media);
      await sync.sync(scope);
      await sync.sync(scope);
      expect(requests, hasLength(1));
      expect(
        requests.single.url.path,
        '/api/v2/ranches/ranch-a/inventories/inventory-a/apply',
      );
      expect(jsonDecode(requests.single.body)['client_uuid'], uuid);
      expect(
        (await database.fieldMutationHistory(scope)).single.status,
        'synced',
      );
    },
  );

  test(
    '409 insufficient stock is stored as a visible queue conflict reason',
    () async {
      final database = RanchDatabase.memory();
      addTearDown(database.close);
      final client = CloudHttpClient(
        Uri.parse('https://api.example.test'),
        credentials: const CloudCredential('access'),
        transport: MockClient(
          (_) async =>
              http.Response(jsonEncode({'code': 'INSUFFICIENT_STOCK'}), 409),
        ),
      );
      addTearDown(client.close);
      final media = SignedMediaTransport(
        transport: MockClient((_) async => http.Response('', 200)),
      );
      addTearDown(media.close);
      await database.queueFieldMutation(
        scope,
        mutationId: 'inventory-conflict-a',
        kind: 'livestock_movement',
        targetId: 'inventory-a',
        clientUuid: 'inventory-conflict-client',
        payload: const {
          'operation': 'inventory_apply',
          'client_uuid': 'inventory-conflict-client',
          'target_type': 'ZONE',
          'target_id': 'zone-a',
          'applied_date': '2026-12-24',
          'quantity_used': 200,
        },
      );
      await RanchFieldMutationSync(database, client, media).sync(scope);
      final row = (await database.fieldMutationHistory(scope)).single;
      expect(row.status, 'failed');
      expect(row.errorCode, 'INSUFFICIENT_STOCK');
    },
  );
}
