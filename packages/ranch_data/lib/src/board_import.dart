import 'dart:convert';
import 'package:ranch_core/ranch_core.dart';

enum ImportOutcome { inserted, duplicate }

class BoardImport {
  const BoardImport({
    required this.scope,
    required this.deviceSn,
    required this.batchName,
    required this.recordId,
    required this.sourceBatchId,
    required this.animalId,
    required this.record,
    required this.availability,
    this.payloadSha256,
  });
  final RanchScope scope;
  final String deviceSn;
  final String batchName;
  final String recordId;
  final int sourceBatchId;
  final String animalId;
  final Map<String, dynamic> record;
  final Map<String, dynamic> availability;
  final String? payloadSha256;

  factory BoardImport.fromJson({
    required RanchScope scope,
    required String deviceSn,
    required Map<String, dynamic> item,
  }) {
    final record = _map(item['record'], 'record');
    final stats = _map(record['stats'], 'record.stats');
    final distribution = _map(record['distribution'], 'record.distribution');
    final recordId = _string(record['record_id'], 'record.record_id');
    if (!RegExp(
      r'^[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$',
    ).hasMatch(recordId)) {
      throw const FormatException('record_id must be a UUID');
    }
    final animalId = _string(record['animal_id'], 'record.animal_id');
    if (!RegExp(r'^[^\s\x00-\x1f\x7f]{1,64}$').hasMatch(animalId)) {
      throw const FormatException(
        'animal_id must be 1–64 non-whitespace characters',
      );
    }
    final sourceBatchId = _integer(record['batch_id'], 'record.batch_id');
    if (sourceBatchId <= 0) {
      throw const FormatException('batch_id must be positive');
    }
    final points = _uint32(stats['points'], 'record.stats.points');
    final statsBins = _bins(stats['bins'], 31, 'record.stats.bins');
    final distributionBins = _bins(
      distribution['bins'],
      256,
      'record.distribution.bins',
    );
    if (statsBins.fold<int>(0, (sum, value) => sum + value) != points ||
        distributionBins.fold<int>(0, (sum, value) => sum + value) != points) {
      throw const FormatException('Histogram totals must equal stats.points');
    }
    final width = distribution['bin_width_um'];
    if (width is! num ||
        width < 1 ||
        width != width.round() ||
        (width.toInt() & (width.toInt() - 1)) != 0) {
      throw const FormatException('bin_width_um must be a power of two');
    }
    if (record['complete'] != true) {
      throw const FormatException(
        'Incomplete board records cannot be acknowledged',
      );
    }
    final availability = _map(item['availability'], 'availability');
    if (availability['details_available'] is! bool) {
      throw const FormatException(
        'availability.details_available must be boolean',
      );
    }
    final originalCount = _integer(
      availability['original_count'],
      'availability.original_count',
    );
    if (originalCount < 0) {
      throw const FormatException('original_count must be non-negative');
    }
    final batchName = _string(item['batch_name'], 'batch_name');
    if (batchName.isEmpty || batchName.length > 120) {
      throw const FormatException('batch_name must be 1–120 characters');
    }
    return BoardImport(
      scope: scope,
      deviceSn: deviceSn,
      batchName: batchName,
      recordId: recordId.toLowerCase(),
      sourceBatchId: sourceBatchId,
      animalId: animalId,
      record: record,
      availability: availability,
      payloadSha256: item['payload_sha256'] as String?,
    );
  }

  String get immutablePayload => jsonEncode(_sorted(record));
  static Map<String, dynamic> _map(Object? value, String field) =>
      value is Map<String, dynamic>
      ? value
      : throw FormatException('$field must be an object');
  static String _string(Object? value, String field) => value is String
      ? value
      : throw FormatException('$field must be a string');
  static int _integer(Object? value, String field) => value is int && value >= 0
      ? value
      : throw FormatException('$field must be a non-negative integer');
  static int _uint32(Object? value, String field) =>
      value is int && value >= 0 && value <= 0xffffffff
      ? value
      : throw FormatException('$field must be a uint32');
  static List<int> _bins(Object? value, int length, String field) {
    if (value is! List || value.length != length) {
      throw FormatException('$field must contain exactly $length bins');
    }
    return value.map((bin) => _uint32(bin, field)).toList(growable: false);
  }

  static Object? _sorted(Object? value) {
    if (value is Map<String, dynamic>) {
      final keys = value.keys.toList()..sort();
      return {for (final key in keys) key: _sorted(value[key])};
    }
    if (value is List) return value.map(_sorted).toList();
    if (value is num) return value.toDouble();
    return value;
  }
}

class LocalWoolRecord {
  const LocalWoolRecord({
    required this.recordId,
    required this.animalId,
    required this.statsBins,
    required this.distributionBins,
    required this.binWidthUm,
    required this.originalCount,
  });
  final String recordId;
  final String animalId;
  final List<int> statsBins;
  final List<int> distributionBins;
  final double binWidthUm;
  final int originalCount;
}
