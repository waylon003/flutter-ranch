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
    bool historical = false,
    required RanchScope scope,
    required String deviceSn,
    required Map<String, dynamic> item,
  }) {
    if (deviceSn.isEmpty || deviceSn.length > 128) {
      throw const FormatException('device_sn must be 1–128 characters');
    }
    _keys(
      item,
      'item',
      const {'record', 'batch_name', 'availability', 'delivery_state'},
      const {'payload_sha256'},
    );
    if (item['delivery_state'] != 'MC_SYNC_PENDING' &&
        item['delivery_state'] != 'MC_SYNC_DELIVERED') {
      throw const FormatException('Invalid delivery_state');
    }
    final record = _map(item['record'], 'record');
    _keys(
      record,
      'record',
      {
        'record_id',
        'batch_id',
        'animal_id',
        'time',
        'measured_at',
        'mode',
        if (!historical) 'source',
        'unit',
        'stats',
        'distribution',
        'complete',
        'requested',
        'captured',
        'analyzed',
        'light',
        'comparison_id',
        'comparison_round',
        'retest_group',
        'retest_number',
      },
      {'elapsed_seconds', if (historical) 'source'},
    );
    final stats = _map(record['stats'], 'record.stats');
    _keys(stats, 'record.stats', const {
      'mean',
      'stddev',
      'cv',
      'minimum',
      'maximum',
      'median',
      'points',
      'bins',
    });
    final distribution = _map(record['distribution'], 'record.distribution');
    _keys(distribution, 'record.distribution', const {'bin_width_um', 'bins'});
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
    for (final key in const [
      'mean',
      'stddev',
      'cv',
      'minimum',
      'maximum',
      'median',
    ]) {
      if (stats[key] is! num || (stats[key] as num) < 0) {
        throw FormatException('record.stats.$key must be non-negative');
      }
    }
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
    final rawUnit = record['unit'];
    if ((rawUnit != 'μm' && rawUnit != 'um') ||
        record['mode'] is! int ||
        (record['mode'] as int) < 0 ||
        (record['mode'] as int) > 2 ||
        (!historical &&
            (record['source'] is! int ||
                (record['source'] as int) < 0 ||
                (record['source'] as int) > 2))) {
      throw const FormatException('Invalid measurement unit, mode, or source');
    }
    final normalizedRecord = rawUnit == 'um'
        ? <String, dynamic>{...record, 'unit': 'μm'}
        : record;
    final time = _string(record['time'], 'record.time');
    final timeMatch = RegExp(
      r'^(\d{4})-(\d{2})-(\d{2}) (\d{2}):(\d{2}):(\d{2})$',
    ).firstMatch(time);
    final timestamp = timeMatch == null
        ? null
        : DateTime.tryParse(time.replaceFirst(' ', 'T'));
    if (timeMatch == null ||
        timestamp == null ||
        timestamp.year != int.parse(timeMatch.group(1)!) ||
        timestamp.month != int.parse(timeMatch.group(2)!) ||
        timestamp.day != int.parse(timeMatch.group(3)!) ||
        timestamp.hour != int.parse(timeMatch.group(4)!) ||
        timestamp.minute != int.parse(timeMatch.group(5)!) ||
        timestamp.second != int.parse(timeMatch.group(6)!)) {
      throw const FormatException('record.time is not a valid local timestamp');
    }
    final measuredAt = record['measured_at'];
    if (measuredAt != null &&
        (measuredAt is! String ||
            !RegExp(r'(?:Z|[+-]\d{2}:\d{2})$').hasMatch(measuredAt) ||
            DateTime.tryParse(measuredAt) == null)) {
      throw const FormatException(
        'record.measured_at must include a valid time zone or be null',
      );
    }
    for (final key in const [
      'requested',
      'captured',
      'analyzed',
      'comparison_round',
      'retest_number',
    ]) {
      _uint32(record[key], 'record.$key');
    }
    final light = record['light'];
    if (light != null && (light is! int || light < 0 || light > 100)) {
      throw const FormatException(
        'record.light must be between 0 and 100 or null',
      );
    }
    if (record['comparison_id'] is! String ||
        (record['comparison_id'] as String).length > 128) {
      throw const FormatException('record.comparison_id is invalid');
    }
    final retestGroup = record['retest_group'];
    if (retestGroup != null &&
        (retestGroup is String &&
                (retestGroup.isEmpty || retestGroup.length > 128) ||
            retestGroup is int && retestGroup < 0 ||
            retestGroup is! String && retestGroup is! int)) {
      throw const FormatException('record.retest_group is invalid');
    }
    final elapsedSeconds = record['elapsed_seconds'];
    if (elapsedSeconds != null &&
        (elapsedSeconds is! num || elapsedSeconds < 0)) {
      throw const FormatException(
        'record.elapsed_seconds must be non-negative or null',
      );
    }
    final availability = _map(item['availability'], 'availability');
    _keys(availability, 'availability', const {
      'details_available',
      'original_count',
    });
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
    final payloadSha256 = item['payload_sha256'];
    if (payloadSha256 != null &&
        (payloadSha256 is! String ||
            !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(payloadSha256))) {
      throw const FormatException(
        'payload_sha256 must be a 64-char hex SHA-256',
      );
    }
    return BoardImport(
      scope: scope,
      deviceSn: deviceSn,
      batchName: batchName,
      recordId: recordId.toLowerCase(),
      sourceBatchId: sourceBatchId,
      animalId: animalId,
      record: normalizedRecord,
      availability: availability,
      payloadSha256: payloadSha256 as String?,
    );
  }

  String get immutablePayload => jsonEncode(_sorted(record));
  static Map<String, dynamic> _map(Object? value, String field) =>
      value is Map<String, dynamic>
      ? value
      : throw FormatException('$field must be an object');
  static void _keys(
    Map<String, dynamic> value,
    String field,
    Set<String> required, [
    Set<String> optional = const {},
  ]) {
    if (!value.keys.toSet().containsAll(required)) {
      throw FormatException('$field is missing required board protocol fields');
    }
  }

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

enum WoolIdentity { tagged, temporary, review }

extension WoolCounts on Iterable<LocalWoolRecord> {
  Set<String> get earTags =>
      where((r) => r.isTagged).map((r) => r.animalId).toSet();
  int get temporaryCount =>
      where((r) => r.identity == WoolIdentity.temporary).length;
}

class LocalWoolRecord {
  int? get source {
    final value = record['source'];
    if (record['animal_id'] != animalId ||
        record['record_id'] != recordId ||
        value is! int ||
        value < 0 ||
        value > 2) {
      return null;
    }
    return value;
  }

  WoolIdentity get identity => switch (source) {
    0 || 1 => WoolIdentity.tagged,
    2 => WoolIdentity.temporary,
    _ => WoolIdentity.review,
  };
  bool get isTagged => identity == WoolIdentity.tagged;
  String get sourceLabel => switch (source) {
    0 => 'scanTag',
    1 => 'manualTag',
    2 => 'temporarySample',
    _ => 'sourceReview',
  };

  // 调用方只传入同一牧场的记录。临时编号本身不构成分组证据。
  bool relatedTo(LocalWoolRecord other) {
    if (recordId == other.recordId || identity != other.identity) return false;
    if (isTagged) return animalId == other.animalId;
    if (identity != WoolIdentity.temporary ||
        reportDeviceKey != other.reportDeviceKey ||
        batchId != other.batchId ||
        reportBatchKey != other.reportBatchKey) {
      return false;
    }
    for (final key in ['retest_group', 'comparison_id']) {
      final a = record[key], b = other.record[key];
      if (a == other.recordId || b == recordId) return true;
      if (a == b &&
          (a is int && a > 0 ||
              a is String && a.trim().isNotEmpty && a != '0')) {
        return true;
      }
    }
    return false;
  }

  const LocalWoolRecord({
    required this.recordId,
    required this.animalId,
    required this.deviceSn,
    required this.batchId,
    required this.batchName,
    required this.record,
    required this.statsBins,
    required this.distributionBins,
    required this.binWidthUm,
    required this.originalCount,
    required this.detailsAvailable,
    this.receivedAt,
    this.cloudBatchId,
    this.archivedDeviceId,
    this.flockId,
    this.currentFlockId,
    this.currentFlockKnown = false,
    this.zoneId,
    this.cloudStatus,
    this.cloudPhotos = const [],
  });
  final String recordId;
  final String animalId;
  final String deviceSn;
  final int batchId;
  final String batchName;
  final Map<String, dynamic> record;
  final List<int> statsBins;
  final List<int> distributionBins;
  final double binWidthUm;
  final int originalCount;
  final bool detailsAvailable;
  final DateTime? receivedAt;
  final String? cloudBatchId;
  final String? archivedDeviceId;
  bool get isArchived => archivedDeviceId != null;
  String get reportDeviceKey =>
      isArchived ? 'archive:$archivedDeviceId' : 'sn:$deviceSn';
  String get reportBatchKey => cloudBatchId == null
      ? '$reportDeviceKey:$batchId'
      : 'batch:$cloudBatchId';
  final String? flockId;
  final String? currentFlockId;
  final bool currentFlockKnown;
  final String? zoneId;
  final String? cloudStatus;
  final List<Map<String, dynamic>> cloudPhotos;
}
