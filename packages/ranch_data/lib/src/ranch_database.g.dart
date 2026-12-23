// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'ranch_database.dart';

// ignore_for_file: type=lint
class $ContractCacheTable extends ContractCache
    with TableInfo<$ContractCacheTable, ContractCacheData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ContractCacheTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _accountIdMeta = const VerificationMeta(
    'accountId',
  );
  @override
  late final GeneratedColumn<String> accountId = GeneratedColumn<String>(
    'account_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _ranchIdMeta = const VerificationMeta(
    'ranchId',
  );
  @override
  late final GeneratedColumn<String> ranchId = GeneratedColumn<String>(
    'ranch_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _cacheKeyMeta = const VerificationMeta(
    'cacheKey',
  );
  @override
  late final GeneratedColumn<String> cacheKey = GeneratedColumn<String>(
    'cache_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _jsonMeta = const VerificationMeta('json');
  @override
  late final GeneratedColumn<String> json = GeneratedColumn<String>(
    'json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _cachedAtMeta = const VerificationMeta(
    'cachedAt',
  );
  @override
  late final GeneratedColumn<DateTime> cachedAt = GeneratedColumn<DateTime>(
    'cached_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    accountId,
    ranchId,
    cacheKey,
    json,
    cachedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'contract_cache';
  @override
  VerificationContext validateIntegrity(
    Insertable<ContractCacheData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('account_id')) {
      context.handle(
        _accountIdMeta,
        accountId.isAcceptableOrUnknown(data['account_id']!, _accountIdMeta),
      );
    } else if (isInserting) {
      context.missing(_accountIdMeta);
    }
    if (data.containsKey('ranch_id')) {
      context.handle(
        _ranchIdMeta,
        ranchId.isAcceptableOrUnknown(data['ranch_id']!, _ranchIdMeta),
      );
    } else if (isInserting) {
      context.missing(_ranchIdMeta);
    }
    if (data.containsKey('cache_key')) {
      context.handle(
        _cacheKeyMeta,
        cacheKey.isAcceptableOrUnknown(data['cache_key']!, _cacheKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_cacheKeyMeta);
    }
    if (data.containsKey('json')) {
      context.handle(
        _jsonMeta,
        json.isAcceptableOrUnknown(data['json']!, _jsonMeta),
      );
    } else if (isInserting) {
      context.missing(_jsonMeta);
    }
    if (data.containsKey('cached_at')) {
      context.handle(
        _cachedAtMeta,
        cachedAt.isAcceptableOrUnknown(data['cached_at']!, _cachedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_cachedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {accountId, ranchId, cacheKey};
  @override
  ContractCacheData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ContractCacheData(
      accountId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}account_id'],
      )!,
      ranchId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}ranch_id'],
      )!,
      cacheKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}cache_key'],
      )!,
      json: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}json'],
      )!,
      cachedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}cached_at'],
      )!,
    );
  }

  @override
  $ContractCacheTable createAlias(String alias) {
    return $ContractCacheTable(attachedDatabase, alias);
  }
}

class ContractCacheData extends DataClass
    implements Insertable<ContractCacheData> {
  final String accountId;
  final String ranchId;
  final String cacheKey;
  final String json;
  final DateTime cachedAt;
  const ContractCacheData({
    required this.accountId,
    required this.ranchId,
    required this.cacheKey,
    required this.json,
    required this.cachedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['account_id'] = Variable<String>(accountId);
    map['ranch_id'] = Variable<String>(ranchId);
    map['cache_key'] = Variable<String>(cacheKey);
    map['json'] = Variable<String>(json);
    map['cached_at'] = Variable<DateTime>(cachedAt);
    return map;
  }

  ContractCacheCompanion toCompanion(bool nullToAbsent) {
    return ContractCacheCompanion(
      accountId: Value(accountId),
      ranchId: Value(ranchId),
      cacheKey: Value(cacheKey),
      json: Value(json),
      cachedAt: Value(cachedAt),
    );
  }

  factory ContractCacheData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ContractCacheData(
      accountId: serializer.fromJson<String>(json['accountId']),
      ranchId: serializer.fromJson<String>(json['ranchId']),
      cacheKey: serializer.fromJson<String>(json['cacheKey']),
      json: serializer.fromJson<String>(json['json']),
      cachedAt: serializer.fromJson<DateTime>(json['cachedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'accountId': serializer.toJson<String>(accountId),
      'ranchId': serializer.toJson<String>(ranchId),
      'cacheKey': serializer.toJson<String>(cacheKey),
      'json': serializer.toJson<String>(json),
      'cachedAt': serializer.toJson<DateTime>(cachedAt),
    };
  }

  ContractCacheData copyWith({
    String? accountId,
    String? ranchId,
    String? cacheKey,
    String? json,
    DateTime? cachedAt,
  }) => ContractCacheData(
    accountId: accountId ?? this.accountId,
    ranchId: ranchId ?? this.ranchId,
    cacheKey: cacheKey ?? this.cacheKey,
    json: json ?? this.json,
    cachedAt: cachedAt ?? this.cachedAt,
  );
  ContractCacheData copyWithCompanion(ContractCacheCompanion data) {
    return ContractCacheData(
      accountId: data.accountId.present ? data.accountId.value : this.accountId,
      ranchId: data.ranchId.present ? data.ranchId.value : this.ranchId,
      cacheKey: data.cacheKey.present ? data.cacheKey.value : this.cacheKey,
      json: data.json.present ? data.json.value : this.json,
      cachedAt: data.cachedAt.present ? data.cachedAt.value : this.cachedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ContractCacheData(')
          ..write('accountId: $accountId, ')
          ..write('ranchId: $ranchId, ')
          ..write('cacheKey: $cacheKey, ')
          ..write('json: $json, ')
          ..write('cachedAt: $cachedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(accountId, ranchId, cacheKey, json, cachedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ContractCacheData &&
          other.accountId == this.accountId &&
          other.ranchId == this.ranchId &&
          other.cacheKey == this.cacheKey &&
          other.json == this.json &&
          other.cachedAt == this.cachedAt);
}

class ContractCacheCompanion extends UpdateCompanion<ContractCacheData> {
  final Value<String> accountId;
  final Value<String> ranchId;
  final Value<String> cacheKey;
  final Value<String> json;
  final Value<DateTime> cachedAt;
  final Value<int> rowid;
  const ContractCacheCompanion({
    this.accountId = const Value.absent(),
    this.ranchId = const Value.absent(),
    this.cacheKey = const Value.absent(),
    this.json = const Value.absent(),
    this.cachedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ContractCacheCompanion.insert({
    required String accountId,
    required String ranchId,
    required String cacheKey,
    required String json,
    required DateTime cachedAt,
    this.rowid = const Value.absent(),
  }) : accountId = Value(accountId),
       ranchId = Value(ranchId),
       cacheKey = Value(cacheKey),
       json = Value(json),
       cachedAt = Value(cachedAt);
  static Insertable<ContractCacheData> custom({
    Expression<String>? accountId,
    Expression<String>? ranchId,
    Expression<String>? cacheKey,
    Expression<String>? json,
    Expression<DateTime>? cachedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (accountId != null) 'account_id': accountId,
      if (ranchId != null) 'ranch_id': ranchId,
      if (cacheKey != null) 'cache_key': cacheKey,
      if (json != null) 'json': json,
      if (cachedAt != null) 'cached_at': cachedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ContractCacheCompanion copyWith({
    Value<String>? accountId,
    Value<String>? ranchId,
    Value<String>? cacheKey,
    Value<String>? json,
    Value<DateTime>? cachedAt,
    Value<int>? rowid,
  }) {
    return ContractCacheCompanion(
      accountId: accountId ?? this.accountId,
      ranchId: ranchId ?? this.ranchId,
      cacheKey: cacheKey ?? this.cacheKey,
      json: json ?? this.json,
      cachedAt: cachedAt ?? this.cachedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (accountId.present) {
      map['account_id'] = Variable<String>(accountId.value);
    }
    if (ranchId.present) {
      map['ranch_id'] = Variable<String>(ranchId.value);
    }
    if (cacheKey.present) {
      map['cache_key'] = Variable<String>(cacheKey.value);
    }
    if (json.present) {
      map['json'] = Variable<String>(json.value);
    }
    if (cachedAt.present) {
      map['cached_at'] = Variable<DateTime>(cachedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ContractCacheCompanion(')
          ..write('accountId: $accountId, ')
          ..write('ranchId: $ranchId, ')
          ..write('cacheKey: $cacheKey, ')
          ..write('json: $json, ')
          ..write('cachedAt: $cachedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $LocalZonesTable extends LocalZones
    with TableInfo<$LocalZonesTable, LocalZone> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $LocalZonesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _accountIdMeta = const VerificationMeta(
    'accountId',
  );
  @override
  late final GeneratedColumn<String> accountId = GeneratedColumn<String>(
    'account_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _ranchIdMeta = const VerificationMeta(
    'ranchId',
  );
  @override
  late final GeneratedColumn<String> ranchId = GeneratedColumn<String>(
    'ranch_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _zoneIdMeta = const VerificationMeta('zoneId');
  @override
  late final GeneratedColumn<String> zoneId = GeneratedColumn<String>(
    'zone_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _boundaryGeoJsonMeta = const VerificationMeta(
    'boundaryGeoJson',
  );
  @override
  late final GeneratedColumn<String> boundaryGeoJson = GeneratedColumn<String>(
    'boundary_geo_json',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _versionMeta = const VerificationMeta(
    'version',
  );
  @override
  late final GeneratedColumn<int> version = GeneratedColumn<int>(
    'version',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    accountId,
    ranchId,
    zoneId,
    name,
    boundaryGeoJson,
    version,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'local_zones';
  @override
  VerificationContext validateIntegrity(
    Insertable<LocalZone> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('account_id')) {
      context.handle(
        _accountIdMeta,
        accountId.isAcceptableOrUnknown(data['account_id']!, _accountIdMeta),
      );
    } else if (isInserting) {
      context.missing(_accountIdMeta);
    }
    if (data.containsKey('ranch_id')) {
      context.handle(
        _ranchIdMeta,
        ranchId.isAcceptableOrUnknown(data['ranch_id']!, _ranchIdMeta),
      );
    } else if (isInserting) {
      context.missing(_ranchIdMeta);
    }
    if (data.containsKey('zone_id')) {
      context.handle(
        _zoneIdMeta,
        zoneId.isAcceptableOrUnknown(data['zone_id']!, _zoneIdMeta),
      );
    } else if (isInserting) {
      context.missing(_zoneIdMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('boundary_geo_json')) {
      context.handle(
        _boundaryGeoJsonMeta,
        boundaryGeoJson.isAcceptableOrUnknown(
          data['boundary_geo_json']!,
          _boundaryGeoJsonMeta,
        ),
      );
    }
    if (data.containsKey('version')) {
      context.handle(
        _versionMeta,
        version.isAcceptableOrUnknown(data['version']!, _versionMeta),
      );
    } else if (isInserting) {
      context.missing(_versionMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {accountId, ranchId, zoneId};
  @override
  LocalZone map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LocalZone(
      accountId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}account_id'],
      )!,
      ranchId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}ranch_id'],
      )!,
      zoneId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}zone_id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      boundaryGeoJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}boundary_geo_json'],
      ),
      version: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}version'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $LocalZonesTable createAlias(String alias) {
    return $LocalZonesTable(attachedDatabase, alias);
  }
}

class LocalZone extends DataClass implements Insertable<LocalZone> {
  final String accountId;
  final String ranchId;
  final String zoneId;
  final String name;
  final String? boundaryGeoJson;
  final int version;
  final DateTime updatedAt;
  const LocalZone({
    required this.accountId,
    required this.ranchId,
    required this.zoneId,
    required this.name,
    this.boundaryGeoJson,
    required this.version,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['account_id'] = Variable<String>(accountId);
    map['ranch_id'] = Variable<String>(ranchId);
    map['zone_id'] = Variable<String>(zoneId);
    map['name'] = Variable<String>(name);
    if (!nullToAbsent || boundaryGeoJson != null) {
      map['boundary_geo_json'] = Variable<String>(boundaryGeoJson);
    }
    map['version'] = Variable<int>(version);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  LocalZonesCompanion toCompanion(bool nullToAbsent) {
    return LocalZonesCompanion(
      accountId: Value(accountId),
      ranchId: Value(ranchId),
      zoneId: Value(zoneId),
      name: Value(name),
      boundaryGeoJson: boundaryGeoJson == null && nullToAbsent
          ? const Value.absent()
          : Value(boundaryGeoJson),
      version: Value(version),
      updatedAt: Value(updatedAt),
    );
  }

  factory LocalZone.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LocalZone(
      accountId: serializer.fromJson<String>(json['accountId']),
      ranchId: serializer.fromJson<String>(json['ranchId']),
      zoneId: serializer.fromJson<String>(json['zoneId']),
      name: serializer.fromJson<String>(json['name']),
      boundaryGeoJson: serializer.fromJson<String?>(json['boundaryGeoJson']),
      version: serializer.fromJson<int>(json['version']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'accountId': serializer.toJson<String>(accountId),
      'ranchId': serializer.toJson<String>(ranchId),
      'zoneId': serializer.toJson<String>(zoneId),
      'name': serializer.toJson<String>(name),
      'boundaryGeoJson': serializer.toJson<String?>(boundaryGeoJson),
      'version': serializer.toJson<int>(version),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  LocalZone copyWith({
    String? accountId,
    String? ranchId,
    String? zoneId,
    String? name,
    Value<String?> boundaryGeoJson = const Value.absent(),
    int? version,
    DateTime? updatedAt,
  }) => LocalZone(
    accountId: accountId ?? this.accountId,
    ranchId: ranchId ?? this.ranchId,
    zoneId: zoneId ?? this.zoneId,
    name: name ?? this.name,
    boundaryGeoJson: boundaryGeoJson.present
        ? boundaryGeoJson.value
        : this.boundaryGeoJson,
    version: version ?? this.version,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  LocalZone copyWithCompanion(LocalZonesCompanion data) {
    return LocalZone(
      accountId: data.accountId.present ? data.accountId.value : this.accountId,
      ranchId: data.ranchId.present ? data.ranchId.value : this.ranchId,
      zoneId: data.zoneId.present ? data.zoneId.value : this.zoneId,
      name: data.name.present ? data.name.value : this.name,
      boundaryGeoJson: data.boundaryGeoJson.present
          ? data.boundaryGeoJson.value
          : this.boundaryGeoJson,
      version: data.version.present ? data.version.value : this.version,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LocalZone(')
          ..write('accountId: $accountId, ')
          ..write('ranchId: $ranchId, ')
          ..write('zoneId: $zoneId, ')
          ..write('name: $name, ')
          ..write('boundaryGeoJson: $boundaryGeoJson, ')
          ..write('version: $version, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    accountId,
    ranchId,
    zoneId,
    name,
    boundaryGeoJson,
    version,
    updatedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LocalZone &&
          other.accountId == this.accountId &&
          other.ranchId == this.ranchId &&
          other.zoneId == this.zoneId &&
          other.name == this.name &&
          other.boundaryGeoJson == this.boundaryGeoJson &&
          other.version == this.version &&
          other.updatedAt == this.updatedAt);
}

class LocalZonesCompanion extends UpdateCompanion<LocalZone> {
  final Value<String> accountId;
  final Value<String> ranchId;
  final Value<String> zoneId;
  final Value<String> name;
  final Value<String?> boundaryGeoJson;
  final Value<int> version;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const LocalZonesCompanion({
    this.accountId = const Value.absent(),
    this.ranchId = const Value.absent(),
    this.zoneId = const Value.absent(),
    this.name = const Value.absent(),
    this.boundaryGeoJson = const Value.absent(),
    this.version = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  LocalZonesCompanion.insert({
    required String accountId,
    required String ranchId,
    required String zoneId,
    required String name,
    this.boundaryGeoJson = const Value.absent(),
    required int version,
    required DateTime updatedAt,
    this.rowid = const Value.absent(),
  }) : accountId = Value(accountId),
       ranchId = Value(ranchId),
       zoneId = Value(zoneId),
       name = Value(name),
       version = Value(version),
       updatedAt = Value(updatedAt);
  static Insertable<LocalZone> custom({
    Expression<String>? accountId,
    Expression<String>? ranchId,
    Expression<String>? zoneId,
    Expression<String>? name,
    Expression<String>? boundaryGeoJson,
    Expression<int>? version,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (accountId != null) 'account_id': accountId,
      if (ranchId != null) 'ranch_id': ranchId,
      if (zoneId != null) 'zone_id': zoneId,
      if (name != null) 'name': name,
      if (boundaryGeoJson != null) 'boundary_geo_json': boundaryGeoJson,
      if (version != null) 'version': version,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  LocalZonesCompanion copyWith({
    Value<String>? accountId,
    Value<String>? ranchId,
    Value<String>? zoneId,
    Value<String>? name,
    Value<String?>? boundaryGeoJson,
    Value<int>? version,
    Value<DateTime>? updatedAt,
    Value<int>? rowid,
  }) {
    return LocalZonesCompanion(
      accountId: accountId ?? this.accountId,
      ranchId: ranchId ?? this.ranchId,
      zoneId: zoneId ?? this.zoneId,
      name: name ?? this.name,
      boundaryGeoJson: boundaryGeoJson ?? this.boundaryGeoJson,
      version: version ?? this.version,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (accountId.present) {
      map['account_id'] = Variable<String>(accountId.value);
    }
    if (ranchId.present) {
      map['ranch_id'] = Variable<String>(ranchId.value);
    }
    if (zoneId.present) {
      map['zone_id'] = Variable<String>(zoneId.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (boundaryGeoJson.present) {
      map['boundary_geo_json'] = Variable<String>(boundaryGeoJson.value);
    }
    if (version.present) {
      map['version'] = Variable<int>(version.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LocalZonesCompanion(')
          ..write('accountId: $accountId, ')
          ..write('ranchId: $ranchId, ')
          ..write('zoneId: $zoneId, ')
          ..write('name: $name, ')
          ..write('boundaryGeoJson: $boundaryGeoJson, ')
          ..write('version: $version, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $LocalFlocksTable extends LocalFlocks
    with TableInfo<$LocalFlocksTable, LocalFlock> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $LocalFlocksTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _accountIdMeta = const VerificationMeta(
    'accountId',
  );
  @override
  late final GeneratedColumn<String> accountId = GeneratedColumn<String>(
    'account_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _ranchIdMeta = const VerificationMeta(
    'ranchId',
  );
  @override
  late final GeneratedColumn<String> ranchId = GeneratedColumn<String>(
    'ranch_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _flockIdMeta = const VerificationMeta(
    'flockId',
  );
  @override
  late final GeneratedColumn<String> flockId = GeneratedColumn<String>(
    'flock_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _numberMeta = const VerificationMeta('number');
  @override
  late final GeneratedColumn<String> number = GeneratedColumn<String>(
    'number',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _flockTypeMeta = const VerificationMeta(
    'flockType',
  );
  @override
  late final GeneratedColumn<String> flockType = GeneratedColumn<String>(
    'flock_type',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _breedMeta = const VerificationMeta('breed');
  @override
  late final GeneratedColumn<String> breed = GeneratedColumn<String>(
    'breed',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _zoneIdMeta = const VerificationMeta('zoneId');
  @override
  late final GeneratedColumn<String> zoneId = GeneratedColumn<String>(
    'zone_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _quantityMeta = const VerificationMeta(
    'quantity',
  );
  @override
  late final GeneratedColumn<int> quantity = GeneratedColumn<int>(
    'quantity',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _healthStatusMeta = const VerificationMeta(
    'healthStatus',
  );
  @override
  late final GeneratedColumn<String> healthStatus = GeneratedColumn<String>(
    'health_status',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _versionMeta = const VerificationMeta(
    'version',
  );
  @override
  late final GeneratedColumn<int> version = GeneratedColumn<int>(
    'version',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    accountId,
    ranchId,
    flockId,
    number,
    name,
    flockType,
    breed,
    zoneId,
    quantity,
    healthStatus,
    status,
    version,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'local_flocks';
  @override
  VerificationContext validateIntegrity(
    Insertable<LocalFlock> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('account_id')) {
      context.handle(
        _accountIdMeta,
        accountId.isAcceptableOrUnknown(data['account_id']!, _accountIdMeta),
      );
    } else if (isInserting) {
      context.missing(_accountIdMeta);
    }
    if (data.containsKey('ranch_id')) {
      context.handle(
        _ranchIdMeta,
        ranchId.isAcceptableOrUnknown(data['ranch_id']!, _ranchIdMeta),
      );
    } else if (isInserting) {
      context.missing(_ranchIdMeta);
    }
    if (data.containsKey('flock_id')) {
      context.handle(
        _flockIdMeta,
        flockId.isAcceptableOrUnknown(data['flock_id']!, _flockIdMeta),
      );
    } else if (isInserting) {
      context.missing(_flockIdMeta);
    }
    if (data.containsKey('number')) {
      context.handle(
        _numberMeta,
        number.isAcceptableOrUnknown(data['number']!, _numberMeta),
      );
    } else if (isInserting) {
      context.missing(_numberMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('flock_type')) {
      context.handle(
        _flockTypeMeta,
        flockType.isAcceptableOrUnknown(data['flock_type']!, _flockTypeMeta),
      );
    }
    if (data.containsKey('breed')) {
      context.handle(
        _breedMeta,
        breed.isAcceptableOrUnknown(data['breed']!, _breedMeta),
      );
    }
    if (data.containsKey('zone_id')) {
      context.handle(
        _zoneIdMeta,
        zoneId.isAcceptableOrUnknown(data['zone_id']!, _zoneIdMeta),
      );
    }
    if (data.containsKey('quantity')) {
      context.handle(
        _quantityMeta,
        quantity.isAcceptableOrUnknown(data['quantity']!, _quantityMeta),
      );
    }
    if (data.containsKey('health_status')) {
      context.handle(
        _healthStatusMeta,
        healthStatus.isAcceptableOrUnknown(
          data['health_status']!,
          _healthStatusMeta,
        ),
      );
    }
    if (data.containsKey('status')) {
      context.handle(
        _statusMeta,
        status.isAcceptableOrUnknown(data['status']!, _statusMeta),
      );
    } else if (isInserting) {
      context.missing(_statusMeta);
    }
    if (data.containsKey('version')) {
      context.handle(
        _versionMeta,
        version.isAcceptableOrUnknown(data['version']!, _versionMeta),
      );
    } else if (isInserting) {
      context.missing(_versionMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {accountId, ranchId, flockId};
  @override
  LocalFlock map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LocalFlock(
      accountId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}account_id'],
      )!,
      ranchId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}ranch_id'],
      )!,
      flockId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}flock_id'],
      )!,
      number: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}number'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      flockType: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}flock_type'],
      ),
      breed: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}breed'],
      ),
      zoneId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}zone_id'],
      ),
      quantity: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}quantity'],
      ),
      healthStatus: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}health_status'],
      ),
      status: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}status'],
      )!,
      version: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}version'],
      )!,
    );
  }

  @override
  $LocalFlocksTable createAlias(String alias) {
    return $LocalFlocksTable(attachedDatabase, alias);
  }
}

class LocalFlock extends DataClass implements Insertable<LocalFlock> {
  final String accountId;
  final String ranchId;
  final String flockId;
  final String number;
  final String name;
  final String? flockType;
  final String? breed;
  final String? zoneId;
  final int? quantity;
  final String? healthStatus;
  final String status;
  final int version;
  const LocalFlock({
    required this.accountId,
    required this.ranchId,
    required this.flockId,
    required this.number,
    required this.name,
    this.flockType,
    this.breed,
    this.zoneId,
    this.quantity,
    this.healthStatus,
    required this.status,
    required this.version,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['account_id'] = Variable<String>(accountId);
    map['ranch_id'] = Variable<String>(ranchId);
    map['flock_id'] = Variable<String>(flockId);
    map['number'] = Variable<String>(number);
    map['name'] = Variable<String>(name);
    if (!nullToAbsent || flockType != null) {
      map['flock_type'] = Variable<String>(flockType);
    }
    if (!nullToAbsent || breed != null) {
      map['breed'] = Variable<String>(breed);
    }
    if (!nullToAbsent || zoneId != null) {
      map['zone_id'] = Variable<String>(zoneId);
    }
    if (!nullToAbsent || quantity != null) {
      map['quantity'] = Variable<int>(quantity);
    }
    if (!nullToAbsent || healthStatus != null) {
      map['health_status'] = Variable<String>(healthStatus);
    }
    map['status'] = Variable<String>(status);
    map['version'] = Variable<int>(version);
    return map;
  }

  LocalFlocksCompanion toCompanion(bool nullToAbsent) {
    return LocalFlocksCompanion(
      accountId: Value(accountId),
      ranchId: Value(ranchId),
      flockId: Value(flockId),
      number: Value(number),
      name: Value(name),
      flockType: flockType == null && nullToAbsent
          ? const Value.absent()
          : Value(flockType),
      breed: breed == null && nullToAbsent
          ? const Value.absent()
          : Value(breed),
      zoneId: zoneId == null && nullToAbsent
          ? const Value.absent()
          : Value(zoneId),
      quantity: quantity == null && nullToAbsent
          ? const Value.absent()
          : Value(quantity),
      healthStatus: healthStatus == null && nullToAbsent
          ? const Value.absent()
          : Value(healthStatus),
      status: Value(status),
      version: Value(version),
    );
  }

  factory LocalFlock.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LocalFlock(
      accountId: serializer.fromJson<String>(json['accountId']),
      ranchId: serializer.fromJson<String>(json['ranchId']),
      flockId: serializer.fromJson<String>(json['flockId']),
      number: serializer.fromJson<String>(json['number']),
      name: serializer.fromJson<String>(json['name']),
      flockType: serializer.fromJson<String?>(json['flockType']),
      breed: serializer.fromJson<String?>(json['breed']),
      zoneId: serializer.fromJson<String?>(json['zoneId']),
      quantity: serializer.fromJson<int?>(json['quantity']),
      healthStatus: serializer.fromJson<String?>(json['healthStatus']),
      status: serializer.fromJson<String>(json['status']),
      version: serializer.fromJson<int>(json['version']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'accountId': serializer.toJson<String>(accountId),
      'ranchId': serializer.toJson<String>(ranchId),
      'flockId': serializer.toJson<String>(flockId),
      'number': serializer.toJson<String>(number),
      'name': serializer.toJson<String>(name),
      'flockType': serializer.toJson<String?>(flockType),
      'breed': serializer.toJson<String?>(breed),
      'zoneId': serializer.toJson<String?>(zoneId),
      'quantity': serializer.toJson<int?>(quantity),
      'healthStatus': serializer.toJson<String?>(healthStatus),
      'status': serializer.toJson<String>(status),
      'version': serializer.toJson<int>(version),
    };
  }

  LocalFlock copyWith({
    String? accountId,
    String? ranchId,
    String? flockId,
    String? number,
    String? name,
    Value<String?> flockType = const Value.absent(),
    Value<String?> breed = const Value.absent(),
    Value<String?> zoneId = const Value.absent(),
    Value<int?> quantity = const Value.absent(),
    Value<String?> healthStatus = const Value.absent(),
    String? status,
    int? version,
  }) => LocalFlock(
    accountId: accountId ?? this.accountId,
    ranchId: ranchId ?? this.ranchId,
    flockId: flockId ?? this.flockId,
    number: number ?? this.number,
    name: name ?? this.name,
    flockType: flockType.present ? flockType.value : this.flockType,
    breed: breed.present ? breed.value : this.breed,
    zoneId: zoneId.present ? zoneId.value : this.zoneId,
    quantity: quantity.present ? quantity.value : this.quantity,
    healthStatus: healthStatus.present ? healthStatus.value : this.healthStatus,
    status: status ?? this.status,
    version: version ?? this.version,
  );
  LocalFlock copyWithCompanion(LocalFlocksCompanion data) {
    return LocalFlock(
      accountId: data.accountId.present ? data.accountId.value : this.accountId,
      ranchId: data.ranchId.present ? data.ranchId.value : this.ranchId,
      flockId: data.flockId.present ? data.flockId.value : this.flockId,
      number: data.number.present ? data.number.value : this.number,
      name: data.name.present ? data.name.value : this.name,
      flockType: data.flockType.present ? data.flockType.value : this.flockType,
      breed: data.breed.present ? data.breed.value : this.breed,
      zoneId: data.zoneId.present ? data.zoneId.value : this.zoneId,
      quantity: data.quantity.present ? data.quantity.value : this.quantity,
      healthStatus: data.healthStatus.present
          ? data.healthStatus.value
          : this.healthStatus,
      status: data.status.present ? data.status.value : this.status,
      version: data.version.present ? data.version.value : this.version,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LocalFlock(')
          ..write('accountId: $accountId, ')
          ..write('ranchId: $ranchId, ')
          ..write('flockId: $flockId, ')
          ..write('number: $number, ')
          ..write('name: $name, ')
          ..write('flockType: $flockType, ')
          ..write('breed: $breed, ')
          ..write('zoneId: $zoneId, ')
          ..write('quantity: $quantity, ')
          ..write('healthStatus: $healthStatus, ')
          ..write('status: $status, ')
          ..write('version: $version')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    accountId,
    ranchId,
    flockId,
    number,
    name,
    flockType,
    breed,
    zoneId,
    quantity,
    healthStatus,
    status,
    version,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LocalFlock &&
          other.accountId == this.accountId &&
          other.ranchId == this.ranchId &&
          other.flockId == this.flockId &&
          other.number == this.number &&
          other.name == this.name &&
          other.flockType == this.flockType &&
          other.breed == this.breed &&
          other.zoneId == this.zoneId &&
          other.quantity == this.quantity &&
          other.healthStatus == this.healthStatus &&
          other.status == this.status &&
          other.version == this.version);
}

class LocalFlocksCompanion extends UpdateCompanion<LocalFlock> {
  final Value<String> accountId;
  final Value<String> ranchId;
  final Value<String> flockId;
  final Value<String> number;
  final Value<String> name;
  final Value<String?> flockType;
  final Value<String?> breed;
  final Value<String?> zoneId;
  final Value<int?> quantity;
  final Value<String?> healthStatus;
  final Value<String> status;
  final Value<int> version;
  final Value<int> rowid;
  const LocalFlocksCompanion({
    this.accountId = const Value.absent(),
    this.ranchId = const Value.absent(),
    this.flockId = const Value.absent(),
    this.number = const Value.absent(),
    this.name = const Value.absent(),
    this.flockType = const Value.absent(),
    this.breed = const Value.absent(),
    this.zoneId = const Value.absent(),
    this.quantity = const Value.absent(),
    this.healthStatus = const Value.absent(),
    this.status = const Value.absent(),
    this.version = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  LocalFlocksCompanion.insert({
    required String accountId,
    required String ranchId,
    required String flockId,
    required String number,
    required String name,
    this.flockType = const Value.absent(),
    this.breed = const Value.absent(),
    this.zoneId = const Value.absent(),
    this.quantity = const Value.absent(),
    this.healthStatus = const Value.absent(),
    required String status,
    required int version,
    this.rowid = const Value.absent(),
  }) : accountId = Value(accountId),
       ranchId = Value(ranchId),
       flockId = Value(flockId),
       number = Value(number),
       name = Value(name),
       status = Value(status),
       version = Value(version);
  static Insertable<LocalFlock> custom({
    Expression<String>? accountId,
    Expression<String>? ranchId,
    Expression<String>? flockId,
    Expression<String>? number,
    Expression<String>? name,
    Expression<String>? flockType,
    Expression<String>? breed,
    Expression<String>? zoneId,
    Expression<int>? quantity,
    Expression<String>? healthStatus,
    Expression<String>? status,
    Expression<int>? version,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (accountId != null) 'account_id': accountId,
      if (ranchId != null) 'ranch_id': ranchId,
      if (flockId != null) 'flock_id': flockId,
      if (number != null) 'number': number,
      if (name != null) 'name': name,
      if (flockType != null) 'flock_type': flockType,
      if (breed != null) 'breed': breed,
      if (zoneId != null) 'zone_id': zoneId,
      if (quantity != null) 'quantity': quantity,
      if (healthStatus != null) 'health_status': healthStatus,
      if (status != null) 'status': status,
      if (version != null) 'version': version,
      if (rowid != null) 'rowid': rowid,
    });
  }

  LocalFlocksCompanion copyWith({
    Value<String>? accountId,
    Value<String>? ranchId,
    Value<String>? flockId,
    Value<String>? number,
    Value<String>? name,
    Value<String?>? flockType,
    Value<String?>? breed,
    Value<String?>? zoneId,
    Value<int?>? quantity,
    Value<String?>? healthStatus,
    Value<String>? status,
    Value<int>? version,
    Value<int>? rowid,
  }) {
    return LocalFlocksCompanion(
      accountId: accountId ?? this.accountId,
      ranchId: ranchId ?? this.ranchId,
      flockId: flockId ?? this.flockId,
      number: number ?? this.number,
      name: name ?? this.name,
      flockType: flockType ?? this.flockType,
      breed: breed ?? this.breed,
      zoneId: zoneId ?? this.zoneId,
      quantity: quantity ?? this.quantity,
      healthStatus: healthStatus ?? this.healthStatus,
      status: status ?? this.status,
      version: version ?? this.version,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (accountId.present) {
      map['account_id'] = Variable<String>(accountId.value);
    }
    if (ranchId.present) {
      map['ranch_id'] = Variable<String>(ranchId.value);
    }
    if (flockId.present) {
      map['flock_id'] = Variable<String>(flockId.value);
    }
    if (number.present) {
      map['number'] = Variable<String>(number.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (flockType.present) {
      map['flock_type'] = Variable<String>(flockType.value);
    }
    if (breed.present) {
      map['breed'] = Variable<String>(breed.value);
    }
    if (zoneId.present) {
      map['zone_id'] = Variable<String>(zoneId.value);
    }
    if (quantity.present) {
      map['quantity'] = Variable<int>(quantity.value);
    }
    if (healthStatus.present) {
      map['health_status'] = Variable<String>(healthStatus.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (version.present) {
      map['version'] = Variable<int>(version.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LocalFlocksCompanion(')
          ..write('accountId: $accountId, ')
          ..write('ranchId: $ranchId, ')
          ..write('flockId: $flockId, ')
          ..write('number: $number, ')
          ..write('name: $name, ')
          ..write('flockType: $flockType, ')
          ..write('breed: $breed, ')
          ..write('zoneId: $zoneId, ')
          ..write('quantity: $quantity, ')
          ..write('healthStatus: $healthStatus, ')
          ..write('status: $status, ')
          ..write('version: $version, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $LocalDevicesTable extends LocalDevices
    with TableInfo<$LocalDevicesTable, LocalDevice> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $LocalDevicesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _accountIdMeta = const VerificationMeta(
    'accountId',
  );
  @override
  late final GeneratedColumn<String> accountId = GeneratedColumn<String>(
    'account_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _ranchIdMeta = const VerificationMeta(
    'ranchId',
  );
  @override
  late final GeneratedColumn<String> ranchId = GeneratedColumn<String>(
    'ranch_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deviceSnMeta = const VerificationMeta(
    'deviceSn',
  );
  @override
  late final GeneratedColumn<String> deviceSn = GeneratedColumn<String>(
    'device_sn',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _productTypeMeta = const VerificationMeta(
    'productType',
  );
  @override
  late final GeneratedColumn<String> productType = GeneratedColumn<String>(
    'product_type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _zoneIdMeta = const VerificationMeta('zoneId');
  @override
  late final GeneratedColumn<String> zoneId = GeneratedColumn<String>(
    'zone_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    accountId,
    ranchId,
    deviceSn,
    productType,
    name,
    zoneId,
    status,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'local_devices';
  @override
  VerificationContext validateIntegrity(
    Insertable<LocalDevice> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('account_id')) {
      context.handle(
        _accountIdMeta,
        accountId.isAcceptableOrUnknown(data['account_id']!, _accountIdMeta),
      );
    } else if (isInserting) {
      context.missing(_accountIdMeta);
    }
    if (data.containsKey('ranch_id')) {
      context.handle(
        _ranchIdMeta,
        ranchId.isAcceptableOrUnknown(data['ranch_id']!, _ranchIdMeta),
      );
    } else if (isInserting) {
      context.missing(_ranchIdMeta);
    }
    if (data.containsKey('device_sn')) {
      context.handle(
        _deviceSnMeta,
        deviceSn.isAcceptableOrUnknown(data['device_sn']!, _deviceSnMeta),
      );
    } else if (isInserting) {
      context.missing(_deviceSnMeta);
    }
    if (data.containsKey('product_type')) {
      context.handle(
        _productTypeMeta,
        productType.isAcceptableOrUnknown(
          data['product_type']!,
          _productTypeMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_productTypeMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('zone_id')) {
      context.handle(
        _zoneIdMeta,
        zoneId.isAcceptableOrUnknown(data['zone_id']!, _zoneIdMeta),
      );
    }
    if (data.containsKey('status')) {
      context.handle(
        _statusMeta,
        status.isAcceptableOrUnknown(data['status']!, _statusMeta),
      );
    } else if (isInserting) {
      context.missing(_statusMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {accountId, ranchId, deviceSn};
  @override
  LocalDevice map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LocalDevice(
      accountId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}account_id'],
      )!,
      ranchId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}ranch_id'],
      )!,
      deviceSn: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_sn'],
      )!,
      productType: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}product_type'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      zoneId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}zone_id'],
      ),
      status: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}status'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $LocalDevicesTable createAlias(String alias) {
    return $LocalDevicesTable(attachedDatabase, alias);
  }
}

class LocalDevice extends DataClass implements Insertable<LocalDevice> {
  final String accountId;
  final String ranchId;
  final String deviceSn;
  final String productType;
  final String name;
  final String? zoneId;
  final String status;
  final DateTime updatedAt;
  const LocalDevice({
    required this.accountId,
    required this.ranchId,
    required this.deviceSn,
    required this.productType,
    required this.name,
    this.zoneId,
    required this.status,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['account_id'] = Variable<String>(accountId);
    map['ranch_id'] = Variable<String>(ranchId);
    map['device_sn'] = Variable<String>(deviceSn);
    map['product_type'] = Variable<String>(productType);
    map['name'] = Variable<String>(name);
    if (!nullToAbsent || zoneId != null) {
      map['zone_id'] = Variable<String>(zoneId);
    }
    map['status'] = Variable<String>(status);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  LocalDevicesCompanion toCompanion(bool nullToAbsent) {
    return LocalDevicesCompanion(
      accountId: Value(accountId),
      ranchId: Value(ranchId),
      deviceSn: Value(deviceSn),
      productType: Value(productType),
      name: Value(name),
      zoneId: zoneId == null && nullToAbsent
          ? const Value.absent()
          : Value(zoneId),
      status: Value(status),
      updatedAt: Value(updatedAt),
    );
  }

  factory LocalDevice.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LocalDevice(
      accountId: serializer.fromJson<String>(json['accountId']),
      ranchId: serializer.fromJson<String>(json['ranchId']),
      deviceSn: serializer.fromJson<String>(json['deviceSn']),
      productType: serializer.fromJson<String>(json['productType']),
      name: serializer.fromJson<String>(json['name']),
      zoneId: serializer.fromJson<String?>(json['zoneId']),
      status: serializer.fromJson<String>(json['status']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'accountId': serializer.toJson<String>(accountId),
      'ranchId': serializer.toJson<String>(ranchId),
      'deviceSn': serializer.toJson<String>(deviceSn),
      'productType': serializer.toJson<String>(productType),
      'name': serializer.toJson<String>(name),
      'zoneId': serializer.toJson<String?>(zoneId),
      'status': serializer.toJson<String>(status),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  LocalDevice copyWith({
    String? accountId,
    String? ranchId,
    String? deviceSn,
    String? productType,
    String? name,
    Value<String?> zoneId = const Value.absent(),
    String? status,
    DateTime? updatedAt,
  }) => LocalDevice(
    accountId: accountId ?? this.accountId,
    ranchId: ranchId ?? this.ranchId,
    deviceSn: deviceSn ?? this.deviceSn,
    productType: productType ?? this.productType,
    name: name ?? this.name,
    zoneId: zoneId.present ? zoneId.value : this.zoneId,
    status: status ?? this.status,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  LocalDevice copyWithCompanion(LocalDevicesCompanion data) {
    return LocalDevice(
      accountId: data.accountId.present ? data.accountId.value : this.accountId,
      ranchId: data.ranchId.present ? data.ranchId.value : this.ranchId,
      deviceSn: data.deviceSn.present ? data.deviceSn.value : this.deviceSn,
      productType: data.productType.present
          ? data.productType.value
          : this.productType,
      name: data.name.present ? data.name.value : this.name,
      zoneId: data.zoneId.present ? data.zoneId.value : this.zoneId,
      status: data.status.present ? data.status.value : this.status,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LocalDevice(')
          ..write('accountId: $accountId, ')
          ..write('ranchId: $ranchId, ')
          ..write('deviceSn: $deviceSn, ')
          ..write('productType: $productType, ')
          ..write('name: $name, ')
          ..write('zoneId: $zoneId, ')
          ..write('status: $status, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    accountId,
    ranchId,
    deviceSn,
    productType,
    name,
    zoneId,
    status,
    updatedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LocalDevice &&
          other.accountId == this.accountId &&
          other.ranchId == this.ranchId &&
          other.deviceSn == this.deviceSn &&
          other.productType == this.productType &&
          other.name == this.name &&
          other.zoneId == this.zoneId &&
          other.status == this.status &&
          other.updatedAt == this.updatedAt);
}

class LocalDevicesCompanion extends UpdateCompanion<LocalDevice> {
  final Value<String> accountId;
  final Value<String> ranchId;
  final Value<String> deviceSn;
  final Value<String> productType;
  final Value<String> name;
  final Value<String?> zoneId;
  final Value<String> status;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const LocalDevicesCompanion({
    this.accountId = const Value.absent(),
    this.ranchId = const Value.absent(),
    this.deviceSn = const Value.absent(),
    this.productType = const Value.absent(),
    this.name = const Value.absent(),
    this.zoneId = const Value.absent(),
    this.status = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  LocalDevicesCompanion.insert({
    required String accountId,
    required String ranchId,
    required String deviceSn,
    required String productType,
    required String name,
    this.zoneId = const Value.absent(),
    required String status,
    required DateTime updatedAt,
    this.rowid = const Value.absent(),
  }) : accountId = Value(accountId),
       ranchId = Value(ranchId),
       deviceSn = Value(deviceSn),
       productType = Value(productType),
       name = Value(name),
       status = Value(status),
       updatedAt = Value(updatedAt);
  static Insertable<LocalDevice> custom({
    Expression<String>? accountId,
    Expression<String>? ranchId,
    Expression<String>? deviceSn,
    Expression<String>? productType,
    Expression<String>? name,
    Expression<String>? zoneId,
    Expression<String>? status,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (accountId != null) 'account_id': accountId,
      if (ranchId != null) 'ranch_id': ranchId,
      if (deviceSn != null) 'device_sn': deviceSn,
      if (productType != null) 'product_type': productType,
      if (name != null) 'name': name,
      if (zoneId != null) 'zone_id': zoneId,
      if (status != null) 'status': status,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  LocalDevicesCompanion copyWith({
    Value<String>? accountId,
    Value<String>? ranchId,
    Value<String>? deviceSn,
    Value<String>? productType,
    Value<String>? name,
    Value<String?>? zoneId,
    Value<String>? status,
    Value<DateTime>? updatedAt,
    Value<int>? rowid,
  }) {
    return LocalDevicesCompanion(
      accountId: accountId ?? this.accountId,
      ranchId: ranchId ?? this.ranchId,
      deviceSn: deviceSn ?? this.deviceSn,
      productType: productType ?? this.productType,
      name: name ?? this.name,
      zoneId: zoneId ?? this.zoneId,
      status: status ?? this.status,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (accountId.present) {
      map['account_id'] = Variable<String>(accountId.value);
    }
    if (ranchId.present) {
      map['ranch_id'] = Variable<String>(ranchId.value);
    }
    if (deviceSn.present) {
      map['device_sn'] = Variable<String>(deviceSn.value);
    }
    if (productType.present) {
      map['product_type'] = Variable<String>(productType.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (zoneId.present) {
      map['zone_id'] = Variable<String>(zoneId.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LocalDevicesCompanion(')
          ..write('accountId: $accountId, ')
          ..write('ranchId: $ranchId, ')
          ..write('deviceSn: $deviceSn, ')
          ..write('productType: $productType, ')
          ..write('name: $name, ')
          ..write('zoneId: $zoneId, ')
          ..write('status: $status, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $LocalBatchesTable extends LocalBatches
    with TableInfo<$LocalBatchesTable, LocalBatche> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $LocalBatchesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _accountIdMeta = const VerificationMeta(
    'accountId',
  );
  @override
  late final GeneratedColumn<String> accountId = GeneratedColumn<String>(
    'account_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _ranchIdMeta = const VerificationMeta(
    'ranchId',
  );
  @override
  late final GeneratedColumn<String> ranchId = GeneratedColumn<String>(
    'ranch_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deviceSnMeta = const VerificationMeta(
    'deviceSn',
  );
  @override
  late final GeneratedColumn<String> deviceSn = GeneratedColumn<String>(
    'device_sn',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sourceBatchIdMeta = const VerificationMeta(
    'sourceBatchId',
  );
  @override
  late final GeneratedColumn<int> sourceBatchId = GeneratedColumn<int>(
    'source_batch_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _batchNameMeta = const VerificationMeta(
    'batchName',
  );
  @override
  late final GeneratedColumn<String> batchName = GeneratedColumn<String>(
    'batch_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _cloudBatchIdMeta = const VerificationMeta(
    'cloudBatchId',
  );
  @override
  late final GeneratedColumn<String> cloudBatchId = GeneratedColumn<String>(
    'cloud_batch_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _zoneIdMeta = const VerificationMeta('zoneId');
  @override
  late final GeneratedColumn<String> zoneId = GeneratedColumn<String>(
    'zone_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _flockIdMeta = const VerificationMeta(
    'flockId',
  );
  @override
  late final GeneratedColumn<String> flockId = GeneratedColumn<String>(
    'flock_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    accountId,
    ranchId,
    deviceSn,
    sourceBatchId,
    batchName,
    cloudBatchId,
    zoneId,
    flockId,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'local_batches';
  @override
  VerificationContext validateIntegrity(
    Insertable<LocalBatche> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('account_id')) {
      context.handle(
        _accountIdMeta,
        accountId.isAcceptableOrUnknown(data['account_id']!, _accountIdMeta),
      );
    } else if (isInserting) {
      context.missing(_accountIdMeta);
    }
    if (data.containsKey('ranch_id')) {
      context.handle(
        _ranchIdMeta,
        ranchId.isAcceptableOrUnknown(data['ranch_id']!, _ranchIdMeta),
      );
    } else if (isInserting) {
      context.missing(_ranchIdMeta);
    }
    if (data.containsKey('device_sn')) {
      context.handle(
        _deviceSnMeta,
        deviceSn.isAcceptableOrUnknown(data['device_sn']!, _deviceSnMeta),
      );
    } else if (isInserting) {
      context.missing(_deviceSnMeta);
    }
    if (data.containsKey('source_batch_id')) {
      context.handle(
        _sourceBatchIdMeta,
        sourceBatchId.isAcceptableOrUnknown(
          data['source_batch_id']!,
          _sourceBatchIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_sourceBatchIdMeta);
    }
    if (data.containsKey('batch_name')) {
      context.handle(
        _batchNameMeta,
        batchName.isAcceptableOrUnknown(data['batch_name']!, _batchNameMeta),
      );
    } else if (isInserting) {
      context.missing(_batchNameMeta);
    }
    if (data.containsKey('cloud_batch_id')) {
      context.handle(
        _cloudBatchIdMeta,
        cloudBatchId.isAcceptableOrUnknown(
          data['cloud_batch_id']!,
          _cloudBatchIdMeta,
        ),
      );
    }
    if (data.containsKey('zone_id')) {
      context.handle(
        _zoneIdMeta,
        zoneId.isAcceptableOrUnknown(data['zone_id']!, _zoneIdMeta),
      );
    }
    if (data.containsKey('flock_id')) {
      context.handle(
        _flockIdMeta,
        flockId.isAcceptableOrUnknown(data['flock_id']!, _flockIdMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {
    accountId,
    ranchId,
    deviceSn,
    sourceBatchId,
  };
  @override
  LocalBatche map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LocalBatche(
      accountId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}account_id'],
      )!,
      ranchId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}ranch_id'],
      )!,
      deviceSn: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_sn'],
      )!,
      sourceBatchId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}source_batch_id'],
      )!,
      batchName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}batch_name'],
      )!,
      cloudBatchId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}cloud_batch_id'],
      ),
      zoneId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}zone_id'],
      ),
      flockId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}flock_id'],
      ),
    );
  }

  @override
  $LocalBatchesTable createAlias(String alias) {
    return $LocalBatchesTable(attachedDatabase, alias);
  }
}

class LocalBatche extends DataClass implements Insertable<LocalBatche> {
  final String accountId;
  final String ranchId;
  final String deviceSn;
  final int sourceBatchId;
  final String batchName;
  final String? cloudBatchId;
  final String? zoneId;
  final String? flockId;
  const LocalBatche({
    required this.accountId,
    required this.ranchId,
    required this.deviceSn,
    required this.sourceBatchId,
    required this.batchName,
    this.cloudBatchId,
    this.zoneId,
    this.flockId,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['account_id'] = Variable<String>(accountId);
    map['ranch_id'] = Variable<String>(ranchId);
    map['device_sn'] = Variable<String>(deviceSn);
    map['source_batch_id'] = Variable<int>(sourceBatchId);
    map['batch_name'] = Variable<String>(batchName);
    if (!nullToAbsent || cloudBatchId != null) {
      map['cloud_batch_id'] = Variable<String>(cloudBatchId);
    }
    if (!nullToAbsent || zoneId != null) {
      map['zone_id'] = Variable<String>(zoneId);
    }
    if (!nullToAbsent || flockId != null) {
      map['flock_id'] = Variable<String>(flockId);
    }
    return map;
  }

  LocalBatchesCompanion toCompanion(bool nullToAbsent) {
    return LocalBatchesCompanion(
      accountId: Value(accountId),
      ranchId: Value(ranchId),
      deviceSn: Value(deviceSn),
      sourceBatchId: Value(sourceBatchId),
      batchName: Value(batchName),
      cloudBatchId: cloudBatchId == null && nullToAbsent
          ? const Value.absent()
          : Value(cloudBatchId),
      zoneId: zoneId == null && nullToAbsent
          ? const Value.absent()
          : Value(zoneId),
      flockId: flockId == null && nullToAbsent
          ? const Value.absent()
          : Value(flockId),
    );
  }

  factory LocalBatche.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LocalBatche(
      accountId: serializer.fromJson<String>(json['accountId']),
      ranchId: serializer.fromJson<String>(json['ranchId']),
      deviceSn: serializer.fromJson<String>(json['deviceSn']),
      sourceBatchId: serializer.fromJson<int>(json['sourceBatchId']),
      batchName: serializer.fromJson<String>(json['batchName']),
      cloudBatchId: serializer.fromJson<String?>(json['cloudBatchId']),
      zoneId: serializer.fromJson<String?>(json['zoneId']),
      flockId: serializer.fromJson<String?>(json['flockId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'accountId': serializer.toJson<String>(accountId),
      'ranchId': serializer.toJson<String>(ranchId),
      'deviceSn': serializer.toJson<String>(deviceSn),
      'sourceBatchId': serializer.toJson<int>(sourceBatchId),
      'batchName': serializer.toJson<String>(batchName),
      'cloudBatchId': serializer.toJson<String?>(cloudBatchId),
      'zoneId': serializer.toJson<String?>(zoneId),
      'flockId': serializer.toJson<String?>(flockId),
    };
  }

  LocalBatche copyWith({
    String? accountId,
    String? ranchId,
    String? deviceSn,
    int? sourceBatchId,
    String? batchName,
    Value<String?> cloudBatchId = const Value.absent(),
    Value<String?> zoneId = const Value.absent(),
    Value<String?> flockId = const Value.absent(),
  }) => LocalBatche(
    accountId: accountId ?? this.accountId,
    ranchId: ranchId ?? this.ranchId,
    deviceSn: deviceSn ?? this.deviceSn,
    sourceBatchId: sourceBatchId ?? this.sourceBatchId,
    batchName: batchName ?? this.batchName,
    cloudBatchId: cloudBatchId.present ? cloudBatchId.value : this.cloudBatchId,
    zoneId: zoneId.present ? zoneId.value : this.zoneId,
    flockId: flockId.present ? flockId.value : this.flockId,
  );
  LocalBatche copyWithCompanion(LocalBatchesCompanion data) {
    return LocalBatche(
      accountId: data.accountId.present ? data.accountId.value : this.accountId,
      ranchId: data.ranchId.present ? data.ranchId.value : this.ranchId,
      deviceSn: data.deviceSn.present ? data.deviceSn.value : this.deviceSn,
      sourceBatchId: data.sourceBatchId.present
          ? data.sourceBatchId.value
          : this.sourceBatchId,
      batchName: data.batchName.present ? data.batchName.value : this.batchName,
      cloudBatchId: data.cloudBatchId.present
          ? data.cloudBatchId.value
          : this.cloudBatchId,
      zoneId: data.zoneId.present ? data.zoneId.value : this.zoneId,
      flockId: data.flockId.present ? data.flockId.value : this.flockId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LocalBatche(')
          ..write('accountId: $accountId, ')
          ..write('ranchId: $ranchId, ')
          ..write('deviceSn: $deviceSn, ')
          ..write('sourceBatchId: $sourceBatchId, ')
          ..write('batchName: $batchName, ')
          ..write('cloudBatchId: $cloudBatchId, ')
          ..write('zoneId: $zoneId, ')
          ..write('flockId: $flockId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    accountId,
    ranchId,
    deviceSn,
    sourceBatchId,
    batchName,
    cloudBatchId,
    zoneId,
    flockId,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LocalBatche &&
          other.accountId == this.accountId &&
          other.ranchId == this.ranchId &&
          other.deviceSn == this.deviceSn &&
          other.sourceBatchId == this.sourceBatchId &&
          other.batchName == this.batchName &&
          other.cloudBatchId == this.cloudBatchId &&
          other.zoneId == this.zoneId &&
          other.flockId == this.flockId);
}

class LocalBatchesCompanion extends UpdateCompanion<LocalBatche> {
  final Value<String> accountId;
  final Value<String> ranchId;
  final Value<String> deviceSn;
  final Value<int> sourceBatchId;
  final Value<String> batchName;
  final Value<String?> cloudBatchId;
  final Value<String?> zoneId;
  final Value<String?> flockId;
  final Value<int> rowid;
  const LocalBatchesCompanion({
    this.accountId = const Value.absent(),
    this.ranchId = const Value.absent(),
    this.deviceSn = const Value.absent(),
    this.sourceBatchId = const Value.absent(),
    this.batchName = const Value.absent(),
    this.cloudBatchId = const Value.absent(),
    this.zoneId = const Value.absent(),
    this.flockId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  LocalBatchesCompanion.insert({
    required String accountId,
    required String ranchId,
    required String deviceSn,
    required int sourceBatchId,
    required String batchName,
    this.cloudBatchId = const Value.absent(),
    this.zoneId = const Value.absent(),
    this.flockId = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : accountId = Value(accountId),
       ranchId = Value(ranchId),
       deviceSn = Value(deviceSn),
       sourceBatchId = Value(sourceBatchId),
       batchName = Value(batchName);
  static Insertable<LocalBatche> custom({
    Expression<String>? accountId,
    Expression<String>? ranchId,
    Expression<String>? deviceSn,
    Expression<int>? sourceBatchId,
    Expression<String>? batchName,
    Expression<String>? cloudBatchId,
    Expression<String>? zoneId,
    Expression<String>? flockId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (accountId != null) 'account_id': accountId,
      if (ranchId != null) 'ranch_id': ranchId,
      if (deviceSn != null) 'device_sn': deviceSn,
      if (sourceBatchId != null) 'source_batch_id': sourceBatchId,
      if (batchName != null) 'batch_name': batchName,
      if (cloudBatchId != null) 'cloud_batch_id': cloudBatchId,
      if (zoneId != null) 'zone_id': zoneId,
      if (flockId != null) 'flock_id': flockId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  LocalBatchesCompanion copyWith({
    Value<String>? accountId,
    Value<String>? ranchId,
    Value<String>? deviceSn,
    Value<int>? sourceBatchId,
    Value<String>? batchName,
    Value<String?>? cloudBatchId,
    Value<String?>? zoneId,
    Value<String?>? flockId,
    Value<int>? rowid,
  }) {
    return LocalBatchesCompanion(
      accountId: accountId ?? this.accountId,
      ranchId: ranchId ?? this.ranchId,
      deviceSn: deviceSn ?? this.deviceSn,
      sourceBatchId: sourceBatchId ?? this.sourceBatchId,
      batchName: batchName ?? this.batchName,
      cloudBatchId: cloudBatchId ?? this.cloudBatchId,
      zoneId: zoneId ?? this.zoneId,
      flockId: flockId ?? this.flockId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (accountId.present) {
      map['account_id'] = Variable<String>(accountId.value);
    }
    if (ranchId.present) {
      map['ranch_id'] = Variable<String>(ranchId.value);
    }
    if (deviceSn.present) {
      map['device_sn'] = Variable<String>(deviceSn.value);
    }
    if (sourceBatchId.present) {
      map['source_batch_id'] = Variable<int>(sourceBatchId.value);
    }
    if (batchName.present) {
      map['batch_name'] = Variable<String>(batchName.value);
    }
    if (cloudBatchId.present) {
      map['cloud_batch_id'] = Variable<String>(cloudBatchId.value);
    }
    if (zoneId.present) {
      map['zone_id'] = Variable<String>(zoneId.value);
    }
    if (flockId.present) {
      map['flock_id'] = Variable<String>(flockId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LocalBatchesCompanion(')
          ..write('accountId: $accountId, ')
          ..write('ranchId: $ranchId, ')
          ..write('deviceSn: $deviceSn, ')
          ..write('sourceBatchId: $sourceBatchId, ')
          ..write('batchName: $batchName, ')
          ..write('cloudBatchId: $cloudBatchId, ')
          ..write('zoneId: $zoneId, ')
          ..write('flockId: $flockId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $LocalSheepTable extends LocalSheep
    with TableInfo<$LocalSheepTable, LocalSheepData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $LocalSheepTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _accountIdMeta = const VerificationMeta(
    'accountId',
  );
  @override
  late final GeneratedColumn<String> accountId = GeneratedColumn<String>(
    'account_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _ranchIdMeta = const VerificationMeta(
    'ranchId',
  );
  @override
  late final GeneratedColumn<String> ranchId = GeneratedColumn<String>(
    'ranch_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _animalIdMeta = const VerificationMeta(
    'animalId',
  );
  @override
  late final GeneratedColumn<String> animalId = GeneratedColumn<String>(
    'animal_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _flockIdMeta = const VerificationMeta(
    'flockId',
  );
  @override
  late final GeneratedColumn<String> flockId = GeneratedColumn<String>(
    'flock_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _firstSeenAtMeta = const VerificationMeta(
    'firstSeenAt',
  );
  @override
  late final GeneratedColumn<DateTime> firstSeenAt = GeneratedColumn<DateTime>(
    'first_seen_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _lastSeenAtMeta = const VerificationMeta(
    'lastSeenAt',
  );
  @override
  late final GeneratedColumn<DateTime> lastSeenAt = GeneratedColumn<DateTime>(
    'last_seen_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    accountId,
    ranchId,
    animalId,
    flockId,
    firstSeenAt,
    lastSeenAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'local_sheep';
  @override
  VerificationContext validateIntegrity(
    Insertable<LocalSheepData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('account_id')) {
      context.handle(
        _accountIdMeta,
        accountId.isAcceptableOrUnknown(data['account_id']!, _accountIdMeta),
      );
    } else if (isInserting) {
      context.missing(_accountIdMeta);
    }
    if (data.containsKey('ranch_id')) {
      context.handle(
        _ranchIdMeta,
        ranchId.isAcceptableOrUnknown(data['ranch_id']!, _ranchIdMeta),
      );
    } else if (isInserting) {
      context.missing(_ranchIdMeta);
    }
    if (data.containsKey('animal_id')) {
      context.handle(
        _animalIdMeta,
        animalId.isAcceptableOrUnknown(data['animal_id']!, _animalIdMeta),
      );
    } else if (isInserting) {
      context.missing(_animalIdMeta);
    }
    if (data.containsKey('flock_id')) {
      context.handle(
        _flockIdMeta,
        flockId.isAcceptableOrUnknown(data['flock_id']!, _flockIdMeta),
      );
    }
    if (data.containsKey('first_seen_at')) {
      context.handle(
        _firstSeenAtMeta,
        firstSeenAt.isAcceptableOrUnknown(
          data['first_seen_at']!,
          _firstSeenAtMeta,
        ),
      );
    }
    if (data.containsKey('last_seen_at')) {
      context.handle(
        _lastSeenAtMeta,
        lastSeenAt.isAcceptableOrUnknown(
          data['last_seen_at']!,
          _lastSeenAtMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {accountId, ranchId, animalId};
  @override
  LocalSheepData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LocalSheepData(
      accountId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}account_id'],
      )!,
      ranchId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}ranch_id'],
      )!,
      animalId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}animal_id'],
      )!,
      flockId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}flock_id'],
      ),
      firstSeenAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}first_seen_at'],
      ),
      lastSeenAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}last_seen_at'],
      ),
    );
  }

  @override
  $LocalSheepTable createAlias(String alias) {
    return $LocalSheepTable(attachedDatabase, alias);
  }
}

class LocalSheepData extends DataClass implements Insertable<LocalSheepData> {
  final String accountId;
  final String ranchId;
  final String animalId;
  final String? flockId;
  final DateTime? firstSeenAt;
  final DateTime? lastSeenAt;
  const LocalSheepData({
    required this.accountId,
    required this.ranchId,
    required this.animalId,
    this.flockId,
    this.firstSeenAt,
    this.lastSeenAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['account_id'] = Variable<String>(accountId);
    map['ranch_id'] = Variable<String>(ranchId);
    map['animal_id'] = Variable<String>(animalId);
    if (!nullToAbsent || flockId != null) {
      map['flock_id'] = Variable<String>(flockId);
    }
    if (!nullToAbsent || firstSeenAt != null) {
      map['first_seen_at'] = Variable<DateTime>(firstSeenAt);
    }
    if (!nullToAbsent || lastSeenAt != null) {
      map['last_seen_at'] = Variable<DateTime>(lastSeenAt);
    }
    return map;
  }

  LocalSheepCompanion toCompanion(bool nullToAbsent) {
    return LocalSheepCompanion(
      accountId: Value(accountId),
      ranchId: Value(ranchId),
      animalId: Value(animalId),
      flockId: flockId == null && nullToAbsent
          ? const Value.absent()
          : Value(flockId),
      firstSeenAt: firstSeenAt == null && nullToAbsent
          ? const Value.absent()
          : Value(firstSeenAt),
      lastSeenAt: lastSeenAt == null && nullToAbsent
          ? const Value.absent()
          : Value(lastSeenAt),
    );
  }

  factory LocalSheepData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LocalSheepData(
      accountId: serializer.fromJson<String>(json['accountId']),
      ranchId: serializer.fromJson<String>(json['ranchId']),
      animalId: serializer.fromJson<String>(json['animalId']),
      flockId: serializer.fromJson<String?>(json['flockId']),
      firstSeenAt: serializer.fromJson<DateTime?>(json['firstSeenAt']),
      lastSeenAt: serializer.fromJson<DateTime?>(json['lastSeenAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'accountId': serializer.toJson<String>(accountId),
      'ranchId': serializer.toJson<String>(ranchId),
      'animalId': serializer.toJson<String>(animalId),
      'flockId': serializer.toJson<String?>(flockId),
      'firstSeenAt': serializer.toJson<DateTime?>(firstSeenAt),
      'lastSeenAt': serializer.toJson<DateTime?>(lastSeenAt),
    };
  }

  LocalSheepData copyWith({
    String? accountId,
    String? ranchId,
    String? animalId,
    Value<String?> flockId = const Value.absent(),
    Value<DateTime?> firstSeenAt = const Value.absent(),
    Value<DateTime?> lastSeenAt = const Value.absent(),
  }) => LocalSheepData(
    accountId: accountId ?? this.accountId,
    ranchId: ranchId ?? this.ranchId,
    animalId: animalId ?? this.animalId,
    flockId: flockId.present ? flockId.value : this.flockId,
    firstSeenAt: firstSeenAt.present ? firstSeenAt.value : this.firstSeenAt,
    lastSeenAt: lastSeenAt.present ? lastSeenAt.value : this.lastSeenAt,
  );
  LocalSheepData copyWithCompanion(LocalSheepCompanion data) {
    return LocalSheepData(
      accountId: data.accountId.present ? data.accountId.value : this.accountId,
      ranchId: data.ranchId.present ? data.ranchId.value : this.ranchId,
      animalId: data.animalId.present ? data.animalId.value : this.animalId,
      flockId: data.flockId.present ? data.flockId.value : this.flockId,
      firstSeenAt: data.firstSeenAt.present
          ? data.firstSeenAt.value
          : this.firstSeenAt,
      lastSeenAt: data.lastSeenAt.present
          ? data.lastSeenAt.value
          : this.lastSeenAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LocalSheepData(')
          ..write('accountId: $accountId, ')
          ..write('ranchId: $ranchId, ')
          ..write('animalId: $animalId, ')
          ..write('flockId: $flockId, ')
          ..write('firstSeenAt: $firstSeenAt, ')
          ..write('lastSeenAt: $lastSeenAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    accountId,
    ranchId,
    animalId,
    flockId,
    firstSeenAt,
    lastSeenAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LocalSheepData &&
          other.accountId == this.accountId &&
          other.ranchId == this.ranchId &&
          other.animalId == this.animalId &&
          other.flockId == this.flockId &&
          other.firstSeenAt == this.firstSeenAt &&
          other.lastSeenAt == this.lastSeenAt);
}

class LocalSheepCompanion extends UpdateCompanion<LocalSheepData> {
  final Value<String> accountId;
  final Value<String> ranchId;
  final Value<String> animalId;
  final Value<String?> flockId;
  final Value<DateTime?> firstSeenAt;
  final Value<DateTime?> lastSeenAt;
  final Value<int> rowid;
  const LocalSheepCompanion({
    this.accountId = const Value.absent(),
    this.ranchId = const Value.absent(),
    this.animalId = const Value.absent(),
    this.flockId = const Value.absent(),
    this.firstSeenAt = const Value.absent(),
    this.lastSeenAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  LocalSheepCompanion.insert({
    required String accountId,
    required String ranchId,
    required String animalId,
    this.flockId = const Value.absent(),
    this.firstSeenAt = const Value.absent(),
    this.lastSeenAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : accountId = Value(accountId),
       ranchId = Value(ranchId),
       animalId = Value(animalId);
  static Insertable<LocalSheepData> custom({
    Expression<String>? accountId,
    Expression<String>? ranchId,
    Expression<String>? animalId,
    Expression<String>? flockId,
    Expression<DateTime>? firstSeenAt,
    Expression<DateTime>? lastSeenAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (accountId != null) 'account_id': accountId,
      if (ranchId != null) 'ranch_id': ranchId,
      if (animalId != null) 'animal_id': animalId,
      if (flockId != null) 'flock_id': flockId,
      if (firstSeenAt != null) 'first_seen_at': firstSeenAt,
      if (lastSeenAt != null) 'last_seen_at': lastSeenAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  LocalSheepCompanion copyWith({
    Value<String>? accountId,
    Value<String>? ranchId,
    Value<String>? animalId,
    Value<String?>? flockId,
    Value<DateTime?>? firstSeenAt,
    Value<DateTime?>? lastSeenAt,
    Value<int>? rowid,
  }) {
    return LocalSheepCompanion(
      accountId: accountId ?? this.accountId,
      ranchId: ranchId ?? this.ranchId,
      animalId: animalId ?? this.animalId,
      flockId: flockId ?? this.flockId,
      firstSeenAt: firstSeenAt ?? this.firstSeenAt,
      lastSeenAt: lastSeenAt ?? this.lastSeenAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (accountId.present) {
      map['account_id'] = Variable<String>(accountId.value);
    }
    if (ranchId.present) {
      map['ranch_id'] = Variable<String>(ranchId.value);
    }
    if (animalId.present) {
      map['animal_id'] = Variable<String>(animalId.value);
    }
    if (flockId.present) {
      map['flock_id'] = Variable<String>(flockId.value);
    }
    if (firstSeenAt.present) {
      map['first_seen_at'] = Variable<DateTime>(firstSeenAt.value);
    }
    if (lastSeenAt.present) {
      map['last_seen_at'] = Variable<DateTime>(lastSeenAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LocalSheepCompanion(')
          ..write('accountId: $accountId, ')
          ..write('ranchId: $ranchId, ')
          ..write('animalId: $animalId, ')
          ..write('flockId: $flockId, ')
          ..write('firstSeenAt: $firstSeenAt, ')
          ..write('lastSeenAt: $lastSeenAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ArchivedWoolBatchesTable extends ArchivedWoolBatches
    with TableInfo<$ArchivedWoolBatchesTable, ArchivedWoolBatche> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ArchivedWoolBatchesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _accountIdMeta = const VerificationMeta(
    'accountId',
  );
  @override
  late final GeneratedColumn<String> accountId = GeneratedColumn<String>(
    'account_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _ranchIdMeta = const VerificationMeta(
    'ranchId',
  );
  @override
  late final GeneratedColumn<String> ranchId = GeneratedColumn<String>(
    'ranch_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _batchIdMeta = const VerificationMeta(
    'batchId',
  );
  @override
  late final GeneratedColumn<String> batchId = GeneratedColumn<String>(
    'batch_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deviceIdMeta = const VerificationMeta(
    'deviceId',
  );
  @override
  late final GeneratedColumn<String> deviceId = GeneratedColumn<String>(
    'device_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deviceSnMeta = const VerificationMeta(
    'deviceSn',
  );
  @override
  late final GeneratedColumn<String> deviceSn = GeneratedColumn<String>(
    'device_sn',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _batchNameMeta = const VerificationMeta(
    'batchName',
  );
  @override
  late final GeneratedColumn<String> batchName = GeneratedColumn<String>(
    'batch_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    accountId,
    ranchId,
    batchId,
    deviceId,
    deviceSn,
    batchName,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'archived_wool_batches';
  @override
  VerificationContext validateIntegrity(
    Insertable<ArchivedWoolBatche> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('account_id')) {
      context.handle(
        _accountIdMeta,
        accountId.isAcceptableOrUnknown(data['account_id']!, _accountIdMeta),
      );
    } else if (isInserting) {
      context.missing(_accountIdMeta);
    }
    if (data.containsKey('ranch_id')) {
      context.handle(
        _ranchIdMeta,
        ranchId.isAcceptableOrUnknown(data['ranch_id']!, _ranchIdMeta),
      );
    } else if (isInserting) {
      context.missing(_ranchIdMeta);
    }
    if (data.containsKey('batch_id')) {
      context.handle(
        _batchIdMeta,
        batchId.isAcceptableOrUnknown(data['batch_id']!, _batchIdMeta),
      );
    } else if (isInserting) {
      context.missing(_batchIdMeta);
    }
    if (data.containsKey('device_id')) {
      context.handle(
        _deviceIdMeta,
        deviceId.isAcceptableOrUnknown(data['device_id']!, _deviceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_deviceIdMeta);
    }
    if (data.containsKey('device_sn')) {
      context.handle(
        _deviceSnMeta,
        deviceSn.isAcceptableOrUnknown(data['device_sn']!, _deviceSnMeta),
      );
    } else if (isInserting) {
      context.missing(_deviceSnMeta);
    }
    if (data.containsKey('batch_name')) {
      context.handle(
        _batchNameMeta,
        batchName.isAcceptableOrUnknown(data['batch_name']!, _batchNameMeta),
      );
    } else if (isInserting) {
      context.missing(_batchNameMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {accountId, ranchId, batchId};
  @override
  ArchivedWoolBatche map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ArchivedWoolBatche(
      accountId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}account_id'],
      )!,
      ranchId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}ranch_id'],
      )!,
      batchId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}batch_id'],
      )!,
      deviceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_id'],
      )!,
      deviceSn: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_sn'],
      )!,
      batchName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}batch_name'],
      )!,
    );
  }

  @override
  $ArchivedWoolBatchesTable createAlias(String alias) {
    return $ArchivedWoolBatchesTable(attachedDatabase, alias);
  }
}

class ArchivedWoolBatche extends DataClass
    implements Insertable<ArchivedWoolBatche> {
  final String accountId;
  final String ranchId;
  final String batchId;
  final String deviceId;
  final String deviceSn;
  final String batchName;
  const ArchivedWoolBatche({
    required this.accountId,
    required this.ranchId,
    required this.batchId,
    required this.deviceId,
    required this.deviceSn,
    required this.batchName,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['account_id'] = Variable<String>(accountId);
    map['ranch_id'] = Variable<String>(ranchId);
    map['batch_id'] = Variable<String>(batchId);
    map['device_id'] = Variable<String>(deviceId);
    map['device_sn'] = Variable<String>(deviceSn);
    map['batch_name'] = Variable<String>(batchName);
    return map;
  }

  ArchivedWoolBatchesCompanion toCompanion(bool nullToAbsent) {
    return ArchivedWoolBatchesCompanion(
      accountId: Value(accountId),
      ranchId: Value(ranchId),
      batchId: Value(batchId),
      deviceId: Value(deviceId),
      deviceSn: Value(deviceSn),
      batchName: Value(batchName),
    );
  }

  factory ArchivedWoolBatche.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ArchivedWoolBatche(
      accountId: serializer.fromJson<String>(json['accountId']),
      ranchId: serializer.fromJson<String>(json['ranchId']),
      batchId: serializer.fromJson<String>(json['batchId']),
      deviceId: serializer.fromJson<String>(json['deviceId']),
      deviceSn: serializer.fromJson<String>(json['deviceSn']),
      batchName: serializer.fromJson<String>(json['batchName']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'accountId': serializer.toJson<String>(accountId),
      'ranchId': serializer.toJson<String>(ranchId),
      'batchId': serializer.toJson<String>(batchId),
      'deviceId': serializer.toJson<String>(deviceId),
      'deviceSn': serializer.toJson<String>(deviceSn),
      'batchName': serializer.toJson<String>(batchName),
    };
  }

  ArchivedWoolBatche copyWith({
    String? accountId,
    String? ranchId,
    String? batchId,
    String? deviceId,
    String? deviceSn,
    String? batchName,
  }) => ArchivedWoolBatche(
    accountId: accountId ?? this.accountId,
    ranchId: ranchId ?? this.ranchId,
    batchId: batchId ?? this.batchId,
    deviceId: deviceId ?? this.deviceId,
    deviceSn: deviceSn ?? this.deviceSn,
    batchName: batchName ?? this.batchName,
  );
  ArchivedWoolBatche copyWithCompanion(ArchivedWoolBatchesCompanion data) {
    return ArchivedWoolBatche(
      accountId: data.accountId.present ? data.accountId.value : this.accountId,
      ranchId: data.ranchId.present ? data.ranchId.value : this.ranchId,
      batchId: data.batchId.present ? data.batchId.value : this.batchId,
      deviceId: data.deviceId.present ? data.deviceId.value : this.deviceId,
      deviceSn: data.deviceSn.present ? data.deviceSn.value : this.deviceSn,
      batchName: data.batchName.present ? data.batchName.value : this.batchName,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ArchivedWoolBatche(')
          ..write('accountId: $accountId, ')
          ..write('ranchId: $ranchId, ')
          ..write('batchId: $batchId, ')
          ..write('deviceId: $deviceId, ')
          ..write('deviceSn: $deviceSn, ')
          ..write('batchName: $batchName')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(accountId, ranchId, batchId, deviceId, deviceSn, batchName);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ArchivedWoolBatche &&
          other.accountId == this.accountId &&
          other.ranchId == this.ranchId &&
          other.batchId == this.batchId &&
          other.deviceId == this.deviceId &&
          other.deviceSn == this.deviceSn &&
          other.batchName == this.batchName);
}

class ArchivedWoolBatchesCompanion extends UpdateCompanion<ArchivedWoolBatche> {
  final Value<String> accountId;
  final Value<String> ranchId;
  final Value<String> batchId;
  final Value<String> deviceId;
  final Value<String> deviceSn;
  final Value<String> batchName;
  final Value<int> rowid;
  const ArchivedWoolBatchesCompanion({
    this.accountId = const Value.absent(),
    this.ranchId = const Value.absent(),
    this.batchId = const Value.absent(),
    this.deviceId = const Value.absent(),
    this.deviceSn = const Value.absent(),
    this.batchName = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ArchivedWoolBatchesCompanion.insert({
    required String accountId,
    required String ranchId,
    required String batchId,
    required String deviceId,
    required String deviceSn,
    required String batchName,
    this.rowid = const Value.absent(),
  }) : accountId = Value(accountId),
       ranchId = Value(ranchId),
       batchId = Value(batchId),
       deviceId = Value(deviceId),
       deviceSn = Value(deviceSn),
       batchName = Value(batchName);
  static Insertable<ArchivedWoolBatche> custom({
    Expression<String>? accountId,
    Expression<String>? ranchId,
    Expression<String>? batchId,
    Expression<String>? deviceId,
    Expression<String>? deviceSn,
    Expression<String>? batchName,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (accountId != null) 'account_id': accountId,
      if (ranchId != null) 'ranch_id': ranchId,
      if (batchId != null) 'batch_id': batchId,
      if (deviceId != null) 'device_id': deviceId,
      if (deviceSn != null) 'device_sn': deviceSn,
      if (batchName != null) 'batch_name': batchName,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ArchivedWoolBatchesCompanion copyWith({
    Value<String>? accountId,
    Value<String>? ranchId,
    Value<String>? batchId,
    Value<String>? deviceId,
    Value<String>? deviceSn,
    Value<String>? batchName,
    Value<int>? rowid,
  }) {
    return ArchivedWoolBatchesCompanion(
      accountId: accountId ?? this.accountId,
      ranchId: ranchId ?? this.ranchId,
      batchId: batchId ?? this.batchId,
      deviceId: deviceId ?? this.deviceId,
      deviceSn: deviceSn ?? this.deviceSn,
      batchName: batchName ?? this.batchName,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (accountId.present) {
      map['account_id'] = Variable<String>(accountId.value);
    }
    if (ranchId.present) {
      map['ranch_id'] = Variable<String>(ranchId.value);
    }
    if (batchId.present) {
      map['batch_id'] = Variable<String>(batchId.value);
    }
    if (deviceId.present) {
      map['device_id'] = Variable<String>(deviceId.value);
    }
    if (deviceSn.present) {
      map['device_sn'] = Variable<String>(deviceSn.value);
    }
    if (batchName.present) {
      map['batch_name'] = Variable<String>(batchName.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ArchivedWoolBatchesCompanion(')
          ..write('accountId: $accountId, ')
          ..write('ranchId: $ranchId, ')
          ..write('batchId: $batchId, ')
          ..write('deviceId: $deviceId, ')
          ..write('deviceSn: $deviceSn, ')
          ..write('batchName: $batchName, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $WoolRecordsTable extends WoolRecords
    with TableInfo<$WoolRecordsTable, WoolRecord> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $WoolRecordsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _accountIdMeta = const VerificationMeta(
    'accountId',
  );
  @override
  late final GeneratedColumn<String> accountId = GeneratedColumn<String>(
    'account_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _ranchIdMeta = const VerificationMeta(
    'ranchId',
  );
  @override
  late final GeneratedColumn<String> ranchId = GeneratedColumn<String>(
    'ranch_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _recordIdMeta = const VerificationMeta(
    'recordId',
  );
  @override
  late final GeneratedColumn<String> recordId = GeneratedColumn<String>(
    'record_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deviceSnMeta = const VerificationMeta(
    'deviceSn',
  );
  @override
  late final GeneratedColumn<String> deviceSn = GeneratedColumn<String>(
    'device_sn',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _archivedBatchIdMeta = const VerificationMeta(
    'archivedBatchId',
  );
  @override
  late final GeneratedColumn<String> archivedBatchId = GeneratedColumn<String>(
    'archived_batch_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _sourceBatchIdMeta = const VerificationMeta(
    'sourceBatchId',
  );
  @override
  late final GeneratedColumn<int> sourceBatchId = GeneratedColumn<int>(
    'source_batch_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _animalIdMeta = const VerificationMeta(
    'animalId',
  );
  @override
  late final GeneratedColumn<String> animalId = GeneratedColumn<String>(
    'animal_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _recordJsonMeta = const VerificationMeta(
    'recordJson',
  );
  @override
  late final GeneratedColumn<String> recordJson = GeneratedColumn<String>(
    'record_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _statsBinsJsonMeta = const VerificationMeta(
    'statsBinsJson',
  );
  @override
  late final GeneratedColumn<String> statsBinsJson = GeneratedColumn<String>(
    'stats_bins_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _distributionBinsJsonMeta =
      const VerificationMeta('distributionBinsJson');
  @override
  late final GeneratedColumn<String> distributionBinsJson =
      GeneratedColumn<String>(
        'distribution_bins_json',
        aliasedName,
        false,
        type: DriftSqlType.string,
        requiredDuringInsert: true,
      );
  static const VerificationMeta _binWidthUmMeta = const VerificationMeta(
    'binWidthUm',
  );
  @override
  late final GeneratedColumn<double> binWidthUm = GeneratedColumn<double>(
    'bin_width_um',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _originalCountMeta = const VerificationMeta(
    'originalCount',
  );
  @override
  late final GeneratedColumn<int> originalCount = GeneratedColumn<int>(
    'original_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _detailsAvailableMeta = const VerificationMeta(
    'detailsAvailable',
  );
  @override
  late final GeneratedColumn<bool> detailsAvailable = GeneratedColumn<bool>(
    'details_available',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("details_available" IN (0, 1))',
    ),
  );
  @override
  List<GeneratedColumn> get $columns => [
    accountId,
    ranchId,
    recordId,
    deviceSn,
    archivedBatchId,
    sourceBatchId,
    animalId,
    recordJson,
    statsBinsJson,
    distributionBinsJson,
    binWidthUm,
    originalCount,
    detailsAvailable,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'wool_records';
  @override
  VerificationContext validateIntegrity(
    Insertable<WoolRecord> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('account_id')) {
      context.handle(
        _accountIdMeta,
        accountId.isAcceptableOrUnknown(data['account_id']!, _accountIdMeta),
      );
    } else if (isInserting) {
      context.missing(_accountIdMeta);
    }
    if (data.containsKey('ranch_id')) {
      context.handle(
        _ranchIdMeta,
        ranchId.isAcceptableOrUnknown(data['ranch_id']!, _ranchIdMeta),
      );
    } else if (isInserting) {
      context.missing(_ranchIdMeta);
    }
    if (data.containsKey('record_id')) {
      context.handle(
        _recordIdMeta,
        recordId.isAcceptableOrUnknown(data['record_id']!, _recordIdMeta),
      );
    } else if (isInserting) {
      context.missing(_recordIdMeta);
    }
    if (data.containsKey('device_sn')) {
      context.handle(
        _deviceSnMeta,
        deviceSn.isAcceptableOrUnknown(data['device_sn']!, _deviceSnMeta),
      );
    }
    if (data.containsKey('archived_batch_id')) {
      context.handle(
        _archivedBatchIdMeta,
        archivedBatchId.isAcceptableOrUnknown(
          data['archived_batch_id']!,
          _archivedBatchIdMeta,
        ),
      );
    }
    if (data.containsKey('source_batch_id')) {
      context.handle(
        _sourceBatchIdMeta,
        sourceBatchId.isAcceptableOrUnknown(
          data['source_batch_id']!,
          _sourceBatchIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_sourceBatchIdMeta);
    }
    if (data.containsKey('animal_id')) {
      context.handle(
        _animalIdMeta,
        animalId.isAcceptableOrUnknown(data['animal_id']!, _animalIdMeta),
      );
    } else if (isInserting) {
      context.missing(_animalIdMeta);
    }
    if (data.containsKey('record_json')) {
      context.handle(
        _recordJsonMeta,
        recordJson.isAcceptableOrUnknown(data['record_json']!, _recordJsonMeta),
      );
    } else if (isInserting) {
      context.missing(_recordJsonMeta);
    }
    if (data.containsKey('stats_bins_json')) {
      context.handle(
        _statsBinsJsonMeta,
        statsBinsJson.isAcceptableOrUnknown(
          data['stats_bins_json']!,
          _statsBinsJsonMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_statsBinsJsonMeta);
    }
    if (data.containsKey('distribution_bins_json')) {
      context.handle(
        _distributionBinsJsonMeta,
        distributionBinsJson.isAcceptableOrUnknown(
          data['distribution_bins_json']!,
          _distributionBinsJsonMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_distributionBinsJsonMeta);
    }
    if (data.containsKey('bin_width_um')) {
      context.handle(
        _binWidthUmMeta,
        binWidthUm.isAcceptableOrUnknown(
          data['bin_width_um']!,
          _binWidthUmMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_binWidthUmMeta);
    }
    if (data.containsKey('original_count')) {
      context.handle(
        _originalCountMeta,
        originalCount.isAcceptableOrUnknown(
          data['original_count']!,
          _originalCountMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_originalCountMeta);
    }
    if (data.containsKey('details_available')) {
      context.handle(
        _detailsAvailableMeta,
        detailsAvailable.isAcceptableOrUnknown(
          data['details_available']!,
          _detailsAvailableMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_detailsAvailableMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {accountId, ranchId, recordId};
  @override
  WoolRecord map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return WoolRecord(
      accountId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}account_id'],
      )!,
      ranchId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}ranch_id'],
      )!,
      recordId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}record_id'],
      )!,
      deviceSn: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_sn'],
      ),
      archivedBatchId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}archived_batch_id'],
      ),
      sourceBatchId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}source_batch_id'],
      )!,
      animalId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}animal_id'],
      )!,
      recordJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}record_json'],
      )!,
      statsBinsJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}stats_bins_json'],
      )!,
      distributionBinsJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}distribution_bins_json'],
      )!,
      binWidthUm: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}bin_width_um'],
      )!,
      originalCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}original_count'],
      )!,
      detailsAvailable: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}details_available'],
      )!,
    );
  }

  @override
  $WoolRecordsTable createAlias(String alias) {
    return $WoolRecordsTable(attachedDatabase, alias);
  }
}

class WoolRecord extends DataClass implements Insertable<WoolRecord> {
  final String accountId;
  final String ranchId;
  final String recordId;
  final String? deviceSn;
  final String? archivedBatchId;
  final int sourceBatchId;
  final String animalId;
  final String recordJson;
  final String statsBinsJson;
  final String distributionBinsJson;
  final double binWidthUm;
  final int originalCount;
  final bool detailsAvailable;
  const WoolRecord({
    required this.accountId,
    required this.ranchId,
    required this.recordId,
    this.deviceSn,
    this.archivedBatchId,
    required this.sourceBatchId,
    required this.animalId,
    required this.recordJson,
    required this.statsBinsJson,
    required this.distributionBinsJson,
    required this.binWidthUm,
    required this.originalCount,
    required this.detailsAvailable,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['account_id'] = Variable<String>(accountId);
    map['ranch_id'] = Variable<String>(ranchId);
    map['record_id'] = Variable<String>(recordId);
    if (!nullToAbsent || deviceSn != null) {
      map['device_sn'] = Variable<String>(deviceSn);
    }
    if (!nullToAbsent || archivedBatchId != null) {
      map['archived_batch_id'] = Variable<String>(archivedBatchId);
    }
    map['source_batch_id'] = Variable<int>(sourceBatchId);
    map['animal_id'] = Variable<String>(animalId);
    map['record_json'] = Variable<String>(recordJson);
    map['stats_bins_json'] = Variable<String>(statsBinsJson);
    map['distribution_bins_json'] = Variable<String>(distributionBinsJson);
    map['bin_width_um'] = Variable<double>(binWidthUm);
    map['original_count'] = Variable<int>(originalCount);
    map['details_available'] = Variable<bool>(detailsAvailable);
    return map;
  }

  WoolRecordsCompanion toCompanion(bool nullToAbsent) {
    return WoolRecordsCompanion(
      accountId: Value(accountId),
      ranchId: Value(ranchId),
      recordId: Value(recordId),
      deviceSn: deviceSn == null && nullToAbsent
          ? const Value.absent()
          : Value(deviceSn),
      archivedBatchId: archivedBatchId == null && nullToAbsent
          ? const Value.absent()
          : Value(archivedBatchId),
      sourceBatchId: Value(sourceBatchId),
      animalId: Value(animalId),
      recordJson: Value(recordJson),
      statsBinsJson: Value(statsBinsJson),
      distributionBinsJson: Value(distributionBinsJson),
      binWidthUm: Value(binWidthUm),
      originalCount: Value(originalCount),
      detailsAvailable: Value(detailsAvailable),
    );
  }

  factory WoolRecord.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return WoolRecord(
      accountId: serializer.fromJson<String>(json['accountId']),
      ranchId: serializer.fromJson<String>(json['ranchId']),
      recordId: serializer.fromJson<String>(json['recordId']),
      deviceSn: serializer.fromJson<String?>(json['deviceSn']),
      archivedBatchId: serializer.fromJson<String?>(json['archivedBatchId']),
      sourceBatchId: serializer.fromJson<int>(json['sourceBatchId']),
      animalId: serializer.fromJson<String>(json['animalId']),
      recordJson: serializer.fromJson<String>(json['recordJson']),
      statsBinsJson: serializer.fromJson<String>(json['statsBinsJson']),
      distributionBinsJson: serializer.fromJson<String>(
        json['distributionBinsJson'],
      ),
      binWidthUm: serializer.fromJson<double>(json['binWidthUm']),
      originalCount: serializer.fromJson<int>(json['originalCount']),
      detailsAvailable: serializer.fromJson<bool>(json['detailsAvailable']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'accountId': serializer.toJson<String>(accountId),
      'ranchId': serializer.toJson<String>(ranchId),
      'recordId': serializer.toJson<String>(recordId),
      'deviceSn': serializer.toJson<String?>(deviceSn),
      'archivedBatchId': serializer.toJson<String?>(archivedBatchId),
      'sourceBatchId': serializer.toJson<int>(sourceBatchId),
      'animalId': serializer.toJson<String>(animalId),
      'recordJson': serializer.toJson<String>(recordJson),
      'statsBinsJson': serializer.toJson<String>(statsBinsJson),
      'distributionBinsJson': serializer.toJson<String>(distributionBinsJson),
      'binWidthUm': serializer.toJson<double>(binWidthUm),
      'originalCount': serializer.toJson<int>(originalCount),
      'detailsAvailable': serializer.toJson<bool>(detailsAvailable),
    };
  }

  WoolRecord copyWith({
    String? accountId,
    String? ranchId,
    String? recordId,
    Value<String?> deviceSn = const Value.absent(),
    Value<String?> archivedBatchId = const Value.absent(),
    int? sourceBatchId,
    String? animalId,
    String? recordJson,
    String? statsBinsJson,
    String? distributionBinsJson,
    double? binWidthUm,
    int? originalCount,
    bool? detailsAvailable,
  }) => WoolRecord(
    accountId: accountId ?? this.accountId,
    ranchId: ranchId ?? this.ranchId,
    recordId: recordId ?? this.recordId,
    deviceSn: deviceSn.present ? deviceSn.value : this.deviceSn,
    archivedBatchId: archivedBatchId.present
        ? archivedBatchId.value
        : this.archivedBatchId,
    sourceBatchId: sourceBatchId ?? this.sourceBatchId,
    animalId: animalId ?? this.animalId,
    recordJson: recordJson ?? this.recordJson,
    statsBinsJson: statsBinsJson ?? this.statsBinsJson,
    distributionBinsJson: distributionBinsJson ?? this.distributionBinsJson,
    binWidthUm: binWidthUm ?? this.binWidthUm,
    originalCount: originalCount ?? this.originalCount,
    detailsAvailable: detailsAvailable ?? this.detailsAvailable,
  );
  WoolRecord copyWithCompanion(WoolRecordsCompanion data) {
    return WoolRecord(
      accountId: data.accountId.present ? data.accountId.value : this.accountId,
      ranchId: data.ranchId.present ? data.ranchId.value : this.ranchId,
      recordId: data.recordId.present ? data.recordId.value : this.recordId,
      deviceSn: data.deviceSn.present ? data.deviceSn.value : this.deviceSn,
      archivedBatchId: data.archivedBatchId.present
          ? data.archivedBatchId.value
          : this.archivedBatchId,
      sourceBatchId: data.sourceBatchId.present
          ? data.sourceBatchId.value
          : this.sourceBatchId,
      animalId: data.animalId.present ? data.animalId.value : this.animalId,
      recordJson: data.recordJson.present
          ? data.recordJson.value
          : this.recordJson,
      statsBinsJson: data.statsBinsJson.present
          ? data.statsBinsJson.value
          : this.statsBinsJson,
      distributionBinsJson: data.distributionBinsJson.present
          ? data.distributionBinsJson.value
          : this.distributionBinsJson,
      binWidthUm: data.binWidthUm.present
          ? data.binWidthUm.value
          : this.binWidthUm,
      originalCount: data.originalCount.present
          ? data.originalCount.value
          : this.originalCount,
      detailsAvailable: data.detailsAvailable.present
          ? data.detailsAvailable.value
          : this.detailsAvailable,
    );
  }

  @override
  String toString() {
    return (StringBuffer('WoolRecord(')
          ..write('accountId: $accountId, ')
          ..write('ranchId: $ranchId, ')
          ..write('recordId: $recordId, ')
          ..write('deviceSn: $deviceSn, ')
          ..write('archivedBatchId: $archivedBatchId, ')
          ..write('sourceBatchId: $sourceBatchId, ')
          ..write('animalId: $animalId, ')
          ..write('recordJson: $recordJson, ')
          ..write('statsBinsJson: $statsBinsJson, ')
          ..write('distributionBinsJson: $distributionBinsJson, ')
          ..write('binWidthUm: $binWidthUm, ')
          ..write('originalCount: $originalCount, ')
          ..write('detailsAvailable: $detailsAvailable')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    accountId,
    ranchId,
    recordId,
    deviceSn,
    archivedBatchId,
    sourceBatchId,
    animalId,
    recordJson,
    statsBinsJson,
    distributionBinsJson,
    binWidthUm,
    originalCount,
    detailsAvailable,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is WoolRecord &&
          other.accountId == this.accountId &&
          other.ranchId == this.ranchId &&
          other.recordId == this.recordId &&
          other.deviceSn == this.deviceSn &&
          other.archivedBatchId == this.archivedBatchId &&
          other.sourceBatchId == this.sourceBatchId &&
          other.animalId == this.animalId &&
          other.recordJson == this.recordJson &&
          other.statsBinsJson == this.statsBinsJson &&
          other.distributionBinsJson == this.distributionBinsJson &&
          other.binWidthUm == this.binWidthUm &&
          other.originalCount == this.originalCount &&
          other.detailsAvailable == this.detailsAvailable);
}

class WoolRecordsCompanion extends UpdateCompanion<WoolRecord> {
  final Value<String> accountId;
  final Value<String> ranchId;
  final Value<String> recordId;
  final Value<String?> deviceSn;
  final Value<String?> archivedBatchId;
  final Value<int> sourceBatchId;
  final Value<String> animalId;
  final Value<String> recordJson;
  final Value<String> statsBinsJson;
  final Value<String> distributionBinsJson;
  final Value<double> binWidthUm;
  final Value<int> originalCount;
  final Value<bool> detailsAvailable;
  final Value<int> rowid;
  const WoolRecordsCompanion({
    this.accountId = const Value.absent(),
    this.ranchId = const Value.absent(),
    this.recordId = const Value.absent(),
    this.deviceSn = const Value.absent(),
    this.archivedBatchId = const Value.absent(),
    this.sourceBatchId = const Value.absent(),
    this.animalId = const Value.absent(),
    this.recordJson = const Value.absent(),
    this.statsBinsJson = const Value.absent(),
    this.distributionBinsJson = const Value.absent(),
    this.binWidthUm = const Value.absent(),
    this.originalCount = const Value.absent(),
    this.detailsAvailable = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  WoolRecordsCompanion.insert({
    required String accountId,
    required String ranchId,
    required String recordId,
    this.deviceSn = const Value.absent(),
    this.archivedBatchId = const Value.absent(),
    required int sourceBatchId,
    required String animalId,
    required String recordJson,
    required String statsBinsJson,
    required String distributionBinsJson,
    required double binWidthUm,
    required int originalCount,
    required bool detailsAvailable,
    this.rowid = const Value.absent(),
  }) : accountId = Value(accountId),
       ranchId = Value(ranchId),
       recordId = Value(recordId),
       sourceBatchId = Value(sourceBatchId),
       animalId = Value(animalId),
       recordJson = Value(recordJson),
       statsBinsJson = Value(statsBinsJson),
       distributionBinsJson = Value(distributionBinsJson),
       binWidthUm = Value(binWidthUm),
       originalCount = Value(originalCount),
       detailsAvailable = Value(detailsAvailable);
  static Insertable<WoolRecord> custom({
    Expression<String>? accountId,
    Expression<String>? ranchId,
    Expression<String>? recordId,
    Expression<String>? deviceSn,
    Expression<String>? archivedBatchId,
    Expression<int>? sourceBatchId,
    Expression<String>? animalId,
    Expression<String>? recordJson,
    Expression<String>? statsBinsJson,
    Expression<String>? distributionBinsJson,
    Expression<double>? binWidthUm,
    Expression<int>? originalCount,
    Expression<bool>? detailsAvailable,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (accountId != null) 'account_id': accountId,
      if (ranchId != null) 'ranch_id': ranchId,
      if (recordId != null) 'record_id': recordId,
      if (deviceSn != null) 'device_sn': deviceSn,
      if (archivedBatchId != null) 'archived_batch_id': archivedBatchId,
      if (sourceBatchId != null) 'source_batch_id': sourceBatchId,
      if (animalId != null) 'animal_id': animalId,
      if (recordJson != null) 'record_json': recordJson,
      if (statsBinsJson != null) 'stats_bins_json': statsBinsJson,
      if (distributionBinsJson != null)
        'distribution_bins_json': distributionBinsJson,
      if (binWidthUm != null) 'bin_width_um': binWidthUm,
      if (originalCount != null) 'original_count': originalCount,
      if (detailsAvailable != null) 'details_available': detailsAvailable,
      if (rowid != null) 'rowid': rowid,
    });
  }

  WoolRecordsCompanion copyWith({
    Value<String>? accountId,
    Value<String>? ranchId,
    Value<String>? recordId,
    Value<String?>? deviceSn,
    Value<String?>? archivedBatchId,
    Value<int>? sourceBatchId,
    Value<String>? animalId,
    Value<String>? recordJson,
    Value<String>? statsBinsJson,
    Value<String>? distributionBinsJson,
    Value<double>? binWidthUm,
    Value<int>? originalCount,
    Value<bool>? detailsAvailable,
    Value<int>? rowid,
  }) {
    return WoolRecordsCompanion(
      accountId: accountId ?? this.accountId,
      ranchId: ranchId ?? this.ranchId,
      recordId: recordId ?? this.recordId,
      deviceSn: deviceSn ?? this.deviceSn,
      archivedBatchId: archivedBatchId ?? this.archivedBatchId,
      sourceBatchId: sourceBatchId ?? this.sourceBatchId,
      animalId: animalId ?? this.animalId,
      recordJson: recordJson ?? this.recordJson,
      statsBinsJson: statsBinsJson ?? this.statsBinsJson,
      distributionBinsJson: distributionBinsJson ?? this.distributionBinsJson,
      binWidthUm: binWidthUm ?? this.binWidthUm,
      originalCount: originalCount ?? this.originalCount,
      detailsAvailable: detailsAvailable ?? this.detailsAvailable,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (accountId.present) {
      map['account_id'] = Variable<String>(accountId.value);
    }
    if (ranchId.present) {
      map['ranch_id'] = Variable<String>(ranchId.value);
    }
    if (recordId.present) {
      map['record_id'] = Variable<String>(recordId.value);
    }
    if (deviceSn.present) {
      map['device_sn'] = Variable<String>(deviceSn.value);
    }
    if (archivedBatchId.present) {
      map['archived_batch_id'] = Variable<String>(archivedBatchId.value);
    }
    if (sourceBatchId.present) {
      map['source_batch_id'] = Variable<int>(sourceBatchId.value);
    }
    if (animalId.present) {
      map['animal_id'] = Variable<String>(animalId.value);
    }
    if (recordJson.present) {
      map['record_json'] = Variable<String>(recordJson.value);
    }
    if (statsBinsJson.present) {
      map['stats_bins_json'] = Variable<String>(statsBinsJson.value);
    }
    if (distributionBinsJson.present) {
      map['distribution_bins_json'] = Variable<String>(
        distributionBinsJson.value,
      );
    }
    if (binWidthUm.present) {
      map['bin_width_um'] = Variable<double>(binWidthUm.value);
    }
    if (originalCount.present) {
      map['original_count'] = Variable<int>(originalCount.value);
    }
    if (detailsAvailable.present) {
      map['details_available'] = Variable<bool>(detailsAvailable.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('WoolRecordsCompanion(')
          ..write('accountId: $accountId, ')
          ..write('ranchId: $ranchId, ')
          ..write('recordId: $recordId, ')
          ..write('deviceSn: $deviceSn, ')
          ..write('archivedBatchId: $archivedBatchId, ')
          ..write('sourceBatchId: $sourceBatchId, ')
          ..write('animalId: $animalId, ')
          ..write('recordJson: $recordJson, ')
          ..write('statsBinsJson: $statsBinsJson, ')
          ..write('distributionBinsJson: $distributionBinsJson, ')
          ..write('binWidthUm: $binWidthUm, ')
          ..write('originalCount: $originalCount, ')
          ..write('detailsAvailable: $detailsAvailable, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $AckQueueTable extends AckQueue
    with TableInfo<$AckQueueTable, AckQueueData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AckQueueTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _accountIdMeta = const VerificationMeta(
    'accountId',
  );
  @override
  late final GeneratedColumn<String> accountId = GeneratedColumn<String>(
    'account_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _ranchIdMeta = const VerificationMeta(
    'ranchId',
  );
  @override
  late final GeneratedColumn<String> ranchId = GeneratedColumn<String>(
    'ranch_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deviceSnMeta = const VerificationMeta(
    'deviceSn',
  );
  @override
  late final GeneratedColumn<String> deviceSn = GeneratedColumn<String>(
    'device_sn',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _recordIdMeta = const VerificationMeta(
    'recordId',
  );
  @override
  late final GeneratedColumn<String> recordId = GeneratedColumn<String>(
    'record_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sourceBatchIdMeta = const VerificationMeta(
    'sourceBatchId',
  );
  @override
  late final GeneratedColumn<int> sourceBatchId = GeneratedColumn<int>(
    'source_batch_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _payloadSha256Meta = const VerificationMeta(
    'payloadSha256',
  );
  @override
  late final GeneratedColumn<String> payloadSha256 = GeneratedColumn<String>(
    'payload_sha256',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('pending'),
  );
  static const VerificationMeta _attemptsMeta = const VerificationMeta(
    'attempts',
  );
  @override
  late final GeneratedColumn<int> attempts = GeneratedColumn<int>(
    'attempts',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _nextAttemptAtMeta = const VerificationMeta(
    'nextAttemptAt',
  );
  @override
  late final GeneratedColumn<DateTime> nextAttemptAt =
      GeneratedColumn<DateTime>(
        'next_attempt_at',
        aliasedName,
        true,
        type: DriftSqlType.dateTime,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _errorCodeMeta = const VerificationMeta(
    'errorCode',
  );
  @override
  late final GeneratedColumn<String> errorCode = GeneratedColumn<String>(
    'error_code',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    accountId,
    ranchId,
    deviceSn,
    recordId,
    sourceBatchId,
    payloadSha256,
    status,
    attempts,
    nextAttemptAt,
    errorCode,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'ack_queue';
  @override
  VerificationContext validateIntegrity(
    Insertable<AckQueueData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('account_id')) {
      context.handle(
        _accountIdMeta,
        accountId.isAcceptableOrUnknown(data['account_id']!, _accountIdMeta),
      );
    } else if (isInserting) {
      context.missing(_accountIdMeta);
    }
    if (data.containsKey('ranch_id')) {
      context.handle(
        _ranchIdMeta,
        ranchId.isAcceptableOrUnknown(data['ranch_id']!, _ranchIdMeta),
      );
    } else if (isInserting) {
      context.missing(_ranchIdMeta);
    }
    if (data.containsKey('device_sn')) {
      context.handle(
        _deviceSnMeta,
        deviceSn.isAcceptableOrUnknown(data['device_sn']!, _deviceSnMeta),
      );
    } else if (isInserting) {
      context.missing(_deviceSnMeta);
    }
    if (data.containsKey('record_id')) {
      context.handle(
        _recordIdMeta,
        recordId.isAcceptableOrUnknown(data['record_id']!, _recordIdMeta),
      );
    } else if (isInserting) {
      context.missing(_recordIdMeta);
    }
    if (data.containsKey('source_batch_id')) {
      context.handle(
        _sourceBatchIdMeta,
        sourceBatchId.isAcceptableOrUnknown(
          data['source_batch_id']!,
          _sourceBatchIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_sourceBatchIdMeta);
    }
    if (data.containsKey('payload_sha256')) {
      context.handle(
        _payloadSha256Meta,
        payloadSha256.isAcceptableOrUnknown(
          data['payload_sha256']!,
          _payloadSha256Meta,
        ),
      );
    }
    if (data.containsKey('status')) {
      context.handle(
        _statusMeta,
        status.isAcceptableOrUnknown(data['status']!, _statusMeta),
      );
    }
    if (data.containsKey('attempts')) {
      context.handle(
        _attemptsMeta,
        attempts.isAcceptableOrUnknown(data['attempts']!, _attemptsMeta),
      );
    }
    if (data.containsKey('next_attempt_at')) {
      context.handle(
        _nextAttemptAtMeta,
        nextAttemptAt.isAcceptableOrUnknown(
          data['next_attempt_at']!,
          _nextAttemptAtMeta,
        ),
      );
    }
    if (data.containsKey('error_code')) {
      context.handle(
        _errorCodeMeta,
        errorCode.isAcceptableOrUnknown(data['error_code']!, _errorCodeMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {
    accountId,
    ranchId,
    deviceSn,
    recordId,
  };
  @override
  AckQueueData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AckQueueData(
      accountId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}account_id'],
      )!,
      ranchId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}ranch_id'],
      )!,
      deviceSn: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_sn'],
      )!,
      recordId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}record_id'],
      )!,
      sourceBatchId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}source_batch_id'],
      )!,
      payloadSha256: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}payload_sha256'],
      ),
      status: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}status'],
      )!,
      attempts: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}attempts'],
      )!,
      nextAttemptAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}next_attempt_at'],
      ),
      errorCode: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}error_code'],
      ),
    );
  }

  @override
  $AckQueueTable createAlias(String alias) {
    return $AckQueueTable(attachedDatabase, alias);
  }
}

class AckQueueData extends DataClass implements Insertable<AckQueueData> {
  final String accountId;
  final String ranchId;
  final String deviceSn;
  final String recordId;
  final int sourceBatchId;
  final String? payloadSha256;
  final String status;
  final int attempts;
  final DateTime? nextAttemptAt;
  final String? errorCode;
  const AckQueueData({
    required this.accountId,
    required this.ranchId,
    required this.deviceSn,
    required this.recordId,
    required this.sourceBatchId,
    this.payloadSha256,
    required this.status,
    required this.attempts,
    this.nextAttemptAt,
    this.errorCode,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['account_id'] = Variable<String>(accountId);
    map['ranch_id'] = Variable<String>(ranchId);
    map['device_sn'] = Variable<String>(deviceSn);
    map['record_id'] = Variable<String>(recordId);
    map['source_batch_id'] = Variable<int>(sourceBatchId);
    if (!nullToAbsent || payloadSha256 != null) {
      map['payload_sha256'] = Variable<String>(payloadSha256);
    }
    map['status'] = Variable<String>(status);
    map['attempts'] = Variable<int>(attempts);
    if (!nullToAbsent || nextAttemptAt != null) {
      map['next_attempt_at'] = Variable<DateTime>(nextAttemptAt);
    }
    if (!nullToAbsent || errorCode != null) {
      map['error_code'] = Variable<String>(errorCode);
    }
    return map;
  }

  AckQueueCompanion toCompanion(bool nullToAbsent) {
    return AckQueueCompanion(
      accountId: Value(accountId),
      ranchId: Value(ranchId),
      deviceSn: Value(deviceSn),
      recordId: Value(recordId),
      sourceBatchId: Value(sourceBatchId),
      payloadSha256: payloadSha256 == null && nullToAbsent
          ? const Value.absent()
          : Value(payloadSha256),
      status: Value(status),
      attempts: Value(attempts),
      nextAttemptAt: nextAttemptAt == null && nullToAbsent
          ? const Value.absent()
          : Value(nextAttemptAt),
      errorCode: errorCode == null && nullToAbsent
          ? const Value.absent()
          : Value(errorCode),
    );
  }

  factory AckQueueData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AckQueueData(
      accountId: serializer.fromJson<String>(json['accountId']),
      ranchId: serializer.fromJson<String>(json['ranchId']),
      deviceSn: serializer.fromJson<String>(json['deviceSn']),
      recordId: serializer.fromJson<String>(json['recordId']),
      sourceBatchId: serializer.fromJson<int>(json['sourceBatchId']),
      payloadSha256: serializer.fromJson<String?>(json['payloadSha256']),
      status: serializer.fromJson<String>(json['status']),
      attempts: serializer.fromJson<int>(json['attempts']),
      nextAttemptAt: serializer.fromJson<DateTime?>(json['nextAttemptAt']),
      errorCode: serializer.fromJson<String?>(json['errorCode']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'accountId': serializer.toJson<String>(accountId),
      'ranchId': serializer.toJson<String>(ranchId),
      'deviceSn': serializer.toJson<String>(deviceSn),
      'recordId': serializer.toJson<String>(recordId),
      'sourceBatchId': serializer.toJson<int>(sourceBatchId),
      'payloadSha256': serializer.toJson<String?>(payloadSha256),
      'status': serializer.toJson<String>(status),
      'attempts': serializer.toJson<int>(attempts),
      'nextAttemptAt': serializer.toJson<DateTime?>(nextAttemptAt),
      'errorCode': serializer.toJson<String?>(errorCode),
    };
  }

  AckQueueData copyWith({
    String? accountId,
    String? ranchId,
    String? deviceSn,
    String? recordId,
    int? sourceBatchId,
    Value<String?> payloadSha256 = const Value.absent(),
    String? status,
    int? attempts,
    Value<DateTime?> nextAttemptAt = const Value.absent(),
    Value<String?> errorCode = const Value.absent(),
  }) => AckQueueData(
    accountId: accountId ?? this.accountId,
    ranchId: ranchId ?? this.ranchId,
    deviceSn: deviceSn ?? this.deviceSn,
    recordId: recordId ?? this.recordId,
    sourceBatchId: sourceBatchId ?? this.sourceBatchId,
    payloadSha256: payloadSha256.present
        ? payloadSha256.value
        : this.payloadSha256,
    status: status ?? this.status,
    attempts: attempts ?? this.attempts,
    nextAttemptAt: nextAttemptAt.present
        ? nextAttemptAt.value
        : this.nextAttemptAt,
    errorCode: errorCode.present ? errorCode.value : this.errorCode,
  );
  AckQueueData copyWithCompanion(AckQueueCompanion data) {
    return AckQueueData(
      accountId: data.accountId.present ? data.accountId.value : this.accountId,
      ranchId: data.ranchId.present ? data.ranchId.value : this.ranchId,
      deviceSn: data.deviceSn.present ? data.deviceSn.value : this.deviceSn,
      recordId: data.recordId.present ? data.recordId.value : this.recordId,
      sourceBatchId: data.sourceBatchId.present
          ? data.sourceBatchId.value
          : this.sourceBatchId,
      payloadSha256: data.payloadSha256.present
          ? data.payloadSha256.value
          : this.payloadSha256,
      status: data.status.present ? data.status.value : this.status,
      attempts: data.attempts.present ? data.attempts.value : this.attempts,
      nextAttemptAt: data.nextAttemptAt.present
          ? data.nextAttemptAt.value
          : this.nextAttemptAt,
      errorCode: data.errorCode.present ? data.errorCode.value : this.errorCode,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AckQueueData(')
          ..write('accountId: $accountId, ')
          ..write('ranchId: $ranchId, ')
          ..write('deviceSn: $deviceSn, ')
          ..write('recordId: $recordId, ')
          ..write('sourceBatchId: $sourceBatchId, ')
          ..write('payloadSha256: $payloadSha256, ')
          ..write('status: $status, ')
          ..write('attempts: $attempts, ')
          ..write('nextAttemptAt: $nextAttemptAt, ')
          ..write('errorCode: $errorCode')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    accountId,
    ranchId,
    deviceSn,
    recordId,
    sourceBatchId,
    payloadSha256,
    status,
    attempts,
    nextAttemptAt,
    errorCode,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AckQueueData &&
          other.accountId == this.accountId &&
          other.ranchId == this.ranchId &&
          other.deviceSn == this.deviceSn &&
          other.recordId == this.recordId &&
          other.sourceBatchId == this.sourceBatchId &&
          other.payloadSha256 == this.payloadSha256 &&
          other.status == this.status &&
          other.attempts == this.attempts &&
          other.nextAttemptAt == this.nextAttemptAt &&
          other.errorCode == this.errorCode);
}

class AckQueueCompanion extends UpdateCompanion<AckQueueData> {
  final Value<String> accountId;
  final Value<String> ranchId;
  final Value<String> deviceSn;
  final Value<String> recordId;
  final Value<int> sourceBatchId;
  final Value<String?> payloadSha256;
  final Value<String> status;
  final Value<int> attempts;
  final Value<DateTime?> nextAttemptAt;
  final Value<String?> errorCode;
  final Value<int> rowid;
  const AckQueueCompanion({
    this.accountId = const Value.absent(),
    this.ranchId = const Value.absent(),
    this.deviceSn = const Value.absent(),
    this.recordId = const Value.absent(),
    this.sourceBatchId = const Value.absent(),
    this.payloadSha256 = const Value.absent(),
    this.status = const Value.absent(),
    this.attempts = const Value.absent(),
    this.nextAttemptAt = const Value.absent(),
    this.errorCode = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AckQueueCompanion.insert({
    required String accountId,
    required String ranchId,
    required String deviceSn,
    required String recordId,
    required int sourceBatchId,
    this.payloadSha256 = const Value.absent(),
    this.status = const Value.absent(),
    this.attempts = const Value.absent(),
    this.nextAttemptAt = const Value.absent(),
    this.errorCode = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : accountId = Value(accountId),
       ranchId = Value(ranchId),
       deviceSn = Value(deviceSn),
       recordId = Value(recordId),
       sourceBatchId = Value(sourceBatchId);
  static Insertable<AckQueueData> custom({
    Expression<String>? accountId,
    Expression<String>? ranchId,
    Expression<String>? deviceSn,
    Expression<String>? recordId,
    Expression<int>? sourceBatchId,
    Expression<String>? payloadSha256,
    Expression<String>? status,
    Expression<int>? attempts,
    Expression<DateTime>? nextAttemptAt,
    Expression<String>? errorCode,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (accountId != null) 'account_id': accountId,
      if (ranchId != null) 'ranch_id': ranchId,
      if (deviceSn != null) 'device_sn': deviceSn,
      if (recordId != null) 'record_id': recordId,
      if (sourceBatchId != null) 'source_batch_id': sourceBatchId,
      if (payloadSha256 != null) 'payload_sha256': payloadSha256,
      if (status != null) 'status': status,
      if (attempts != null) 'attempts': attempts,
      if (nextAttemptAt != null) 'next_attempt_at': nextAttemptAt,
      if (errorCode != null) 'error_code': errorCode,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AckQueueCompanion copyWith({
    Value<String>? accountId,
    Value<String>? ranchId,
    Value<String>? deviceSn,
    Value<String>? recordId,
    Value<int>? sourceBatchId,
    Value<String?>? payloadSha256,
    Value<String>? status,
    Value<int>? attempts,
    Value<DateTime?>? nextAttemptAt,
    Value<String?>? errorCode,
    Value<int>? rowid,
  }) {
    return AckQueueCompanion(
      accountId: accountId ?? this.accountId,
      ranchId: ranchId ?? this.ranchId,
      deviceSn: deviceSn ?? this.deviceSn,
      recordId: recordId ?? this.recordId,
      sourceBatchId: sourceBatchId ?? this.sourceBatchId,
      payloadSha256: payloadSha256 ?? this.payloadSha256,
      status: status ?? this.status,
      attempts: attempts ?? this.attempts,
      nextAttemptAt: nextAttemptAt ?? this.nextAttemptAt,
      errorCode: errorCode ?? this.errorCode,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (accountId.present) {
      map['account_id'] = Variable<String>(accountId.value);
    }
    if (ranchId.present) {
      map['ranch_id'] = Variable<String>(ranchId.value);
    }
    if (deviceSn.present) {
      map['device_sn'] = Variable<String>(deviceSn.value);
    }
    if (recordId.present) {
      map['record_id'] = Variable<String>(recordId.value);
    }
    if (sourceBatchId.present) {
      map['source_batch_id'] = Variable<int>(sourceBatchId.value);
    }
    if (payloadSha256.present) {
      map['payload_sha256'] = Variable<String>(payloadSha256.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (attempts.present) {
      map['attempts'] = Variable<int>(attempts.value);
    }
    if (nextAttemptAt.present) {
      map['next_attempt_at'] = Variable<DateTime>(nextAttemptAt.value);
    }
    if (errorCode.present) {
      map['error_code'] = Variable<String>(errorCode.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AckQueueCompanion(')
          ..write('accountId: $accountId, ')
          ..write('ranchId: $ranchId, ')
          ..write('deviceSn: $deviceSn, ')
          ..write('recordId: $recordId, ')
          ..write('sourceBatchId: $sourceBatchId, ')
          ..write('payloadSha256: $payloadSha256, ')
          ..write('status: $status, ')
          ..write('attempts: $attempts, ')
          ..write('nextAttemptAt: $nextAttemptAt, ')
          ..write('errorCode: $errorCode, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $CloudQueueTable extends CloudQueue
    with TableInfo<$CloudQueueTable, CloudQueueData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $CloudQueueTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _accountIdMeta = const VerificationMeta(
    'accountId',
  );
  @override
  late final GeneratedColumn<String> accountId = GeneratedColumn<String>(
    'account_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _ranchIdMeta = const VerificationMeta(
    'ranchId',
  );
  @override
  late final GeneratedColumn<String> ranchId = GeneratedColumn<String>(
    'ranch_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _recordIdMeta = const VerificationMeta(
    'recordId',
  );
  @override
  late final GeneratedColumn<String> recordId = GeneratedColumn<String>(
    'record_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('pending'),
  );
  static const VerificationMeta _attemptsMeta = const VerificationMeta(
    'attempts',
  );
  @override
  late final GeneratedColumn<int> attempts = GeneratedColumn<int>(
    'attempts',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _nextAttemptAtMeta = const VerificationMeta(
    'nextAttemptAt',
  );
  @override
  late final GeneratedColumn<DateTime> nextAttemptAt =
      GeneratedColumn<DateTime>(
        'next_attempt_at',
        aliasedName,
        true,
        type: DriftSqlType.dateTime,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _errorCodeMeta = const VerificationMeta(
    'errorCode',
  );
  @override
  late final GeneratedColumn<String> errorCode = GeneratedColumn<String>(
    'error_code',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    accountId,
    ranchId,
    recordId,
    status,
    attempts,
    nextAttemptAt,
    errorCode,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'cloud_queue';
  @override
  VerificationContext validateIntegrity(
    Insertable<CloudQueueData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('account_id')) {
      context.handle(
        _accountIdMeta,
        accountId.isAcceptableOrUnknown(data['account_id']!, _accountIdMeta),
      );
    } else if (isInserting) {
      context.missing(_accountIdMeta);
    }
    if (data.containsKey('ranch_id')) {
      context.handle(
        _ranchIdMeta,
        ranchId.isAcceptableOrUnknown(data['ranch_id']!, _ranchIdMeta),
      );
    } else if (isInserting) {
      context.missing(_ranchIdMeta);
    }
    if (data.containsKey('record_id')) {
      context.handle(
        _recordIdMeta,
        recordId.isAcceptableOrUnknown(data['record_id']!, _recordIdMeta),
      );
    } else if (isInserting) {
      context.missing(_recordIdMeta);
    }
    if (data.containsKey('status')) {
      context.handle(
        _statusMeta,
        status.isAcceptableOrUnknown(data['status']!, _statusMeta),
      );
    }
    if (data.containsKey('attempts')) {
      context.handle(
        _attemptsMeta,
        attempts.isAcceptableOrUnknown(data['attempts']!, _attemptsMeta),
      );
    }
    if (data.containsKey('next_attempt_at')) {
      context.handle(
        _nextAttemptAtMeta,
        nextAttemptAt.isAcceptableOrUnknown(
          data['next_attempt_at']!,
          _nextAttemptAtMeta,
        ),
      );
    }
    if (data.containsKey('error_code')) {
      context.handle(
        _errorCodeMeta,
        errorCode.isAcceptableOrUnknown(data['error_code']!, _errorCodeMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {accountId, ranchId, recordId};
  @override
  CloudQueueData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return CloudQueueData(
      accountId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}account_id'],
      )!,
      ranchId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}ranch_id'],
      )!,
      recordId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}record_id'],
      )!,
      status: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}status'],
      )!,
      attempts: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}attempts'],
      )!,
      nextAttemptAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}next_attempt_at'],
      ),
      errorCode: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}error_code'],
      ),
    );
  }

  @override
  $CloudQueueTable createAlias(String alias) {
    return $CloudQueueTable(attachedDatabase, alias);
  }
}

class CloudQueueData extends DataClass implements Insertable<CloudQueueData> {
  final String accountId;
  final String ranchId;
  final String recordId;
  final String status;
  final int attempts;
  final DateTime? nextAttemptAt;
  final String? errorCode;
  const CloudQueueData({
    required this.accountId,
    required this.ranchId,
    required this.recordId,
    required this.status,
    required this.attempts,
    this.nextAttemptAt,
    this.errorCode,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['account_id'] = Variable<String>(accountId);
    map['ranch_id'] = Variable<String>(ranchId);
    map['record_id'] = Variable<String>(recordId);
    map['status'] = Variable<String>(status);
    map['attempts'] = Variable<int>(attempts);
    if (!nullToAbsent || nextAttemptAt != null) {
      map['next_attempt_at'] = Variable<DateTime>(nextAttemptAt);
    }
    if (!nullToAbsent || errorCode != null) {
      map['error_code'] = Variable<String>(errorCode);
    }
    return map;
  }

  CloudQueueCompanion toCompanion(bool nullToAbsent) {
    return CloudQueueCompanion(
      accountId: Value(accountId),
      ranchId: Value(ranchId),
      recordId: Value(recordId),
      status: Value(status),
      attempts: Value(attempts),
      nextAttemptAt: nextAttemptAt == null && nullToAbsent
          ? const Value.absent()
          : Value(nextAttemptAt),
      errorCode: errorCode == null && nullToAbsent
          ? const Value.absent()
          : Value(errorCode),
    );
  }

  factory CloudQueueData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return CloudQueueData(
      accountId: serializer.fromJson<String>(json['accountId']),
      ranchId: serializer.fromJson<String>(json['ranchId']),
      recordId: serializer.fromJson<String>(json['recordId']),
      status: serializer.fromJson<String>(json['status']),
      attempts: serializer.fromJson<int>(json['attempts']),
      nextAttemptAt: serializer.fromJson<DateTime?>(json['nextAttemptAt']),
      errorCode: serializer.fromJson<String?>(json['errorCode']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'accountId': serializer.toJson<String>(accountId),
      'ranchId': serializer.toJson<String>(ranchId),
      'recordId': serializer.toJson<String>(recordId),
      'status': serializer.toJson<String>(status),
      'attempts': serializer.toJson<int>(attempts),
      'nextAttemptAt': serializer.toJson<DateTime?>(nextAttemptAt),
      'errorCode': serializer.toJson<String?>(errorCode),
    };
  }

  CloudQueueData copyWith({
    String? accountId,
    String? ranchId,
    String? recordId,
    String? status,
    int? attempts,
    Value<DateTime?> nextAttemptAt = const Value.absent(),
    Value<String?> errorCode = const Value.absent(),
  }) => CloudQueueData(
    accountId: accountId ?? this.accountId,
    ranchId: ranchId ?? this.ranchId,
    recordId: recordId ?? this.recordId,
    status: status ?? this.status,
    attempts: attempts ?? this.attempts,
    nextAttemptAt: nextAttemptAt.present
        ? nextAttemptAt.value
        : this.nextAttemptAt,
    errorCode: errorCode.present ? errorCode.value : this.errorCode,
  );
  CloudQueueData copyWithCompanion(CloudQueueCompanion data) {
    return CloudQueueData(
      accountId: data.accountId.present ? data.accountId.value : this.accountId,
      ranchId: data.ranchId.present ? data.ranchId.value : this.ranchId,
      recordId: data.recordId.present ? data.recordId.value : this.recordId,
      status: data.status.present ? data.status.value : this.status,
      attempts: data.attempts.present ? data.attempts.value : this.attempts,
      nextAttemptAt: data.nextAttemptAt.present
          ? data.nextAttemptAt.value
          : this.nextAttemptAt,
      errorCode: data.errorCode.present ? data.errorCode.value : this.errorCode,
    );
  }

  @override
  String toString() {
    return (StringBuffer('CloudQueueData(')
          ..write('accountId: $accountId, ')
          ..write('ranchId: $ranchId, ')
          ..write('recordId: $recordId, ')
          ..write('status: $status, ')
          ..write('attempts: $attempts, ')
          ..write('nextAttemptAt: $nextAttemptAt, ')
          ..write('errorCode: $errorCode')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    accountId,
    ranchId,
    recordId,
    status,
    attempts,
    nextAttemptAt,
    errorCode,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CloudQueueData &&
          other.accountId == this.accountId &&
          other.ranchId == this.ranchId &&
          other.recordId == this.recordId &&
          other.status == this.status &&
          other.attempts == this.attempts &&
          other.nextAttemptAt == this.nextAttemptAt &&
          other.errorCode == this.errorCode);
}

class CloudQueueCompanion extends UpdateCompanion<CloudQueueData> {
  final Value<String> accountId;
  final Value<String> ranchId;
  final Value<String> recordId;
  final Value<String> status;
  final Value<int> attempts;
  final Value<DateTime?> nextAttemptAt;
  final Value<String?> errorCode;
  final Value<int> rowid;
  const CloudQueueCompanion({
    this.accountId = const Value.absent(),
    this.ranchId = const Value.absent(),
    this.recordId = const Value.absent(),
    this.status = const Value.absent(),
    this.attempts = const Value.absent(),
    this.nextAttemptAt = const Value.absent(),
    this.errorCode = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  CloudQueueCompanion.insert({
    required String accountId,
    required String ranchId,
    required String recordId,
    this.status = const Value.absent(),
    this.attempts = const Value.absent(),
    this.nextAttemptAt = const Value.absent(),
    this.errorCode = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : accountId = Value(accountId),
       ranchId = Value(ranchId),
       recordId = Value(recordId);
  static Insertable<CloudQueueData> custom({
    Expression<String>? accountId,
    Expression<String>? ranchId,
    Expression<String>? recordId,
    Expression<String>? status,
    Expression<int>? attempts,
    Expression<DateTime>? nextAttemptAt,
    Expression<String>? errorCode,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (accountId != null) 'account_id': accountId,
      if (ranchId != null) 'ranch_id': ranchId,
      if (recordId != null) 'record_id': recordId,
      if (status != null) 'status': status,
      if (attempts != null) 'attempts': attempts,
      if (nextAttemptAt != null) 'next_attempt_at': nextAttemptAt,
      if (errorCode != null) 'error_code': errorCode,
      if (rowid != null) 'rowid': rowid,
    });
  }

  CloudQueueCompanion copyWith({
    Value<String>? accountId,
    Value<String>? ranchId,
    Value<String>? recordId,
    Value<String>? status,
    Value<int>? attempts,
    Value<DateTime?>? nextAttemptAt,
    Value<String?>? errorCode,
    Value<int>? rowid,
  }) {
    return CloudQueueCompanion(
      accountId: accountId ?? this.accountId,
      ranchId: ranchId ?? this.ranchId,
      recordId: recordId ?? this.recordId,
      status: status ?? this.status,
      attempts: attempts ?? this.attempts,
      nextAttemptAt: nextAttemptAt ?? this.nextAttemptAt,
      errorCode: errorCode ?? this.errorCode,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (accountId.present) {
      map['account_id'] = Variable<String>(accountId.value);
    }
    if (ranchId.present) {
      map['ranch_id'] = Variable<String>(ranchId.value);
    }
    if (recordId.present) {
      map['record_id'] = Variable<String>(recordId.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (attempts.present) {
      map['attempts'] = Variable<int>(attempts.value);
    }
    if (nextAttemptAt.present) {
      map['next_attempt_at'] = Variable<DateTime>(nextAttemptAt.value);
    }
    if (errorCode.present) {
      map['error_code'] = Variable<String>(errorCode.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CloudQueueCompanion(')
          ..write('accountId: $accountId, ')
          ..write('ranchId: $ranchId, ')
          ..write('recordId: $recordId, ')
          ..write('status: $status, ')
          ..write('attempts: $attempts, ')
          ..write('nextAttemptAt: $nextAttemptAt, ')
          ..write('errorCode: $errorCode, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $OfflineFieldQueueTable extends OfflineFieldQueue
    with TableInfo<$OfflineFieldQueueTable, OfflineFieldQueueData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $OfflineFieldQueueTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _accountIdMeta = const VerificationMeta(
    'accountId',
  );
  @override
  late final GeneratedColumn<String> accountId = GeneratedColumn<String>(
    'account_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _ranchIdMeta = const VerificationMeta(
    'ranchId',
  );
  @override
  late final GeneratedColumn<String> ranchId = GeneratedColumn<String>(
    'ranch_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _mutationIdMeta = const VerificationMeta(
    'mutationId',
  );
  @override
  late final GeneratedColumn<String> mutationId = GeneratedColumn<String>(
    'mutation_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  @override
  late final GeneratedColumn<String> kind = GeneratedColumn<String>(
    'kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _targetIdMeta = const VerificationMeta(
    'targetId',
  );
  @override
  late final GeneratedColumn<String> targetId = GeneratedColumn<String>(
    'target_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _clientUuidMeta = const VerificationMeta(
    'clientUuid',
  );
  @override
  late final GeneratedColumn<String> clientUuid = GeneratedColumn<String>(
    'client_uuid',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _payloadJsonMeta = const VerificationMeta(
    'payloadJson',
  );
  @override
  late final GeneratedColumn<String> payloadJson = GeneratedColumn<String>(
    'payload_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _photoPathsJsonMeta = const VerificationMeta(
    'photoPathsJson',
  );
  @override
  late final GeneratedColumn<String> photoPathsJson = GeneratedColumn<String>(
    'photo_paths_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('[]'),
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('pending'),
  );
  static const VerificationMeta _attemptsMeta = const VerificationMeta(
    'attempts',
  );
  @override
  late final GeneratedColumn<int> attempts = GeneratedColumn<int>(
    'attempts',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _errorCodeMeta = const VerificationMeta(
    'errorCode',
  );
  @override
  late final GeneratedColumn<String> errorCode = GeneratedColumn<String>(
    'error_code',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    accountId,
    ranchId,
    mutationId,
    kind,
    targetId,
    clientUuid,
    payloadJson,
    photoPathsJson,
    status,
    attempts,
    errorCode,
    createdAt,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'offline_field_queue';
  @override
  VerificationContext validateIntegrity(
    Insertable<OfflineFieldQueueData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('account_id')) {
      context.handle(
        _accountIdMeta,
        accountId.isAcceptableOrUnknown(data['account_id']!, _accountIdMeta),
      );
    } else if (isInserting) {
      context.missing(_accountIdMeta);
    }
    if (data.containsKey('ranch_id')) {
      context.handle(
        _ranchIdMeta,
        ranchId.isAcceptableOrUnknown(data['ranch_id']!, _ranchIdMeta),
      );
    } else if (isInserting) {
      context.missing(_ranchIdMeta);
    }
    if (data.containsKey('mutation_id')) {
      context.handle(
        _mutationIdMeta,
        mutationId.isAcceptableOrUnknown(data['mutation_id']!, _mutationIdMeta),
      );
    } else if (isInserting) {
      context.missing(_mutationIdMeta);
    }
    if (data.containsKey('kind')) {
      context.handle(
        _kindMeta,
        kind.isAcceptableOrUnknown(data['kind']!, _kindMeta),
      );
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('target_id')) {
      context.handle(
        _targetIdMeta,
        targetId.isAcceptableOrUnknown(data['target_id']!, _targetIdMeta),
      );
    } else if (isInserting) {
      context.missing(_targetIdMeta);
    }
    if (data.containsKey('client_uuid')) {
      context.handle(
        _clientUuidMeta,
        clientUuid.isAcceptableOrUnknown(data['client_uuid']!, _clientUuidMeta),
      );
    } else if (isInserting) {
      context.missing(_clientUuidMeta);
    }
    if (data.containsKey('payload_json')) {
      context.handle(
        _payloadJsonMeta,
        payloadJson.isAcceptableOrUnknown(
          data['payload_json']!,
          _payloadJsonMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_payloadJsonMeta);
    }
    if (data.containsKey('photo_paths_json')) {
      context.handle(
        _photoPathsJsonMeta,
        photoPathsJson.isAcceptableOrUnknown(
          data['photo_paths_json']!,
          _photoPathsJsonMeta,
        ),
      );
    }
    if (data.containsKey('status')) {
      context.handle(
        _statusMeta,
        status.isAcceptableOrUnknown(data['status']!, _statusMeta),
      );
    }
    if (data.containsKey('attempts')) {
      context.handle(
        _attemptsMeta,
        attempts.isAcceptableOrUnknown(data['attempts']!, _attemptsMeta),
      );
    }
    if (data.containsKey('error_code')) {
      context.handle(
        _errorCodeMeta,
        errorCode.isAcceptableOrUnknown(data['error_code']!, _errorCodeMeta),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {accountId, ranchId, mutationId};
  @override
  OfflineFieldQueueData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return OfflineFieldQueueData(
      accountId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}account_id'],
      )!,
      ranchId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}ranch_id'],
      )!,
      mutationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}mutation_id'],
      )!,
      kind: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}kind'],
      )!,
      targetId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}target_id'],
      )!,
      clientUuid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}client_uuid'],
      )!,
      payloadJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}payload_json'],
      )!,
      photoPathsJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}photo_paths_json'],
      )!,
      status: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}status'],
      )!,
      attempts: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}attempts'],
      )!,
      errorCode: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}error_code'],
      ),
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $OfflineFieldQueueTable createAlias(String alias) {
    return $OfflineFieldQueueTable(attachedDatabase, alias);
  }
}

class OfflineFieldQueueData extends DataClass
    implements Insertable<OfflineFieldQueueData> {
  final String accountId;
  final String ranchId;
  final String mutationId;
  final String kind;
  final String targetId;
  final String clientUuid;
  final String payloadJson;
  final String photoPathsJson;
  final String status;
  final int attempts;
  final String? errorCode;
  final DateTime createdAt;
  final DateTime updatedAt;
  const OfflineFieldQueueData({
    required this.accountId,
    required this.ranchId,
    required this.mutationId,
    required this.kind,
    required this.targetId,
    required this.clientUuid,
    required this.payloadJson,
    required this.photoPathsJson,
    required this.status,
    required this.attempts,
    this.errorCode,
    required this.createdAt,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['account_id'] = Variable<String>(accountId);
    map['ranch_id'] = Variable<String>(ranchId);
    map['mutation_id'] = Variable<String>(mutationId);
    map['kind'] = Variable<String>(kind);
    map['target_id'] = Variable<String>(targetId);
    map['client_uuid'] = Variable<String>(clientUuid);
    map['payload_json'] = Variable<String>(payloadJson);
    map['photo_paths_json'] = Variable<String>(photoPathsJson);
    map['status'] = Variable<String>(status);
    map['attempts'] = Variable<int>(attempts);
    if (!nullToAbsent || errorCode != null) {
      map['error_code'] = Variable<String>(errorCode);
    }
    map['created_at'] = Variable<DateTime>(createdAt);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  OfflineFieldQueueCompanion toCompanion(bool nullToAbsent) {
    return OfflineFieldQueueCompanion(
      accountId: Value(accountId),
      ranchId: Value(ranchId),
      mutationId: Value(mutationId),
      kind: Value(kind),
      targetId: Value(targetId),
      clientUuid: Value(clientUuid),
      payloadJson: Value(payloadJson),
      photoPathsJson: Value(photoPathsJson),
      status: Value(status),
      attempts: Value(attempts),
      errorCode: errorCode == null && nullToAbsent
          ? const Value.absent()
          : Value(errorCode),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory OfflineFieldQueueData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return OfflineFieldQueueData(
      accountId: serializer.fromJson<String>(json['accountId']),
      ranchId: serializer.fromJson<String>(json['ranchId']),
      mutationId: serializer.fromJson<String>(json['mutationId']),
      kind: serializer.fromJson<String>(json['kind']),
      targetId: serializer.fromJson<String>(json['targetId']),
      clientUuid: serializer.fromJson<String>(json['clientUuid']),
      payloadJson: serializer.fromJson<String>(json['payloadJson']),
      photoPathsJson: serializer.fromJson<String>(json['photoPathsJson']),
      status: serializer.fromJson<String>(json['status']),
      attempts: serializer.fromJson<int>(json['attempts']),
      errorCode: serializer.fromJson<String?>(json['errorCode']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'accountId': serializer.toJson<String>(accountId),
      'ranchId': serializer.toJson<String>(ranchId),
      'mutationId': serializer.toJson<String>(mutationId),
      'kind': serializer.toJson<String>(kind),
      'targetId': serializer.toJson<String>(targetId),
      'clientUuid': serializer.toJson<String>(clientUuid),
      'payloadJson': serializer.toJson<String>(payloadJson),
      'photoPathsJson': serializer.toJson<String>(photoPathsJson),
      'status': serializer.toJson<String>(status),
      'attempts': serializer.toJson<int>(attempts),
      'errorCode': serializer.toJson<String?>(errorCode),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  OfflineFieldQueueData copyWith({
    String? accountId,
    String? ranchId,
    String? mutationId,
    String? kind,
    String? targetId,
    String? clientUuid,
    String? payloadJson,
    String? photoPathsJson,
    String? status,
    int? attempts,
    Value<String?> errorCode = const Value.absent(),
    DateTime? createdAt,
    DateTime? updatedAt,
  }) => OfflineFieldQueueData(
    accountId: accountId ?? this.accountId,
    ranchId: ranchId ?? this.ranchId,
    mutationId: mutationId ?? this.mutationId,
    kind: kind ?? this.kind,
    targetId: targetId ?? this.targetId,
    clientUuid: clientUuid ?? this.clientUuid,
    payloadJson: payloadJson ?? this.payloadJson,
    photoPathsJson: photoPathsJson ?? this.photoPathsJson,
    status: status ?? this.status,
    attempts: attempts ?? this.attempts,
    errorCode: errorCode.present ? errorCode.value : this.errorCode,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  OfflineFieldQueueData copyWithCompanion(OfflineFieldQueueCompanion data) {
    return OfflineFieldQueueData(
      accountId: data.accountId.present ? data.accountId.value : this.accountId,
      ranchId: data.ranchId.present ? data.ranchId.value : this.ranchId,
      mutationId: data.mutationId.present
          ? data.mutationId.value
          : this.mutationId,
      kind: data.kind.present ? data.kind.value : this.kind,
      targetId: data.targetId.present ? data.targetId.value : this.targetId,
      clientUuid: data.clientUuid.present
          ? data.clientUuid.value
          : this.clientUuid,
      payloadJson: data.payloadJson.present
          ? data.payloadJson.value
          : this.payloadJson,
      photoPathsJson: data.photoPathsJson.present
          ? data.photoPathsJson.value
          : this.photoPathsJson,
      status: data.status.present ? data.status.value : this.status,
      attempts: data.attempts.present ? data.attempts.value : this.attempts,
      errorCode: data.errorCode.present ? data.errorCode.value : this.errorCode,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('OfflineFieldQueueData(')
          ..write('accountId: $accountId, ')
          ..write('ranchId: $ranchId, ')
          ..write('mutationId: $mutationId, ')
          ..write('kind: $kind, ')
          ..write('targetId: $targetId, ')
          ..write('clientUuid: $clientUuid, ')
          ..write('payloadJson: $payloadJson, ')
          ..write('photoPathsJson: $photoPathsJson, ')
          ..write('status: $status, ')
          ..write('attempts: $attempts, ')
          ..write('errorCode: $errorCode, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    accountId,
    ranchId,
    mutationId,
    kind,
    targetId,
    clientUuid,
    payloadJson,
    photoPathsJson,
    status,
    attempts,
    errorCode,
    createdAt,
    updatedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is OfflineFieldQueueData &&
          other.accountId == this.accountId &&
          other.ranchId == this.ranchId &&
          other.mutationId == this.mutationId &&
          other.kind == this.kind &&
          other.targetId == this.targetId &&
          other.clientUuid == this.clientUuid &&
          other.payloadJson == this.payloadJson &&
          other.photoPathsJson == this.photoPathsJson &&
          other.status == this.status &&
          other.attempts == this.attempts &&
          other.errorCode == this.errorCode &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class OfflineFieldQueueCompanion
    extends UpdateCompanion<OfflineFieldQueueData> {
  final Value<String> accountId;
  final Value<String> ranchId;
  final Value<String> mutationId;
  final Value<String> kind;
  final Value<String> targetId;
  final Value<String> clientUuid;
  final Value<String> payloadJson;
  final Value<String> photoPathsJson;
  final Value<String> status;
  final Value<int> attempts;
  final Value<String?> errorCode;
  final Value<DateTime> createdAt;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const OfflineFieldQueueCompanion({
    this.accountId = const Value.absent(),
    this.ranchId = const Value.absent(),
    this.mutationId = const Value.absent(),
    this.kind = const Value.absent(),
    this.targetId = const Value.absent(),
    this.clientUuid = const Value.absent(),
    this.payloadJson = const Value.absent(),
    this.photoPathsJson = const Value.absent(),
    this.status = const Value.absent(),
    this.attempts = const Value.absent(),
    this.errorCode = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  OfflineFieldQueueCompanion.insert({
    required String accountId,
    required String ranchId,
    required String mutationId,
    required String kind,
    required String targetId,
    required String clientUuid,
    required String payloadJson,
    this.photoPathsJson = const Value.absent(),
    this.status = const Value.absent(),
    this.attempts = const Value.absent(),
    this.errorCode = const Value.absent(),
    required DateTime createdAt,
    required DateTime updatedAt,
    this.rowid = const Value.absent(),
  }) : accountId = Value(accountId),
       ranchId = Value(ranchId),
       mutationId = Value(mutationId),
       kind = Value(kind),
       targetId = Value(targetId),
       clientUuid = Value(clientUuid),
       payloadJson = Value(payloadJson),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<OfflineFieldQueueData> custom({
    Expression<String>? accountId,
    Expression<String>? ranchId,
    Expression<String>? mutationId,
    Expression<String>? kind,
    Expression<String>? targetId,
    Expression<String>? clientUuid,
    Expression<String>? payloadJson,
    Expression<String>? photoPathsJson,
    Expression<String>? status,
    Expression<int>? attempts,
    Expression<String>? errorCode,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (accountId != null) 'account_id': accountId,
      if (ranchId != null) 'ranch_id': ranchId,
      if (mutationId != null) 'mutation_id': mutationId,
      if (kind != null) 'kind': kind,
      if (targetId != null) 'target_id': targetId,
      if (clientUuid != null) 'client_uuid': clientUuid,
      if (payloadJson != null) 'payload_json': payloadJson,
      if (photoPathsJson != null) 'photo_paths_json': photoPathsJson,
      if (status != null) 'status': status,
      if (attempts != null) 'attempts': attempts,
      if (errorCode != null) 'error_code': errorCode,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  OfflineFieldQueueCompanion copyWith({
    Value<String>? accountId,
    Value<String>? ranchId,
    Value<String>? mutationId,
    Value<String>? kind,
    Value<String>? targetId,
    Value<String>? clientUuid,
    Value<String>? payloadJson,
    Value<String>? photoPathsJson,
    Value<String>? status,
    Value<int>? attempts,
    Value<String?>? errorCode,
    Value<DateTime>? createdAt,
    Value<DateTime>? updatedAt,
    Value<int>? rowid,
  }) {
    return OfflineFieldQueueCompanion(
      accountId: accountId ?? this.accountId,
      ranchId: ranchId ?? this.ranchId,
      mutationId: mutationId ?? this.mutationId,
      kind: kind ?? this.kind,
      targetId: targetId ?? this.targetId,
      clientUuid: clientUuid ?? this.clientUuid,
      payloadJson: payloadJson ?? this.payloadJson,
      photoPathsJson: photoPathsJson ?? this.photoPathsJson,
      status: status ?? this.status,
      attempts: attempts ?? this.attempts,
      errorCode: errorCode ?? this.errorCode,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (accountId.present) {
      map['account_id'] = Variable<String>(accountId.value);
    }
    if (ranchId.present) {
      map['ranch_id'] = Variable<String>(ranchId.value);
    }
    if (mutationId.present) {
      map['mutation_id'] = Variable<String>(mutationId.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (targetId.present) {
      map['target_id'] = Variable<String>(targetId.value);
    }
    if (clientUuid.present) {
      map['client_uuid'] = Variable<String>(clientUuid.value);
    }
    if (payloadJson.present) {
      map['payload_json'] = Variable<String>(payloadJson.value);
    }
    if (photoPathsJson.present) {
      map['photo_paths_json'] = Variable<String>(photoPathsJson.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (attempts.present) {
      map['attempts'] = Variable<int>(attempts.value);
    }
    if (errorCode.present) {
      map['error_code'] = Variable<String>(errorCode.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('OfflineFieldQueueCompanion(')
          ..write('accountId: $accountId, ')
          ..write('ranchId: $ranchId, ')
          ..write('mutationId: $mutationId, ')
          ..write('kind: $kind, ')
          ..write('targetId: $targetId, ')
          ..write('clientUuid: $clientUuid, ')
          ..write('payloadJson: $payloadJson, ')
          ..write('photoPathsJson: $photoPathsJson, ')
          ..write('status: $status, ')
          ..write('attempts: $attempts, ')
          ..write('errorCode: $errorCode, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $PhotoIndexTable extends PhotoIndex
    with TableInfo<$PhotoIndexTable, PhotoIndexData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PhotoIndexTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _accountIdMeta = const VerificationMeta(
    'accountId',
  );
  @override
  late final GeneratedColumn<String> accountId = GeneratedColumn<String>(
    'account_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _ranchIdMeta = const VerificationMeta(
    'ranchId',
  );
  @override
  late final GeneratedColumn<String> ranchId = GeneratedColumn<String>(
    'ranch_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _recordIdMeta = const VerificationMeta(
    'recordId',
  );
  @override
  late final GeneratedColumn<String> recordId = GeneratedColumn<String>(
    'record_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _photoIndexMeta = const VerificationMeta(
    'photoIndex',
  );
  @override
  late final GeneratedColumn<int> photoIndex = GeneratedColumn<int>(
    'photo_index',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _variantMeta = const VerificationMeta(
    'variant',
  );
  @override
  late final GeneratedColumn<String> variant = GeneratedColumn<String>(
    'variant',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _tempPathMeta = const VerificationMeta(
    'tempPath',
  );
  @override
  late final GeneratedColumn<String> tempPath = GeneratedColumn<String>(
    'temp_path',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _localPathMeta = const VerificationMeta(
    'localPath',
  );
  @override
  late final GeneratedColumn<String> localPath = GeneratedColumn<String>(
    'local_path',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _byteSizeMeta = const VerificationMeta(
    'byteSize',
  );
  @override
  late final GeneratedColumn<int> byteSize = GeneratedColumn<int>(
    'byte_size',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _sha256Meta = const VerificationMeta('sha256');
  @override
  late final GeneratedColumn<String> sha256 = GeneratedColumn<String>(
    'sha256',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _downloadStateMeta = const VerificationMeta(
    'downloadState',
  );
  @override
  late final GeneratedColumn<String> downloadState = GeneratedColumn<String>(
    'download_state',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('not_cached'),
  );
  static const VerificationMeta _uploadStateMeta = const VerificationMeta(
    'uploadState',
  );
  @override
  late final GeneratedColumn<String> uploadState = GeneratedColumn<String>(
    'upload_state',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('pending'),
  );
  @override
  List<GeneratedColumn> get $columns => [
    accountId,
    ranchId,
    recordId,
    photoIndex,
    variant,
    tempPath,
    localPath,
    byteSize,
    sha256,
    downloadState,
    uploadState,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'photo_index';
  @override
  VerificationContext validateIntegrity(
    Insertable<PhotoIndexData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('account_id')) {
      context.handle(
        _accountIdMeta,
        accountId.isAcceptableOrUnknown(data['account_id']!, _accountIdMeta),
      );
    } else if (isInserting) {
      context.missing(_accountIdMeta);
    }
    if (data.containsKey('ranch_id')) {
      context.handle(
        _ranchIdMeta,
        ranchId.isAcceptableOrUnknown(data['ranch_id']!, _ranchIdMeta),
      );
    } else if (isInserting) {
      context.missing(_ranchIdMeta);
    }
    if (data.containsKey('record_id')) {
      context.handle(
        _recordIdMeta,
        recordId.isAcceptableOrUnknown(data['record_id']!, _recordIdMeta),
      );
    } else if (isInserting) {
      context.missing(_recordIdMeta);
    }
    if (data.containsKey('photo_index')) {
      context.handle(
        _photoIndexMeta,
        photoIndex.isAcceptableOrUnknown(data['photo_index']!, _photoIndexMeta),
      );
    } else if (isInserting) {
      context.missing(_photoIndexMeta);
    }
    if (data.containsKey('variant')) {
      context.handle(
        _variantMeta,
        variant.isAcceptableOrUnknown(data['variant']!, _variantMeta),
      );
    } else if (isInserting) {
      context.missing(_variantMeta);
    }
    if (data.containsKey('temp_path')) {
      context.handle(
        _tempPathMeta,
        tempPath.isAcceptableOrUnknown(data['temp_path']!, _tempPathMeta),
      );
    }
    if (data.containsKey('local_path')) {
      context.handle(
        _localPathMeta,
        localPath.isAcceptableOrUnknown(data['local_path']!, _localPathMeta),
      );
    }
    if (data.containsKey('byte_size')) {
      context.handle(
        _byteSizeMeta,
        byteSize.isAcceptableOrUnknown(data['byte_size']!, _byteSizeMeta),
      );
    }
    if (data.containsKey('sha256')) {
      context.handle(
        _sha256Meta,
        sha256.isAcceptableOrUnknown(data['sha256']!, _sha256Meta),
      );
    }
    if (data.containsKey('download_state')) {
      context.handle(
        _downloadStateMeta,
        downloadState.isAcceptableOrUnknown(
          data['download_state']!,
          _downloadStateMeta,
        ),
      );
    }
    if (data.containsKey('upload_state')) {
      context.handle(
        _uploadStateMeta,
        uploadState.isAcceptableOrUnknown(
          data['upload_state']!,
          _uploadStateMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {
    accountId,
    ranchId,
    recordId,
    photoIndex,
    variant,
  };
  @override
  PhotoIndexData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PhotoIndexData(
      accountId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}account_id'],
      )!,
      ranchId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}ranch_id'],
      )!,
      recordId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}record_id'],
      )!,
      photoIndex: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}photo_index'],
      )!,
      variant: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}variant'],
      )!,
      tempPath: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}temp_path'],
      ),
      localPath: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}local_path'],
      ),
      byteSize: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}byte_size'],
      ),
      sha256: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}sha256'],
      ),
      downloadState: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}download_state'],
      )!,
      uploadState: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}upload_state'],
      )!,
    );
  }

  @override
  $PhotoIndexTable createAlias(String alias) {
    return $PhotoIndexTable(attachedDatabase, alias);
  }
}

class PhotoIndexData extends DataClass implements Insertable<PhotoIndexData> {
  final String accountId;
  final String ranchId;
  final String recordId;
  final int photoIndex;
  final String variant;
  final String? tempPath;
  final String? localPath;
  final int? byteSize;
  final String? sha256;
  final String downloadState;
  final String uploadState;
  const PhotoIndexData({
    required this.accountId,
    required this.ranchId,
    required this.recordId,
    required this.photoIndex,
    required this.variant,
    this.tempPath,
    this.localPath,
    this.byteSize,
    this.sha256,
    required this.downloadState,
    required this.uploadState,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['account_id'] = Variable<String>(accountId);
    map['ranch_id'] = Variable<String>(ranchId);
    map['record_id'] = Variable<String>(recordId);
    map['photo_index'] = Variable<int>(photoIndex);
    map['variant'] = Variable<String>(variant);
    if (!nullToAbsent || tempPath != null) {
      map['temp_path'] = Variable<String>(tempPath);
    }
    if (!nullToAbsent || localPath != null) {
      map['local_path'] = Variable<String>(localPath);
    }
    if (!nullToAbsent || byteSize != null) {
      map['byte_size'] = Variable<int>(byteSize);
    }
    if (!nullToAbsent || sha256 != null) {
      map['sha256'] = Variable<String>(sha256);
    }
    map['download_state'] = Variable<String>(downloadState);
    map['upload_state'] = Variable<String>(uploadState);
    return map;
  }

  PhotoIndexCompanion toCompanion(bool nullToAbsent) {
    return PhotoIndexCompanion(
      accountId: Value(accountId),
      ranchId: Value(ranchId),
      recordId: Value(recordId),
      photoIndex: Value(photoIndex),
      variant: Value(variant),
      tempPath: tempPath == null && nullToAbsent
          ? const Value.absent()
          : Value(tempPath),
      localPath: localPath == null && nullToAbsent
          ? const Value.absent()
          : Value(localPath),
      byteSize: byteSize == null && nullToAbsent
          ? const Value.absent()
          : Value(byteSize),
      sha256: sha256 == null && nullToAbsent
          ? const Value.absent()
          : Value(sha256),
      downloadState: Value(downloadState),
      uploadState: Value(uploadState),
    );
  }

  factory PhotoIndexData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PhotoIndexData(
      accountId: serializer.fromJson<String>(json['accountId']),
      ranchId: serializer.fromJson<String>(json['ranchId']),
      recordId: serializer.fromJson<String>(json['recordId']),
      photoIndex: serializer.fromJson<int>(json['photoIndex']),
      variant: serializer.fromJson<String>(json['variant']),
      tempPath: serializer.fromJson<String?>(json['tempPath']),
      localPath: serializer.fromJson<String?>(json['localPath']),
      byteSize: serializer.fromJson<int?>(json['byteSize']),
      sha256: serializer.fromJson<String?>(json['sha256']),
      downloadState: serializer.fromJson<String>(json['downloadState']),
      uploadState: serializer.fromJson<String>(json['uploadState']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'accountId': serializer.toJson<String>(accountId),
      'ranchId': serializer.toJson<String>(ranchId),
      'recordId': serializer.toJson<String>(recordId),
      'photoIndex': serializer.toJson<int>(photoIndex),
      'variant': serializer.toJson<String>(variant),
      'tempPath': serializer.toJson<String?>(tempPath),
      'localPath': serializer.toJson<String?>(localPath),
      'byteSize': serializer.toJson<int?>(byteSize),
      'sha256': serializer.toJson<String?>(sha256),
      'downloadState': serializer.toJson<String>(downloadState),
      'uploadState': serializer.toJson<String>(uploadState),
    };
  }

  PhotoIndexData copyWith({
    String? accountId,
    String? ranchId,
    String? recordId,
    int? photoIndex,
    String? variant,
    Value<String?> tempPath = const Value.absent(),
    Value<String?> localPath = const Value.absent(),
    Value<int?> byteSize = const Value.absent(),
    Value<String?> sha256 = const Value.absent(),
    String? downloadState,
    String? uploadState,
  }) => PhotoIndexData(
    accountId: accountId ?? this.accountId,
    ranchId: ranchId ?? this.ranchId,
    recordId: recordId ?? this.recordId,
    photoIndex: photoIndex ?? this.photoIndex,
    variant: variant ?? this.variant,
    tempPath: tempPath.present ? tempPath.value : this.tempPath,
    localPath: localPath.present ? localPath.value : this.localPath,
    byteSize: byteSize.present ? byteSize.value : this.byteSize,
    sha256: sha256.present ? sha256.value : this.sha256,
    downloadState: downloadState ?? this.downloadState,
    uploadState: uploadState ?? this.uploadState,
  );
  PhotoIndexData copyWithCompanion(PhotoIndexCompanion data) {
    return PhotoIndexData(
      accountId: data.accountId.present ? data.accountId.value : this.accountId,
      ranchId: data.ranchId.present ? data.ranchId.value : this.ranchId,
      recordId: data.recordId.present ? data.recordId.value : this.recordId,
      photoIndex: data.photoIndex.present
          ? data.photoIndex.value
          : this.photoIndex,
      variant: data.variant.present ? data.variant.value : this.variant,
      tempPath: data.tempPath.present ? data.tempPath.value : this.tempPath,
      localPath: data.localPath.present ? data.localPath.value : this.localPath,
      byteSize: data.byteSize.present ? data.byteSize.value : this.byteSize,
      sha256: data.sha256.present ? data.sha256.value : this.sha256,
      downloadState: data.downloadState.present
          ? data.downloadState.value
          : this.downloadState,
      uploadState: data.uploadState.present
          ? data.uploadState.value
          : this.uploadState,
    );
  }

  @override
  String toString() {
    return (StringBuffer('PhotoIndexData(')
          ..write('accountId: $accountId, ')
          ..write('ranchId: $ranchId, ')
          ..write('recordId: $recordId, ')
          ..write('photoIndex: $photoIndex, ')
          ..write('variant: $variant, ')
          ..write('tempPath: $tempPath, ')
          ..write('localPath: $localPath, ')
          ..write('byteSize: $byteSize, ')
          ..write('sha256: $sha256, ')
          ..write('downloadState: $downloadState, ')
          ..write('uploadState: $uploadState')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    accountId,
    ranchId,
    recordId,
    photoIndex,
    variant,
    tempPath,
    localPath,
    byteSize,
    sha256,
    downloadState,
    uploadState,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PhotoIndexData &&
          other.accountId == this.accountId &&
          other.ranchId == this.ranchId &&
          other.recordId == this.recordId &&
          other.photoIndex == this.photoIndex &&
          other.variant == this.variant &&
          other.tempPath == this.tempPath &&
          other.localPath == this.localPath &&
          other.byteSize == this.byteSize &&
          other.sha256 == this.sha256 &&
          other.downloadState == this.downloadState &&
          other.uploadState == this.uploadState);
}

class PhotoIndexCompanion extends UpdateCompanion<PhotoIndexData> {
  final Value<String> accountId;
  final Value<String> ranchId;
  final Value<String> recordId;
  final Value<int> photoIndex;
  final Value<String> variant;
  final Value<String?> tempPath;
  final Value<String?> localPath;
  final Value<int?> byteSize;
  final Value<String?> sha256;
  final Value<String> downloadState;
  final Value<String> uploadState;
  final Value<int> rowid;
  const PhotoIndexCompanion({
    this.accountId = const Value.absent(),
    this.ranchId = const Value.absent(),
    this.recordId = const Value.absent(),
    this.photoIndex = const Value.absent(),
    this.variant = const Value.absent(),
    this.tempPath = const Value.absent(),
    this.localPath = const Value.absent(),
    this.byteSize = const Value.absent(),
    this.sha256 = const Value.absent(),
    this.downloadState = const Value.absent(),
    this.uploadState = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PhotoIndexCompanion.insert({
    required String accountId,
    required String ranchId,
    required String recordId,
    required int photoIndex,
    required String variant,
    this.tempPath = const Value.absent(),
    this.localPath = const Value.absent(),
    this.byteSize = const Value.absent(),
    this.sha256 = const Value.absent(),
    this.downloadState = const Value.absent(),
    this.uploadState = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : accountId = Value(accountId),
       ranchId = Value(ranchId),
       recordId = Value(recordId),
       photoIndex = Value(photoIndex),
       variant = Value(variant);
  static Insertable<PhotoIndexData> custom({
    Expression<String>? accountId,
    Expression<String>? ranchId,
    Expression<String>? recordId,
    Expression<int>? photoIndex,
    Expression<String>? variant,
    Expression<String>? tempPath,
    Expression<String>? localPath,
    Expression<int>? byteSize,
    Expression<String>? sha256,
    Expression<String>? downloadState,
    Expression<String>? uploadState,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (accountId != null) 'account_id': accountId,
      if (ranchId != null) 'ranch_id': ranchId,
      if (recordId != null) 'record_id': recordId,
      if (photoIndex != null) 'photo_index': photoIndex,
      if (variant != null) 'variant': variant,
      if (tempPath != null) 'temp_path': tempPath,
      if (localPath != null) 'local_path': localPath,
      if (byteSize != null) 'byte_size': byteSize,
      if (sha256 != null) 'sha256': sha256,
      if (downloadState != null) 'download_state': downloadState,
      if (uploadState != null) 'upload_state': uploadState,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PhotoIndexCompanion copyWith({
    Value<String>? accountId,
    Value<String>? ranchId,
    Value<String>? recordId,
    Value<int>? photoIndex,
    Value<String>? variant,
    Value<String?>? tempPath,
    Value<String?>? localPath,
    Value<int?>? byteSize,
    Value<String?>? sha256,
    Value<String>? downloadState,
    Value<String>? uploadState,
    Value<int>? rowid,
  }) {
    return PhotoIndexCompanion(
      accountId: accountId ?? this.accountId,
      ranchId: ranchId ?? this.ranchId,
      recordId: recordId ?? this.recordId,
      photoIndex: photoIndex ?? this.photoIndex,
      variant: variant ?? this.variant,
      tempPath: tempPath ?? this.tempPath,
      localPath: localPath ?? this.localPath,
      byteSize: byteSize ?? this.byteSize,
      sha256: sha256 ?? this.sha256,
      downloadState: downloadState ?? this.downloadState,
      uploadState: uploadState ?? this.uploadState,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (accountId.present) {
      map['account_id'] = Variable<String>(accountId.value);
    }
    if (ranchId.present) {
      map['ranch_id'] = Variable<String>(ranchId.value);
    }
    if (recordId.present) {
      map['record_id'] = Variable<String>(recordId.value);
    }
    if (photoIndex.present) {
      map['photo_index'] = Variable<int>(photoIndex.value);
    }
    if (variant.present) {
      map['variant'] = Variable<String>(variant.value);
    }
    if (tempPath.present) {
      map['temp_path'] = Variable<String>(tempPath.value);
    }
    if (localPath.present) {
      map['local_path'] = Variable<String>(localPath.value);
    }
    if (byteSize.present) {
      map['byte_size'] = Variable<int>(byteSize.value);
    }
    if (sha256.present) {
      map['sha256'] = Variable<String>(sha256.value);
    }
    if (downloadState.present) {
      map['download_state'] = Variable<String>(downloadState.value);
    }
    if (uploadState.present) {
      map['upload_state'] = Variable<String>(uploadState.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PhotoIndexCompanion(')
          ..write('accountId: $accountId, ')
          ..write('ranchId: $ranchId, ')
          ..write('recordId: $recordId, ')
          ..write('photoIndex: $photoIndex, ')
          ..write('variant: $variant, ')
          ..write('tempPath: $tempPath, ')
          ..write('localPath: $localPath, ')
          ..write('byteSize: $byteSize, ')
          ..write('sha256: $sha256, ')
          ..write('downloadState: $downloadState, ')
          ..write('uploadState: $uploadState, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$RanchDatabase extends GeneratedDatabase {
  _$RanchDatabase(QueryExecutor e) : super(e);
  $RanchDatabaseManager get managers => $RanchDatabaseManager(this);
  late final $ContractCacheTable contractCache = $ContractCacheTable(this);
  late final $LocalZonesTable localZones = $LocalZonesTable(this);
  late final $LocalFlocksTable localFlocks = $LocalFlocksTable(this);
  late final $LocalDevicesTable localDevices = $LocalDevicesTable(this);
  late final $LocalBatchesTable localBatches = $LocalBatchesTable(this);
  late final $LocalSheepTable localSheep = $LocalSheepTable(this);
  late final $ArchivedWoolBatchesTable archivedWoolBatches =
      $ArchivedWoolBatchesTable(this);
  late final $WoolRecordsTable woolRecords = $WoolRecordsTable(this);
  late final $AckQueueTable ackQueue = $AckQueueTable(this);
  late final $CloudQueueTable cloudQueue = $CloudQueueTable(this);
  late final $OfflineFieldQueueTable offlineFieldQueue =
      $OfflineFieldQueueTable(this);
  late final $PhotoIndexTable photoIndex = $PhotoIndexTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    contractCache,
    localZones,
    localFlocks,
    localDevices,
    localBatches,
    localSheep,
    archivedWoolBatches,
    woolRecords,
    ackQueue,
    cloudQueue,
    offlineFieldQueue,
    photoIndex,
  ];
}

typedef $$ContractCacheTableCreateCompanionBuilder =
    ContractCacheCompanion Function({
      required String accountId,
      required String ranchId,
      required String cacheKey,
      required String json,
      required DateTime cachedAt,
      Value<int> rowid,
    });
typedef $$ContractCacheTableUpdateCompanionBuilder =
    ContractCacheCompanion Function({
      Value<String> accountId,
      Value<String> ranchId,
      Value<String> cacheKey,
      Value<String> json,
      Value<DateTime> cachedAt,
      Value<int> rowid,
    });

class $$ContractCacheTableFilterComposer
    extends Composer<_$RanchDatabase, $ContractCacheTable> {
  $$ContractCacheTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get ranchId => $composableBuilder(
    column: $table.ranchId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get cacheKey => $composableBuilder(
    column: $table.cacheKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get cachedAt => $composableBuilder(
    column: $table.cachedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ContractCacheTableOrderingComposer
    extends Composer<_$RanchDatabase, $ContractCacheTable> {
  $$ContractCacheTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get ranchId => $composableBuilder(
    column: $table.ranchId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get cacheKey => $composableBuilder(
    column: $table.cacheKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get cachedAt => $composableBuilder(
    column: $table.cachedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ContractCacheTableAnnotationComposer
    extends Composer<_$RanchDatabase, $ContractCacheTable> {
  $$ContractCacheTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get accountId =>
      $composableBuilder(column: $table.accountId, builder: (column) => column);

  GeneratedColumn<String> get ranchId =>
      $composableBuilder(column: $table.ranchId, builder: (column) => column);

  GeneratedColumn<String> get cacheKey =>
      $composableBuilder(column: $table.cacheKey, builder: (column) => column);

  GeneratedColumn<String> get json =>
      $composableBuilder(column: $table.json, builder: (column) => column);

  GeneratedColumn<DateTime> get cachedAt =>
      $composableBuilder(column: $table.cachedAt, builder: (column) => column);
}

class $$ContractCacheTableTableManager
    extends
        RootTableManager<
          _$RanchDatabase,
          $ContractCacheTable,
          ContractCacheData,
          $$ContractCacheTableFilterComposer,
          $$ContractCacheTableOrderingComposer,
          $$ContractCacheTableAnnotationComposer,
          $$ContractCacheTableCreateCompanionBuilder,
          $$ContractCacheTableUpdateCompanionBuilder,
          (
            ContractCacheData,
            BaseReferences<
              _$RanchDatabase,
              $ContractCacheTable,
              ContractCacheData
            >,
          ),
          ContractCacheData,
          PrefetchHooks Function()
        > {
  $$ContractCacheTableTableManager(
    _$RanchDatabase db,
    $ContractCacheTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ContractCacheTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ContractCacheTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ContractCacheTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> accountId = const Value.absent(),
                Value<String> ranchId = const Value.absent(),
                Value<String> cacheKey = const Value.absent(),
                Value<String> json = const Value.absent(),
                Value<DateTime> cachedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ContractCacheCompanion(
                accountId: accountId,
                ranchId: ranchId,
                cacheKey: cacheKey,
                json: json,
                cachedAt: cachedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String accountId,
                required String ranchId,
                required String cacheKey,
                required String json,
                required DateTime cachedAt,
                Value<int> rowid = const Value.absent(),
              }) => ContractCacheCompanion.insert(
                accountId: accountId,
                ranchId: ranchId,
                cacheKey: cacheKey,
                json: json,
                cachedAt: cachedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ContractCacheTableProcessedTableManager =
    ProcessedTableManager<
      _$RanchDatabase,
      $ContractCacheTable,
      ContractCacheData,
      $$ContractCacheTableFilterComposer,
      $$ContractCacheTableOrderingComposer,
      $$ContractCacheTableAnnotationComposer,
      $$ContractCacheTableCreateCompanionBuilder,
      $$ContractCacheTableUpdateCompanionBuilder,
      (
        ContractCacheData,
        BaseReferences<_$RanchDatabase, $ContractCacheTable, ContractCacheData>,
      ),
      ContractCacheData,
      PrefetchHooks Function()
    >;
typedef $$LocalZonesTableCreateCompanionBuilder =
    LocalZonesCompanion Function({
      required String accountId,
      required String ranchId,
      required String zoneId,
      required String name,
      Value<String?> boundaryGeoJson,
      required int version,
      required DateTime updatedAt,
      Value<int> rowid,
    });
typedef $$LocalZonesTableUpdateCompanionBuilder =
    LocalZonesCompanion Function({
      Value<String> accountId,
      Value<String> ranchId,
      Value<String> zoneId,
      Value<String> name,
      Value<String?> boundaryGeoJson,
      Value<int> version,
      Value<DateTime> updatedAt,
      Value<int> rowid,
    });

class $$LocalZonesTableFilterComposer
    extends Composer<_$RanchDatabase, $LocalZonesTable> {
  $$LocalZonesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get ranchId => $composableBuilder(
    column: $table.ranchId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get zoneId => $composableBuilder(
    column: $table.zoneId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get boundaryGeoJson => $composableBuilder(
    column: $table.boundaryGeoJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get version => $composableBuilder(
    column: $table.version,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$LocalZonesTableOrderingComposer
    extends Composer<_$RanchDatabase, $LocalZonesTable> {
  $$LocalZonesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get ranchId => $composableBuilder(
    column: $table.ranchId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get zoneId => $composableBuilder(
    column: $table.zoneId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get boundaryGeoJson => $composableBuilder(
    column: $table.boundaryGeoJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get version => $composableBuilder(
    column: $table.version,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$LocalZonesTableAnnotationComposer
    extends Composer<_$RanchDatabase, $LocalZonesTable> {
  $$LocalZonesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get accountId =>
      $composableBuilder(column: $table.accountId, builder: (column) => column);

  GeneratedColumn<String> get ranchId =>
      $composableBuilder(column: $table.ranchId, builder: (column) => column);

  GeneratedColumn<String> get zoneId =>
      $composableBuilder(column: $table.zoneId, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get boundaryGeoJson => $composableBuilder(
    column: $table.boundaryGeoJson,
    builder: (column) => column,
  );

  GeneratedColumn<int> get version =>
      $composableBuilder(column: $table.version, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$LocalZonesTableTableManager
    extends
        RootTableManager<
          _$RanchDatabase,
          $LocalZonesTable,
          LocalZone,
          $$LocalZonesTableFilterComposer,
          $$LocalZonesTableOrderingComposer,
          $$LocalZonesTableAnnotationComposer,
          $$LocalZonesTableCreateCompanionBuilder,
          $$LocalZonesTableUpdateCompanionBuilder,
          (
            LocalZone,
            BaseReferences<_$RanchDatabase, $LocalZonesTable, LocalZone>,
          ),
          LocalZone,
          PrefetchHooks Function()
        > {
  $$LocalZonesTableTableManager(_$RanchDatabase db, $LocalZonesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$LocalZonesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$LocalZonesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$LocalZonesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> accountId = const Value.absent(),
                Value<String> ranchId = const Value.absent(),
                Value<String> zoneId = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String?> boundaryGeoJson = const Value.absent(),
                Value<int> version = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LocalZonesCompanion(
                accountId: accountId,
                ranchId: ranchId,
                zoneId: zoneId,
                name: name,
                boundaryGeoJson: boundaryGeoJson,
                version: version,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String accountId,
                required String ranchId,
                required String zoneId,
                required String name,
                Value<String?> boundaryGeoJson = const Value.absent(),
                required int version,
                required DateTime updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => LocalZonesCompanion.insert(
                accountId: accountId,
                ranchId: ranchId,
                zoneId: zoneId,
                name: name,
                boundaryGeoJson: boundaryGeoJson,
                version: version,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$LocalZonesTableProcessedTableManager =
    ProcessedTableManager<
      _$RanchDatabase,
      $LocalZonesTable,
      LocalZone,
      $$LocalZonesTableFilterComposer,
      $$LocalZonesTableOrderingComposer,
      $$LocalZonesTableAnnotationComposer,
      $$LocalZonesTableCreateCompanionBuilder,
      $$LocalZonesTableUpdateCompanionBuilder,
      (LocalZone, BaseReferences<_$RanchDatabase, $LocalZonesTable, LocalZone>),
      LocalZone,
      PrefetchHooks Function()
    >;
typedef $$LocalFlocksTableCreateCompanionBuilder =
    LocalFlocksCompanion Function({
      required String accountId,
      required String ranchId,
      required String flockId,
      required String number,
      required String name,
      Value<String?> flockType,
      Value<String?> breed,
      Value<String?> zoneId,
      Value<int?> quantity,
      Value<String?> healthStatus,
      required String status,
      required int version,
      Value<int> rowid,
    });
typedef $$LocalFlocksTableUpdateCompanionBuilder =
    LocalFlocksCompanion Function({
      Value<String> accountId,
      Value<String> ranchId,
      Value<String> flockId,
      Value<String> number,
      Value<String> name,
      Value<String?> flockType,
      Value<String?> breed,
      Value<String?> zoneId,
      Value<int?> quantity,
      Value<String?> healthStatus,
      Value<String> status,
      Value<int> version,
      Value<int> rowid,
    });

class $$LocalFlocksTableFilterComposer
    extends Composer<_$RanchDatabase, $LocalFlocksTable> {
  $$LocalFlocksTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get ranchId => $composableBuilder(
    column: $table.ranchId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get flockId => $composableBuilder(
    column: $table.flockId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get number => $composableBuilder(
    column: $table.number,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get flockType => $composableBuilder(
    column: $table.flockType,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get breed => $composableBuilder(
    column: $table.breed,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get zoneId => $composableBuilder(
    column: $table.zoneId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get quantity => $composableBuilder(
    column: $table.quantity,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get healthStatus => $composableBuilder(
    column: $table.healthStatus,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get version => $composableBuilder(
    column: $table.version,
    builder: (column) => ColumnFilters(column),
  );
}

class $$LocalFlocksTableOrderingComposer
    extends Composer<_$RanchDatabase, $LocalFlocksTable> {
  $$LocalFlocksTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get ranchId => $composableBuilder(
    column: $table.ranchId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get flockId => $composableBuilder(
    column: $table.flockId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get number => $composableBuilder(
    column: $table.number,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get flockType => $composableBuilder(
    column: $table.flockType,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get breed => $composableBuilder(
    column: $table.breed,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get zoneId => $composableBuilder(
    column: $table.zoneId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get quantity => $composableBuilder(
    column: $table.quantity,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get healthStatus => $composableBuilder(
    column: $table.healthStatus,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get version => $composableBuilder(
    column: $table.version,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$LocalFlocksTableAnnotationComposer
    extends Composer<_$RanchDatabase, $LocalFlocksTable> {
  $$LocalFlocksTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get accountId =>
      $composableBuilder(column: $table.accountId, builder: (column) => column);

  GeneratedColumn<String> get ranchId =>
      $composableBuilder(column: $table.ranchId, builder: (column) => column);

  GeneratedColumn<String> get flockId =>
      $composableBuilder(column: $table.flockId, builder: (column) => column);

  GeneratedColumn<String> get number =>
      $composableBuilder(column: $table.number, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get flockType =>
      $composableBuilder(column: $table.flockType, builder: (column) => column);

  GeneratedColumn<String> get breed =>
      $composableBuilder(column: $table.breed, builder: (column) => column);

  GeneratedColumn<String> get zoneId =>
      $composableBuilder(column: $table.zoneId, builder: (column) => column);

  GeneratedColumn<int> get quantity =>
      $composableBuilder(column: $table.quantity, builder: (column) => column);

  GeneratedColumn<String> get healthStatus => $composableBuilder(
    column: $table.healthStatus,
    builder: (column) => column,
  );

  GeneratedColumn<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<int> get version =>
      $composableBuilder(column: $table.version, builder: (column) => column);
}

class $$LocalFlocksTableTableManager
    extends
        RootTableManager<
          _$RanchDatabase,
          $LocalFlocksTable,
          LocalFlock,
          $$LocalFlocksTableFilterComposer,
          $$LocalFlocksTableOrderingComposer,
          $$LocalFlocksTableAnnotationComposer,
          $$LocalFlocksTableCreateCompanionBuilder,
          $$LocalFlocksTableUpdateCompanionBuilder,
          (
            LocalFlock,
            BaseReferences<_$RanchDatabase, $LocalFlocksTable, LocalFlock>,
          ),
          LocalFlock,
          PrefetchHooks Function()
        > {
  $$LocalFlocksTableTableManager(_$RanchDatabase db, $LocalFlocksTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$LocalFlocksTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$LocalFlocksTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$LocalFlocksTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> accountId = const Value.absent(),
                Value<String> ranchId = const Value.absent(),
                Value<String> flockId = const Value.absent(),
                Value<String> number = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String?> flockType = const Value.absent(),
                Value<String?> breed = const Value.absent(),
                Value<String?> zoneId = const Value.absent(),
                Value<int?> quantity = const Value.absent(),
                Value<String?> healthStatus = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<int> version = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LocalFlocksCompanion(
                accountId: accountId,
                ranchId: ranchId,
                flockId: flockId,
                number: number,
                name: name,
                flockType: flockType,
                breed: breed,
                zoneId: zoneId,
                quantity: quantity,
                healthStatus: healthStatus,
                status: status,
                version: version,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String accountId,
                required String ranchId,
                required String flockId,
                required String number,
                required String name,
                Value<String?> flockType = const Value.absent(),
                Value<String?> breed = const Value.absent(),
                Value<String?> zoneId = const Value.absent(),
                Value<int?> quantity = const Value.absent(),
                Value<String?> healthStatus = const Value.absent(),
                required String status,
                required int version,
                Value<int> rowid = const Value.absent(),
              }) => LocalFlocksCompanion.insert(
                accountId: accountId,
                ranchId: ranchId,
                flockId: flockId,
                number: number,
                name: name,
                flockType: flockType,
                breed: breed,
                zoneId: zoneId,
                quantity: quantity,
                healthStatus: healthStatus,
                status: status,
                version: version,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$LocalFlocksTableProcessedTableManager =
    ProcessedTableManager<
      _$RanchDatabase,
      $LocalFlocksTable,
      LocalFlock,
      $$LocalFlocksTableFilterComposer,
      $$LocalFlocksTableOrderingComposer,
      $$LocalFlocksTableAnnotationComposer,
      $$LocalFlocksTableCreateCompanionBuilder,
      $$LocalFlocksTableUpdateCompanionBuilder,
      (
        LocalFlock,
        BaseReferences<_$RanchDatabase, $LocalFlocksTable, LocalFlock>,
      ),
      LocalFlock,
      PrefetchHooks Function()
    >;
typedef $$LocalDevicesTableCreateCompanionBuilder =
    LocalDevicesCompanion Function({
      required String accountId,
      required String ranchId,
      required String deviceSn,
      required String productType,
      required String name,
      Value<String?> zoneId,
      required String status,
      required DateTime updatedAt,
      Value<int> rowid,
    });
typedef $$LocalDevicesTableUpdateCompanionBuilder =
    LocalDevicesCompanion Function({
      Value<String> accountId,
      Value<String> ranchId,
      Value<String> deviceSn,
      Value<String> productType,
      Value<String> name,
      Value<String?> zoneId,
      Value<String> status,
      Value<DateTime> updatedAt,
      Value<int> rowid,
    });

class $$LocalDevicesTableFilterComposer
    extends Composer<_$RanchDatabase, $LocalDevicesTable> {
  $$LocalDevicesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get ranchId => $composableBuilder(
    column: $table.ranchId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get deviceSn => $composableBuilder(
    column: $table.deviceSn,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get productType => $composableBuilder(
    column: $table.productType,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get zoneId => $composableBuilder(
    column: $table.zoneId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$LocalDevicesTableOrderingComposer
    extends Composer<_$RanchDatabase, $LocalDevicesTable> {
  $$LocalDevicesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get ranchId => $composableBuilder(
    column: $table.ranchId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get deviceSn => $composableBuilder(
    column: $table.deviceSn,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get productType => $composableBuilder(
    column: $table.productType,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get zoneId => $composableBuilder(
    column: $table.zoneId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$LocalDevicesTableAnnotationComposer
    extends Composer<_$RanchDatabase, $LocalDevicesTable> {
  $$LocalDevicesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get accountId =>
      $composableBuilder(column: $table.accountId, builder: (column) => column);

  GeneratedColumn<String> get ranchId =>
      $composableBuilder(column: $table.ranchId, builder: (column) => column);

  GeneratedColumn<String> get deviceSn =>
      $composableBuilder(column: $table.deviceSn, builder: (column) => column);

  GeneratedColumn<String> get productType => $composableBuilder(
    column: $table.productType,
    builder: (column) => column,
  );

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get zoneId =>
      $composableBuilder(column: $table.zoneId, builder: (column) => column);

  GeneratedColumn<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$LocalDevicesTableTableManager
    extends
        RootTableManager<
          _$RanchDatabase,
          $LocalDevicesTable,
          LocalDevice,
          $$LocalDevicesTableFilterComposer,
          $$LocalDevicesTableOrderingComposer,
          $$LocalDevicesTableAnnotationComposer,
          $$LocalDevicesTableCreateCompanionBuilder,
          $$LocalDevicesTableUpdateCompanionBuilder,
          (
            LocalDevice,
            BaseReferences<_$RanchDatabase, $LocalDevicesTable, LocalDevice>,
          ),
          LocalDevice,
          PrefetchHooks Function()
        > {
  $$LocalDevicesTableTableManager(_$RanchDatabase db, $LocalDevicesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$LocalDevicesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$LocalDevicesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$LocalDevicesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> accountId = const Value.absent(),
                Value<String> ranchId = const Value.absent(),
                Value<String> deviceSn = const Value.absent(),
                Value<String> productType = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String?> zoneId = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LocalDevicesCompanion(
                accountId: accountId,
                ranchId: ranchId,
                deviceSn: deviceSn,
                productType: productType,
                name: name,
                zoneId: zoneId,
                status: status,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String accountId,
                required String ranchId,
                required String deviceSn,
                required String productType,
                required String name,
                Value<String?> zoneId = const Value.absent(),
                required String status,
                required DateTime updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => LocalDevicesCompanion.insert(
                accountId: accountId,
                ranchId: ranchId,
                deviceSn: deviceSn,
                productType: productType,
                name: name,
                zoneId: zoneId,
                status: status,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$LocalDevicesTableProcessedTableManager =
    ProcessedTableManager<
      _$RanchDatabase,
      $LocalDevicesTable,
      LocalDevice,
      $$LocalDevicesTableFilterComposer,
      $$LocalDevicesTableOrderingComposer,
      $$LocalDevicesTableAnnotationComposer,
      $$LocalDevicesTableCreateCompanionBuilder,
      $$LocalDevicesTableUpdateCompanionBuilder,
      (
        LocalDevice,
        BaseReferences<_$RanchDatabase, $LocalDevicesTable, LocalDevice>,
      ),
      LocalDevice,
      PrefetchHooks Function()
    >;
typedef $$LocalBatchesTableCreateCompanionBuilder =
    LocalBatchesCompanion Function({
      required String accountId,
      required String ranchId,
      required String deviceSn,
      required int sourceBatchId,
      required String batchName,
      Value<String?> cloudBatchId,
      Value<String?> zoneId,
      Value<String?> flockId,
      Value<int> rowid,
    });
typedef $$LocalBatchesTableUpdateCompanionBuilder =
    LocalBatchesCompanion Function({
      Value<String> accountId,
      Value<String> ranchId,
      Value<String> deviceSn,
      Value<int> sourceBatchId,
      Value<String> batchName,
      Value<String?> cloudBatchId,
      Value<String?> zoneId,
      Value<String?> flockId,
      Value<int> rowid,
    });

class $$LocalBatchesTableFilterComposer
    extends Composer<_$RanchDatabase, $LocalBatchesTable> {
  $$LocalBatchesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get ranchId => $composableBuilder(
    column: $table.ranchId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get deviceSn => $composableBuilder(
    column: $table.deviceSn,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get sourceBatchId => $composableBuilder(
    column: $table.sourceBatchId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get batchName => $composableBuilder(
    column: $table.batchName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get cloudBatchId => $composableBuilder(
    column: $table.cloudBatchId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get zoneId => $composableBuilder(
    column: $table.zoneId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get flockId => $composableBuilder(
    column: $table.flockId,
    builder: (column) => ColumnFilters(column),
  );
}

class $$LocalBatchesTableOrderingComposer
    extends Composer<_$RanchDatabase, $LocalBatchesTable> {
  $$LocalBatchesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get ranchId => $composableBuilder(
    column: $table.ranchId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get deviceSn => $composableBuilder(
    column: $table.deviceSn,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get sourceBatchId => $composableBuilder(
    column: $table.sourceBatchId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get batchName => $composableBuilder(
    column: $table.batchName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get cloudBatchId => $composableBuilder(
    column: $table.cloudBatchId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get zoneId => $composableBuilder(
    column: $table.zoneId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get flockId => $composableBuilder(
    column: $table.flockId,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$LocalBatchesTableAnnotationComposer
    extends Composer<_$RanchDatabase, $LocalBatchesTable> {
  $$LocalBatchesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get accountId =>
      $composableBuilder(column: $table.accountId, builder: (column) => column);

  GeneratedColumn<String> get ranchId =>
      $composableBuilder(column: $table.ranchId, builder: (column) => column);

  GeneratedColumn<String> get deviceSn =>
      $composableBuilder(column: $table.deviceSn, builder: (column) => column);

  GeneratedColumn<int> get sourceBatchId => $composableBuilder(
    column: $table.sourceBatchId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get batchName =>
      $composableBuilder(column: $table.batchName, builder: (column) => column);

  GeneratedColumn<String> get cloudBatchId => $composableBuilder(
    column: $table.cloudBatchId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get zoneId =>
      $composableBuilder(column: $table.zoneId, builder: (column) => column);

  GeneratedColumn<String> get flockId =>
      $composableBuilder(column: $table.flockId, builder: (column) => column);
}

class $$LocalBatchesTableTableManager
    extends
        RootTableManager<
          _$RanchDatabase,
          $LocalBatchesTable,
          LocalBatche,
          $$LocalBatchesTableFilterComposer,
          $$LocalBatchesTableOrderingComposer,
          $$LocalBatchesTableAnnotationComposer,
          $$LocalBatchesTableCreateCompanionBuilder,
          $$LocalBatchesTableUpdateCompanionBuilder,
          (
            LocalBatche,
            BaseReferences<_$RanchDatabase, $LocalBatchesTable, LocalBatche>,
          ),
          LocalBatche,
          PrefetchHooks Function()
        > {
  $$LocalBatchesTableTableManager(_$RanchDatabase db, $LocalBatchesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$LocalBatchesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$LocalBatchesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$LocalBatchesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> accountId = const Value.absent(),
                Value<String> ranchId = const Value.absent(),
                Value<String> deviceSn = const Value.absent(),
                Value<int> sourceBatchId = const Value.absent(),
                Value<String> batchName = const Value.absent(),
                Value<String?> cloudBatchId = const Value.absent(),
                Value<String?> zoneId = const Value.absent(),
                Value<String?> flockId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LocalBatchesCompanion(
                accountId: accountId,
                ranchId: ranchId,
                deviceSn: deviceSn,
                sourceBatchId: sourceBatchId,
                batchName: batchName,
                cloudBatchId: cloudBatchId,
                zoneId: zoneId,
                flockId: flockId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String accountId,
                required String ranchId,
                required String deviceSn,
                required int sourceBatchId,
                required String batchName,
                Value<String?> cloudBatchId = const Value.absent(),
                Value<String?> zoneId = const Value.absent(),
                Value<String?> flockId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LocalBatchesCompanion.insert(
                accountId: accountId,
                ranchId: ranchId,
                deviceSn: deviceSn,
                sourceBatchId: sourceBatchId,
                batchName: batchName,
                cloudBatchId: cloudBatchId,
                zoneId: zoneId,
                flockId: flockId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$LocalBatchesTableProcessedTableManager =
    ProcessedTableManager<
      _$RanchDatabase,
      $LocalBatchesTable,
      LocalBatche,
      $$LocalBatchesTableFilterComposer,
      $$LocalBatchesTableOrderingComposer,
      $$LocalBatchesTableAnnotationComposer,
      $$LocalBatchesTableCreateCompanionBuilder,
      $$LocalBatchesTableUpdateCompanionBuilder,
      (
        LocalBatche,
        BaseReferences<_$RanchDatabase, $LocalBatchesTable, LocalBatche>,
      ),
      LocalBatche,
      PrefetchHooks Function()
    >;
typedef $$LocalSheepTableCreateCompanionBuilder =
    LocalSheepCompanion Function({
      required String accountId,
      required String ranchId,
      required String animalId,
      Value<String?> flockId,
      Value<DateTime?> firstSeenAt,
      Value<DateTime?> lastSeenAt,
      Value<int> rowid,
    });
typedef $$LocalSheepTableUpdateCompanionBuilder =
    LocalSheepCompanion Function({
      Value<String> accountId,
      Value<String> ranchId,
      Value<String> animalId,
      Value<String?> flockId,
      Value<DateTime?> firstSeenAt,
      Value<DateTime?> lastSeenAt,
      Value<int> rowid,
    });

class $$LocalSheepTableFilterComposer
    extends Composer<_$RanchDatabase, $LocalSheepTable> {
  $$LocalSheepTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get ranchId => $composableBuilder(
    column: $table.ranchId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get animalId => $composableBuilder(
    column: $table.animalId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get flockId => $composableBuilder(
    column: $table.flockId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get firstSeenAt => $composableBuilder(
    column: $table.firstSeenAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get lastSeenAt => $composableBuilder(
    column: $table.lastSeenAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$LocalSheepTableOrderingComposer
    extends Composer<_$RanchDatabase, $LocalSheepTable> {
  $$LocalSheepTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get ranchId => $composableBuilder(
    column: $table.ranchId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get animalId => $composableBuilder(
    column: $table.animalId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get flockId => $composableBuilder(
    column: $table.flockId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get firstSeenAt => $composableBuilder(
    column: $table.firstSeenAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get lastSeenAt => $composableBuilder(
    column: $table.lastSeenAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$LocalSheepTableAnnotationComposer
    extends Composer<_$RanchDatabase, $LocalSheepTable> {
  $$LocalSheepTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get accountId =>
      $composableBuilder(column: $table.accountId, builder: (column) => column);

  GeneratedColumn<String> get ranchId =>
      $composableBuilder(column: $table.ranchId, builder: (column) => column);

  GeneratedColumn<String> get animalId =>
      $composableBuilder(column: $table.animalId, builder: (column) => column);

  GeneratedColumn<String> get flockId =>
      $composableBuilder(column: $table.flockId, builder: (column) => column);

  GeneratedColumn<DateTime> get firstSeenAt => $composableBuilder(
    column: $table.firstSeenAt,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get lastSeenAt => $composableBuilder(
    column: $table.lastSeenAt,
    builder: (column) => column,
  );
}

class $$LocalSheepTableTableManager
    extends
        RootTableManager<
          _$RanchDatabase,
          $LocalSheepTable,
          LocalSheepData,
          $$LocalSheepTableFilterComposer,
          $$LocalSheepTableOrderingComposer,
          $$LocalSheepTableAnnotationComposer,
          $$LocalSheepTableCreateCompanionBuilder,
          $$LocalSheepTableUpdateCompanionBuilder,
          (
            LocalSheepData,
            BaseReferences<_$RanchDatabase, $LocalSheepTable, LocalSheepData>,
          ),
          LocalSheepData,
          PrefetchHooks Function()
        > {
  $$LocalSheepTableTableManager(_$RanchDatabase db, $LocalSheepTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$LocalSheepTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$LocalSheepTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$LocalSheepTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> accountId = const Value.absent(),
                Value<String> ranchId = const Value.absent(),
                Value<String> animalId = const Value.absent(),
                Value<String?> flockId = const Value.absent(),
                Value<DateTime?> firstSeenAt = const Value.absent(),
                Value<DateTime?> lastSeenAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LocalSheepCompanion(
                accountId: accountId,
                ranchId: ranchId,
                animalId: animalId,
                flockId: flockId,
                firstSeenAt: firstSeenAt,
                lastSeenAt: lastSeenAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String accountId,
                required String ranchId,
                required String animalId,
                Value<String?> flockId = const Value.absent(),
                Value<DateTime?> firstSeenAt = const Value.absent(),
                Value<DateTime?> lastSeenAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LocalSheepCompanion.insert(
                accountId: accountId,
                ranchId: ranchId,
                animalId: animalId,
                flockId: flockId,
                firstSeenAt: firstSeenAt,
                lastSeenAt: lastSeenAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$LocalSheepTableProcessedTableManager =
    ProcessedTableManager<
      _$RanchDatabase,
      $LocalSheepTable,
      LocalSheepData,
      $$LocalSheepTableFilterComposer,
      $$LocalSheepTableOrderingComposer,
      $$LocalSheepTableAnnotationComposer,
      $$LocalSheepTableCreateCompanionBuilder,
      $$LocalSheepTableUpdateCompanionBuilder,
      (
        LocalSheepData,
        BaseReferences<_$RanchDatabase, $LocalSheepTable, LocalSheepData>,
      ),
      LocalSheepData,
      PrefetchHooks Function()
    >;
typedef $$ArchivedWoolBatchesTableCreateCompanionBuilder =
    ArchivedWoolBatchesCompanion Function({
      required String accountId,
      required String ranchId,
      required String batchId,
      required String deviceId,
      required String deviceSn,
      required String batchName,
      Value<int> rowid,
    });
typedef $$ArchivedWoolBatchesTableUpdateCompanionBuilder =
    ArchivedWoolBatchesCompanion Function({
      Value<String> accountId,
      Value<String> ranchId,
      Value<String> batchId,
      Value<String> deviceId,
      Value<String> deviceSn,
      Value<String> batchName,
      Value<int> rowid,
    });

class $$ArchivedWoolBatchesTableFilterComposer
    extends Composer<_$RanchDatabase, $ArchivedWoolBatchesTable> {
  $$ArchivedWoolBatchesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get ranchId => $composableBuilder(
    column: $table.ranchId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get batchId => $composableBuilder(
    column: $table.batchId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get deviceSn => $composableBuilder(
    column: $table.deviceSn,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get batchName => $composableBuilder(
    column: $table.batchName,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ArchivedWoolBatchesTableOrderingComposer
    extends Composer<_$RanchDatabase, $ArchivedWoolBatchesTable> {
  $$ArchivedWoolBatchesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get ranchId => $composableBuilder(
    column: $table.ranchId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get batchId => $composableBuilder(
    column: $table.batchId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get deviceSn => $composableBuilder(
    column: $table.deviceSn,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get batchName => $composableBuilder(
    column: $table.batchName,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ArchivedWoolBatchesTableAnnotationComposer
    extends Composer<_$RanchDatabase, $ArchivedWoolBatchesTable> {
  $$ArchivedWoolBatchesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get accountId =>
      $composableBuilder(column: $table.accountId, builder: (column) => column);

  GeneratedColumn<String> get ranchId =>
      $composableBuilder(column: $table.ranchId, builder: (column) => column);

  GeneratedColumn<String> get batchId =>
      $composableBuilder(column: $table.batchId, builder: (column) => column);

  GeneratedColumn<String> get deviceId =>
      $composableBuilder(column: $table.deviceId, builder: (column) => column);

  GeneratedColumn<String> get deviceSn =>
      $composableBuilder(column: $table.deviceSn, builder: (column) => column);

  GeneratedColumn<String> get batchName =>
      $composableBuilder(column: $table.batchName, builder: (column) => column);
}

class $$ArchivedWoolBatchesTableTableManager
    extends
        RootTableManager<
          _$RanchDatabase,
          $ArchivedWoolBatchesTable,
          ArchivedWoolBatche,
          $$ArchivedWoolBatchesTableFilterComposer,
          $$ArchivedWoolBatchesTableOrderingComposer,
          $$ArchivedWoolBatchesTableAnnotationComposer,
          $$ArchivedWoolBatchesTableCreateCompanionBuilder,
          $$ArchivedWoolBatchesTableUpdateCompanionBuilder,
          (
            ArchivedWoolBatche,
            BaseReferences<
              _$RanchDatabase,
              $ArchivedWoolBatchesTable,
              ArchivedWoolBatche
            >,
          ),
          ArchivedWoolBatche,
          PrefetchHooks Function()
        > {
  $$ArchivedWoolBatchesTableTableManager(
    _$RanchDatabase db,
    $ArchivedWoolBatchesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ArchivedWoolBatchesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ArchivedWoolBatchesTableOrderingComposer(
                $db: db,
                $table: table,
              ),
          createComputedFieldComposer: () =>
              $$ArchivedWoolBatchesTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> accountId = const Value.absent(),
                Value<String> ranchId = const Value.absent(),
                Value<String> batchId = const Value.absent(),
                Value<String> deviceId = const Value.absent(),
                Value<String> deviceSn = const Value.absent(),
                Value<String> batchName = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ArchivedWoolBatchesCompanion(
                accountId: accountId,
                ranchId: ranchId,
                batchId: batchId,
                deviceId: deviceId,
                deviceSn: deviceSn,
                batchName: batchName,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String accountId,
                required String ranchId,
                required String batchId,
                required String deviceId,
                required String deviceSn,
                required String batchName,
                Value<int> rowid = const Value.absent(),
              }) => ArchivedWoolBatchesCompanion.insert(
                accountId: accountId,
                ranchId: ranchId,
                batchId: batchId,
                deviceId: deviceId,
                deviceSn: deviceSn,
                batchName: batchName,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ArchivedWoolBatchesTableProcessedTableManager =
    ProcessedTableManager<
      _$RanchDatabase,
      $ArchivedWoolBatchesTable,
      ArchivedWoolBatche,
      $$ArchivedWoolBatchesTableFilterComposer,
      $$ArchivedWoolBatchesTableOrderingComposer,
      $$ArchivedWoolBatchesTableAnnotationComposer,
      $$ArchivedWoolBatchesTableCreateCompanionBuilder,
      $$ArchivedWoolBatchesTableUpdateCompanionBuilder,
      (
        ArchivedWoolBatche,
        BaseReferences<
          _$RanchDatabase,
          $ArchivedWoolBatchesTable,
          ArchivedWoolBatche
        >,
      ),
      ArchivedWoolBatche,
      PrefetchHooks Function()
    >;
typedef $$WoolRecordsTableCreateCompanionBuilder =
    WoolRecordsCompanion Function({
      required String accountId,
      required String ranchId,
      required String recordId,
      Value<String?> deviceSn,
      Value<String?> archivedBatchId,
      required int sourceBatchId,
      required String animalId,
      required String recordJson,
      required String statsBinsJson,
      required String distributionBinsJson,
      required double binWidthUm,
      required int originalCount,
      required bool detailsAvailable,
      Value<int> rowid,
    });
typedef $$WoolRecordsTableUpdateCompanionBuilder =
    WoolRecordsCompanion Function({
      Value<String> accountId,
      Value<String> ranchId,
      Value<String> recordId,
      Value<String?> deviceSn,
      Value<String?> archivedBatchId,
      Value<int> sourceBatchId,
      Value<String> animalId,
      Value<String> recordJson,
      Value<String> statsBinsJson,
      Value<String> distributionBinsJson,
      Value<double> binWidthUm,
      Value<int> originalCount,
      Value<bool> detailsAvailable,
      Value<int> rowid,
    });

class $$WoolRecordsTableFilterComposer
    extends Composer<_$RanchDatabase, $WoolRecordsTable> {
  $$WoolRecordsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get ranchId => $composableBuilder(
    column: $table.ranchId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get recordId => $composableBuilder(
    column: $table.recordId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get deviceSn => $composableBuilder(
    column: $table.deviceSn,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get archivedBatchId => $composableBuilder(
    column: $table.archivedBatchId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get sourceBatchId => $composableBuilder(
    column: $table.sourceBatchId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get animalId => $composableBuilder(
    column: $table.animalId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get recordJson => $composableBuilder(
    column: $table.recordJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get statsBinsJson => $composableBuilder(
    column: $table.statsBinsJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get distributionBinsJson => $composableBuilder(
    column: $table.distributionBinsJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get binWidthUm => $composableBuilder(
    column: $table.binWidthUm,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get originalCount => $composableBuilder(
    column: $table.originalCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get detailsAvailable => $composableBuilder(
    column: $table.detailsAvailable,
    builder: (column) => ColumnFilters(column),
  );
}

class $$WoolRecordsTableOrderingComposer
    extends Composer<_$RanchDatabase, $WoolRecordsTable> {
  $$WoolRecordsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get ranchId => $composableBuilder(
    column: $table.ranchId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get recordId => $composableBuilder(
    column: $table.recordId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get deviceSn => $composableBuilder(
    column: $table.deviceSn,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get archivedBatchId => $composableBuilder(
    column: $table.archivedBatchId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get sourceBatchId => $composableBuilder(
    column: $table.sourceBatchId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get animalId => $composableBuilder(
    column: $table.animalId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get recordJson => $composableBuilder(
    column: $table.recordJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get statsBinsJson => $composableBuilder(
    column: $table.statsBinsJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get distributionBinsJson => $composableBuilder(
    column: $table.distributionBinsJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get binWidthUm => $composableBuilder(
    column: $table.binWidthUm,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get originalCount => $composableBuilder(
    column: $table.originalCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get detailsAvailable => $composableBuilder(
    column: $table.detailsAvailable,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$WoolRecordsTableAnnotationComposer
    extends Composer<_$RanchDatabase, $WoolRecordsTable> {
  $$WoolRecordsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get accountId =>
      $composableBuilder(column: $table.accountId, builder: (column) => column);

  GeneratedColumn<String> get ranchId =>
      $composableBuilder(column: $table.ranchId, builder: (column) => column);

  GeneratedColumn<String> get recordId =>
      $composableBuilder(column: $table.recordId, builder: (column) => column);

  GeneratedColumn<String> get deviceSn =>
      $composableBuilder(column: $table.deviceSn, builder: (column) => column);

  GeneratedColumn<String> get archivedBatchId => $composableBuilder(
    column: $table.archivedBatchId,
    builder: (column) => column,
  );

  GeneratedColumn<int> get sourceBatchId => $composableBuilder(
    column: $table.sourceBatchId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get animalId =>
      $composableBuilder(column: $table.animalId, builder: (column) => column);

  GeneratedColumn<String> get recordJson => $composableBuilder(
    column: $table.recordJson,
    builder: (column) => column,
  );

  GeneratedColumn<String> get statsBinsJson => $composableBuilder(
    column: $table.statsBinsJson,
    builder: (column) => column,
  );

  GeneratedColumn<String> get distributionBinsJson => $composableBuilder(
    column: $table.distributionBinsJson,
    builder: (column) => column,
  );

  GeneratedColumn<double> get binWidthUm => $composableBuilder(
    column: $table.binWidthUm,
    builder: (column) => column,
  );

  GeneratedColumn<int> get originalCount => $composableBuilder(
    column: $table.originalCount,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get detailsAvailable => $composableBuilder(
    column: $table.detailsAvailable,
    builder: (column) => column,
  );
}

class $$WoolRecordsTableTableManager
    extends
        RootTableManager<
          _$RanchDatabase,
          $WoolRecordsTable,
          WoolRecord,
          $$WoolRecordsTableFilterComposer,
          $$WoolRecordsTableOrderingComposer,
          $$WoolRecordsTableAnnotationComposer,
          $$WoolRecordsTableCreateCompanionBuilder,
          $$WoolRecordsTableUpdateCompanionBuilder,
          (
            WoolRecord,
            BaseReferences<_$RanchDatabase, $WoolRecordsTable, WoolRecord>,
          ),
          WoolRecord,
          PrefetchHooks Function()
        > {
  $$WoolRecordsTableTableManager(_$RanchDatabase db, $WoolRecordsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$WoolRecordsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$WoolRecordsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$WoolRecordsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> accountId = const Value.absent(),
                Value<String> ranchId = const Value.absent(),
                Value<String> recordId = const Value.absent(),
                Value<String?> deviceSn = const Value.absent(),
                Value<String?> archivedBatchId = const Value.absent(),
                Value<int> sourceBatchId = const Value.absent(),
                Value<String> animalId = const Value.absent(),
                Value<String> recordJson = const Value.absent(),
                Value<String> statsBinsJson = const Value.absent(),
                Value<String> distributionBinsJson = const Value.absent(),
                Value<double> binWidthUm = const Value.absent(),
                Value<int> originalCount = const Value.absent(),
                Value<bool> detailsAvailable = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => WoolRecordsCompanion(
                accountId: accountId,
                ranchId: ranchId,
                recordId: recordId,
                deviceSn: deviceSn,
                archivedBatchId: archivedBatchId,
                sourceBatchId: sourceBatchId,
                animalId: animalId,
                recordJson: recordJson,
                statsBinsJson: statsBinsJson,
                distributionBinsJson: distributionBinsJson,
                binWidthUm: binWidthUm,
                originalCount: originalCount,
                detailsAvailable: detailsAvailable,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String accountId,
                required String ranchId,
                required String recordId,
                Value<String?> deviceSn = const Value.absent(),
                Value<String?> archivedBatchId = const Value.absent(),
                required int sourceBatchId,
                required String animalId,
                required String recordJson,
                required String statsBinsJson,
                required String distributionBinsJson,
                required double binWidthUm,
                required int originalCount,
                required bool detailsAvailable,
                Value<int> rowid = const Value.absent(),
              }) => WoolRecordsCompanion.insert(
                accountId: accountId,
                ranchId: ranchId,
                recordId: recordId,
                deviceSn: deviceSn,
                archivedBatchId: archivedBatchId,
                sourceBatchId: sourceBatchId,
                animalId: animalId,
                recordJson: recordJson,
                statsBinsJson: statsBinsJson,
                distributionBinsJson: distributionBinsJson,
                binWidthUm: binWidthUm,
                originalCount: originalCount,
                detailsAvailable: detailsAvailable,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$WoolRecordsTableProcessedTableManager =
    ProcessedTableManager<
      _$RanchDatabase,
      $WoolRecordsTable,
      WoolRecord,
      $$WoolRecordsTableFilterComposer,
      $$WoolRecordsTableOrderingComposer,
      $$WoolRecordsTableAnnotationComposer,
      $$WoolRecordsTableCreateCompanionBuilder,
      $$WoolRecordsTableUpdateCompanionBuilder,
      (
        WoolRecord,
        BaseReferences<_$RanchDatabase, $WoolRecordsTable, WoolRecord>,
      ),
      WoolRecord,
      PrefetchHooks Function()
    >;
typedef $$AckQueueTableCreateCompanionBuilder =
    AckQueueCompanion Function({
      required String accountId,
      required String ranchId,
      required String deviceSn,
      required String recordId,
      required int sourceBatchId,
      Value<String?> payloadSha256,
      Value<String> status,
      Value<int> attempts,
      Value<DateTime?> nextAttemptAt,
      Value<String?> errorCode,
      Value<int> rowid,
    });
typedef $$AckQueueTableUpdateCompanionBuilder =
    AckQueueCompanion Function({
      Value<String> accountId,
      Value<String> ranchId,
      Value<String> deviceSn,
      Value<String> recordId,
      Value<int> sourceBatchId,
      Value<String?> payloadSha256,
      Value<String> status,
      Value<int> attempts,
      Value<DateTime?> nextAttemptAt,
      Value<String?> errorCode,
      Value<int> rowid,
    });

class $$AckQueueTableFilterComposer
    extends Composer<_$RanchDatabase, $AckQueueTable> {
  $$AckQueueTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get ranchId => $composableBuilder(
    column: $table.ranchId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get deviceSn => $composableBuilder(
    column: $table.deviceSn,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get recordId => $composableBuilder(
    column: $table.recordId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get sourceBatchId => $composableBuilder(
    column: $table.sourceBatchId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get payloadSha256 => $composableBuilder(
    column: $table.payloadSha256,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get attempts => $composableBuilder(
    column: $table.attempts,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get nextAttemptAt => $composableBuilder(
    column: $table.nextAttemptAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get errorCode => $composableBuilder(
    column: $table.errorCode,
    builder: (column) => ColumnFilters(column),
  );
}

class $$AckQueueTableOrderingComposer
    extends Composer<_$RanchDatabase, $AckQueueTable> {
  $$AckQueueTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get ranchId => $composableBuilder(
    column: $table.ranchId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get deviceSn => $composableBuilder(
    column: $table.deviceSn,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get recordId => $composableBuilder(
    column: $table.recordId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get sourceBatchId => $composableBuilder(
    column: $table.sourceBatchId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get payloadSha256 => $composableBuilder(
    column: $table.payloadSha256,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get attempts => $composableBuilder(
    column: $table.attempts,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get nextAttemptAt => $composableBuilder(
    column: $table.nextAttemptAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get errorCode => $composableBuilder(
    column: $table.errorCode,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$AckQueueTableAnnotationComposer
    extends Composer<_$RanchDatabase, $AckQueueTable> {
  $$AckQueueTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get accountId =>
      $composableBuilder(column: $table.accountId, builder: (column) => column);

  GeneratedColumn<String> get ranchId =>
      $composableBuilder(column: $table.ranchId, builder: (column) => column);

  GeneratedColumn<String> get deviceSn =>
      $composableBuilder(column: $table.deviceSn, builder: (column) => column);

  GeneratedColumn<String> get recordId =>
      $composableBuilder(column: $table.recordId, builder: (column) => column);

  GeneratedColumn<int> get sourceBatchId => $composableBuilder(
    column: $table.sourceBatchId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get payloadSha256 => $composableBuilder(
    column: $table.payloadSha256,
    builder: (column) => column,
  );

  GeneratedColumn<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<int> get attempts =>
      $composableBuilder(column: $table.attempts, builder: (column) => column);

  GeneratedColumn<DateTime> get nextAttemptAt => $composableBuilder(
    column: $table.nextAttemptAt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get errorCode =>
      $composableBuilder(column: $table.errorCode, builder: (column) => column);
}

class $$AckQueueTableTableManager
    extends
        RootTableManager<
          _$RanchDatabase,
          $AckQueueTable,
          AckQueueData,
          $$AckQueueTableFilterComposer,
          $$AckQueueTableOrderingComposer,
          $$AckQueueTableAnnotationComposer,
          $$AckQueueTableCreateCompanionBuilder,
          $$AckQueueTableUpdateCompanionBuilder,
          (
            AckQueueData,
            BaseReferences<_$RanchDatabase, $AckQueueTable, AckQueueData>,
          ),
          AckQueueData,
          PrefetchHooks Function()
        > {
  $$AckQueueTableTableManager(_$RanchDatabase db, $AckQueueTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$AckQueueTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$AckQueueTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$AckQueueTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> accountId = const Value.absent(),
                Value<String> ranchId = const Value.absent(),
                Value<String> deviceSn = const Value.absent(),
                Value<String> recordId = const Value.absent(),
                Value<int> sourceBatchId = const Value.absent(),
                Value<String?> payloadSha256 = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<int> attempts = const Value.absent(),
                Value<DateTime?> nextAttemptAt = const Value.absent(),
                Value<String?> errorCode = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AckQueueCompanion(
                accountId: accountId,
                ranchId: ranchId,
                deviceSn: deviceSn,
                recordId: recordId,
                sourceBatchId: sourceBatchId,
                payloadSha256: payloadSha256,
                status: status,
                attempts: attempts,
                nextAttemptAt: nextAttemptAt,
                errorCode: errorCode,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String accountId,
                required String ranchId,
                required String deviceSn,
                required String recordId,
                required int sourceBatchId,
                Value<String?> payloadSha256 = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<int> attempts = const Value.absent(),
                Value<DateTime?> nextAttemptAt = const Value.absent(),
                Value<String?> errorCode = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AckQueueCompanion.insert(
                accountId: accountId,
                ranchId: ranchId,
                deviceSn: deviceSn,
                recordId: recordId,
                sourceBatchId: sourceBatchId,
                payloadSha256: payloadSha256,
                status: status,
                attempts: attempts,
                nextAttemptAt: nextAttemptAt,
                errorCode: errorCode,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$AckQueueTableProcessedTableManager =
    ProcessedTableManager<
      _$RanchDatabase,
      $AckQueueTable,
      AckQueueData,
      $$AckQueueTableFilterComposer,
      $$AckQueueTableOrderingComposer,
      $$AckQueueTableAnnotationComposer,
      $$AckQueueTableCreateCompanionBuilder,
      $$AckQueueTableUpdateCompanionBuilder,
      (
        AckQueueData,
        BaseReferences<_$RanchDatabase, $AckQueueTable, AckQueueData>,
      ),
      AckQueueData,
      PrefetchHooks Function()
    >;
typedef $$CloudQueueTableCreateCompanionBuilder =
    CloudQueueCompanion Function({
      required String accountId,
      required String ranchId,
      required String recordId,
      Value<String> status,
      Value<int> attempts,
      Value<DateTime?> nextAttemptAt,
      Value<String?> errorCode,
      Value<int> rowid,
    });
typedef $$CloudQueueTableUpdateCompanionBuilder =
    CloudQueueCompanion Function({
      Value<String> accountId,
      Value<String> ranchId,
      Value<String> recordId,
      Value<String> status,
      Value<int> attempts,
      Value<DateTime?> nextAttemptAt,
      Value<String?> errorCode,
      Value<int> rowid,
    });

class $$CloudQueueTableFilterComposer
    extends Composer<_$RanchDatabase, $CloudQueueTable> {
  $$CloudQueueTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get ranchId => $composableBuilder(
    column: $table.ranchId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get recordId => $composableBuilder(
    column: $table.recordId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get attempts => $composableBuilder(
    column: $table.attempts,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get nextAttemptAt => $composableBuilder(
    column: $table.nextAttemptAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get errorCode => $composableBuilder(
    column: $table.errorCode,
    builder: (column) => ColumnFilters(column),
  );
}

class $$CloudQueueTableOrderingComposer
    extends Composer<_$RanchDatabase, $CloudQueueTable> {
  $$CloudQueueTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get ranchId => $composableBuilder(
    column: $table.ranchId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get recordId => $composableBuilder(
    column: $table.recordId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get attempts => $composableBuilder(
    column: $table.attempts,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get nextAttemptAt => $composableBuilder(
    column: $table.nextAttemptAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get errorCode => $composableBuilder(
    column: $table.errorCode,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$CloudQueueTableAnnotationComposer
    extends Composer<_$RanchDatabase, $CloudQueueTable> {
  $$CloudQueueTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get accountId =>
      $composableBuilder(column: $table.accountId, builder: (column) => column);

  GeneratedColumn<String> get ranchId =>
      $composableBuilder(column: $table.ranchId, builder: (column) => column);

  GeneratedColumn<String> get recordId =>
      $composableBuilder(column: $table.recordId, builder: (column) => column);

  GeneratedColumn<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<int> get attempts =>
      $composableBuilder(column: $table.attempts, builder: (column) => column);

  GeneratedColumn<DateTime> get nextAttemptAt => $composableBuilder(
    column: $table.nextAttemptAt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get errorCode =>
      $composableBuilder(column: $table.errorCode, builder: (column) => column);
}

class $$CloudQueueTableTableManager
    extends
        RootTableManager<
          _$RanchDatabase,
          $CloudQueueTable,
          CloudQueueData,
          $$CloudQueueTableFilterComposer,
          $$CloudQueueTableOrderingComposer,
          $$CloudQueueTableAnnotationComposer,
          $$CloudQueueTableCreateCompanionBuilder,
          $$CloudQueueTableUpdateCompanionBuilder,
          (
            CloudQueueData,
            BaseReferences<_$RanchDatabase, $CloudQueueTable, CloudQueueData>,
          ),
          CloudQueueData,
          PrefetchHooks Function()
        > {
  $$CloudQueueTableTableManager(_$RanchDatabase db, $CloudQueueTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$CloudQueueTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$CloudQueueTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$CloudQueueTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> accountId = const Value.absent(),
                Value<String> ranchId = const Value.absent(),
                Value<String> recordId = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<int> attempts = const Value.absent(),
                Value<DateTime?> nextAttemptAt = const Value.absent(),
                Value<String?> errorCode = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => CloudQueueCompanion(
                accountId: accountId,
                ranchId: ranchId,
                recordId: recordId,
                status: status,
                attempts: attempts,
                nextAttemptAt: nextAttemptAt,
                errorCode: errorCode,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String accountId,
                required String ranchId,
                required String recordId,
                Value<String> status = const Value.absent(),
                Value<int> attempts = const Value.absent(),
                Value<DateTime?> nextAttemptAt = const Value.absent(),
                Value<String?> errorCode = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => CloudQueueCompanion.insert(
                accountId: accountId,
                ranchId: ranchId,
                recordId: recordId,
                status: status,
                attempts: attempts,
                nextAttemptAt: nextAttemptAt,
                errorCode: errorCode,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$CloudQueueTableProcessedTableManager =
    ProcessedTableManager<
      _$RanchDatabase,
      $CloudQueueTable,
      CloudQueueData,
      $$CloudQueueTableFilterComposer,
      $$CloudQueueTableOrderingComposer,
      $$CloudQueueTableAnnotationComposer,
      $$CloudQueueTableCreateCompanionBuilder,
      $$CloudQueueTableUpdateCompanionBuilder,
      (
        CloudQueueData,
        BaseReferences<_$RanchDatabase, $CloudQueueTable, CloudQueueData>,
      ),
      CloudQueueData,
      PrefetchHooks Function()
    >;
typedef $$OfflineFieldQueueTableCreateCompanionBuilder =
    OfflineFieldQueueCompanion Function({
      required String accountId,
      required String ranchId,
      required String mutationId,
      required String kind,
      required String targetId,
      required String clientUuid,
      required String payloadJson,
      Value<String> photoPathsJson,
      Value<String> status,
      Value<int> attempts,
      Value<String?> errorCode,
      required DateTime createdAt,
      required DateTime updatedAt,
      Value<int> rowid,
    });
typedef $$OfflineFieldQueueTableUpdateCompanionBuilder =
    OfflineFieldQueueCompanion Function({
      Value<String> accountId,
      Value<String> ranchId,
      Value<String> mutationId,
      Value<String> kind,
      Value<String> targetId,
      Value<String> clientUuid,
      Value<String> payloadJson,
      Value<String> photoPathsJson,
      Value<String> status,
      Value<int> attempts,
      Value<String?> errorCode,
      Value<DateTime> createdAt,
      Value<DateTime> updatedAt,
      Value<int> rowid,
    });

class $$OfflineFieldQueueTableFilterComposer
    extends Composer<_$RanchDatabase, $OfflineFieldQueueTable> {
  $$OfflineFieldQueueTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get ranchId => $composableBuilder(
    column: $table.ranchId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get mutationId => $composableBuilder(
    column: $table.mutationId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get targetId => $composableBuilder(
    column: $table.targetId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get clientUuid => $composableBuilder(
    column: $table.clientUuid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get payloadJson => $composableBuilder(
    column: $table.payloadJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get photoPathsJson => $composableBuilder(
    column: $table.photoPathsJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get attempts => $composableBuilder(
    column: $table.attempts,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get errorCode => $composableBuilder(
    column: $table.errorCode,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$OfflineFieldQueueTableOrderingComposer
    extends Composer<_$RanchDatabase, $OfflineFieldQueueTable> {
  $$OfflineFieldQueueTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get ranchId => $composableBuilder(
    column: $table.ranchId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get mutationId => $composableBuilder(
    column: $table.mutationId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get targetId => $composableBuilder(
    column: $table.targetId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get clientUuid => $composableBuilder(
    column: $table.clientUuid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get payloadJson => $composableBuilder(
    column: $table.payloadJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get photoPathsJson => $composableBuilder(
    column: $table.photoPathsJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get attempts => $composableBuilder(
    column: $table.attempts,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get errorCode => $composableBuilder(
    column: $table.errorCode,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$OfflineFieldQueueTableAnnotationComposer
    extends Composer<_$RanchDatabase, $OfflineFieldQueueTable> {
  $$OfflineFieldQueueTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get accountId =>
      $composableBuilder(column: $table.accountId, builder: (column) => column);

  GeneratedColumn<String> get ranchId =>
      $composableBuilder(column: $table.ranchId, builder: (column) => column);

  GeneratedColumn<String> get mutationId => $composableBuilder(
    column: $table.mutationId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<String> get targetId =>
      $composableBuilder(column: $table.targetId, builder: (column) => column);

  GeneratedColumn<String> get clientUuid => $composableBuilder(
    column: $table.clientUuid,
    builder: (column) => column,
  );

  GeneratedColumn<String> get payloadJson => $composableBuilder(
    column: $table.payloadJson,
    builder: (column) => column,
  );

  GeneratedColumn<String> get photoPathsJson => $composableBuilder(
    column: $table.photoPathsJson,
    builder: (column) => column,
  );

  GeneratedColumn<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<int> get attempts =>
      $composableBuilder(column: $table.attempts, builder: (column) => column);

  GeneratedColumn<String> get errorCode =>
      $composableBuilder(column: $table.errorCode, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$OfflineFieldQueueTableTableManager
    extends
        RootTableManager<
          _$RanchDatabase,
          $OfflineFieldQueueTable,
          OfflineFieldQueueData,
          $$OfflineFieldQueueTableFilterComposer,
          $$OfflineFieldQueueTableOrderingComposer,
          $$OfflineFieldQueueTableAnnotationComposer,
          $$OfflineFieldQueueTableCreateCompanionBuilder,
          $$OfflineFieldQueueTableUpdateCompanionBuilder,
          (
            OfflineFieldQueueData,
            BaseReferences<
              _$RanchDatabase,
              $OfflineFieldQueueTable,
              OfflineFieldQueueData
            >,
          ),
          OfflineFieldQueueData,
          PrefetchHooks Function()
        > {
  $$OfflineFieldQueueTableTableManager(
    _$RanchDatabase db,
    $OfflineFieldQueueTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$OfflineFieldQueueTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$OfflineFieldQueueTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$OfflineFieldQueueTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> accountId = const Value.absent(),
                Value<String> ranchId = const Value.absent(),
                Value<String> mutationId = const Value.absent(),
                Value<String> kind = const Value.absent(),
                Value<String> targetId = const Value.absent(),
                Value<String> clientUuid = const Value.absent(),
                Value<String> payloadJson = const Value.absent(),
                Value<String> photoPathsJson = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<int> attempts = const Value.absent(),
                Value<String?> errorCode = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => OfflineFieldQueueCompanion(
                accountId: accountId,
                ranchId: ranchId,
                mutationId: mutationId,
                kind: kind,
                targetId: targetId,
                clientUuid: clientUuid,
                payloadJson: payloadJson,
                photoPathsJson: photoPathsJson,
                status: status,
                attempts: attempts,
                errorCode: errorCode,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String accountId,
                required String ranchId,
                required String mutationId,
                required String kind,
                required String targetId,
                required String clientUuid,
                required String payloadJson,
                Value<String> photoPathsJson = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<int> attempts = const Value.absent(),
                Value<String?> errorCode = const Value.absent(),
                required DateTime createdAt,
                required DateTime updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => OfflineFieldQueueCompanion.insert(
                accountId: accountId,
                ranchId: ranchId,
                mutationId: mutationId,
                kind: kind,
                targetId: targetId,
                clientUuid: clientUuid,
                payloadJson: payloadJson,
                photoPathsJson: photoPathsJson,
                status: status,
                attempts: attempts,
                errorCode: errorCode,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$OfflineFieldQueueTableProcessedTableManager =
    ProcessedTableManager<
      _$RanchDatabase,
      $OfflineFieldQueueTable,
      OfflineFieldQueueData,
      $$OfflineFieldQueueTableFilterComposer,
      $$OfflineFieldQueueTableOrderingComposer,
      $$OfflineFieldQueueTableAnnotationComposer,
      $$OfflineFieldQueueTableCreateCompanionBuilder,
      $$OfflineFieldQueueTableUpdateCompanionBuilder,
      (
        OfflineFieldQueueData,
        BaseReferences<
          _$RanchDatabase,
          $OfflineFieldQueueTable,
          OfflineFieldQueueData
        >,
      ),
      OfflineFieldQueueData,
      PrefetchHooks Function()
    >;
typedef $$PhotoIndexTableCreateCompanionBuilder =
    PhotoIndexCompanion Function({
      required String accountId,
      required String ranchId,
      required String recordId,
      required int photoIndex,
      required String variant,
      Value<String?> tempPath,
      Value<String?> localPath,
      Value<int?> byteSize,
      Value<String?> sha256,
      Value<String> downloadState,
      Value<String> uploadState,
      Value<int> rowid,
    });
typedef $$PhotoIndexTableUpdateCompanionBuilder =
    PhotoIndexCompanion Function({
      Value<String> accountId,
      Value<String> ranchId,
      Value<String> recordId,
      Value<int> photoIndex,
      Value<String> variant,
      Value<String?> tempPath,
      Value<String?> localPath,
      Value<int?> byteSize,
      Value<String?> sha256,
      Value<String> downloadState,
      Value<String> uploadState,
      Value<int> rowid,
    });

class $$PhotoIndexTableFilterComposer
    extends Composer<_$RanchDatabase, $PhotoIndexTable> {
  $$PhotoIndexTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get ranchId => $composableBuilder(
    column: $table.ranchId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get recordId => $composableBuilder(
    column: $table.recordId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get photoIndex => $composableBuilder(
    column: $table.photoIndex,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get variant => $composableBuilder(
    column: $table.variant,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get tempPath => $composableBuilder(
    column: $table.tempPath,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get localPath => $composableBuilder(
    column: $table.localPath,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get byteSize => $composableBuilder(
    column: $table.byteSize,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get sha256 => $composableBuilder(
    column: $table.sha256,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get downloadState => $composableBuilder(
    column: $table.downloadState,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get uploadState => $composableBuilder(
    column: $table.uploadState,
    builder: (column) => ColumnFilters(column),
  );
}

class $$PhotoIndexTableOrderingComposer
    extends Composer<_$RanchDatabase, $PhotoIndexTable> {
  $$PhotoIndexTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get accountId => $composableBuilder(
    column: $table.accountId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get ranchId => $composableBuilder(
    column: $table.ranchId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get recordId => $composableBuilder(
    column: $table.recordId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get photoIndex => $composableBuilder(
    column: $table.photoIndex,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get variant => $composableBuilder(
    column: $table.variant,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get tempPath => $composableBuilder(
    column: $table.tempPath,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get localPath => $composableBuilder(
    column: $table.localPath,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get byteSize => $composableBuilder(
    column: $table.byteSize,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sha256 => $composableBuilder(
    column: $table.sha256,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get downloadState => $composableBuilder(
    column: $table.downloadState,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get uploadState => $composableBuilder(
    column: $table.uploadState,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$PhotoIndexTableAnnotationComposer
    extends Composer<_$RanchDatabase, $PhotoIndexTable> {
  $$PhotoIndexTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get accountId =>
      $composableBuilder(column: $table.accountId, builder: (column) => column);

  GeneratedColumn<String> get ranchId =>
      $composableBuilder(column: $table.ranchId, builder: (column) => column);

  GeneratedColumn<String> get recordId =>
      $composableBuilder(column: $table.recordId, builder: (column) => column);

  GeneratedColumn<int> get photoIndex => $composableBuilder(
    column: $table.photoIndex,
    builder: (column) => column,
  );

  GeneratedColumn<String> get variant =>
      $composableBuilder(column: $table.variant, builder: (column) => column);

  GeneratedColumn<String> get tempPath =>
      $composableBuilder(column: $table.tempPath, builder: (column) => column);

  GeneratedColumn<String> get localPath =>
      $composableBuilder(column: $table.localPath, builder: (column) => column);

  GeneratedColumn<int> get byteSize =>
      $composableBuilder(column: $table.byteSize, builder: (column) => column);

  GeneratedColumn<String> get sha256 =>
      $composableBuilder(column: $table.sha256, builder: (column) => column);

  GeneratedColumn<String> get downloadState => $composableBuilder(
    column: $table.downloadState,
    builder: (column) => column,
  );

  GeneratedColumn<String> get uploadState => $composableBuilder(
    column: $table.uploadState,
    builder: (column) => column,
  );
}

class $$PhotoIndexTableTableManager
    extends
        RootTableManager<
          _$RanchDatabase,
          $PhotoIndexTable,
          PhotoIndexData,
          $$PhotoIndexTableFilterComposer,
          $$PhotoIndexTableOrderingComposer,
          $$PhotoIndexTableAnnotationComposer,
          $$PhotoIndexTableCreateCompanionBuilder,
          $$PhotoIndexTableUpdateCompanionBuilder,
          (
            PhotoIndexData,
            BaseReferences<_$RanchDatabase, $PhotoIndexTable, PhotoIndexData>,
          ),
          PhotoIndexData,
          PrefetchHooks Function()
        > {
  $$PhotoIndexTableTableManager(_$RanchDatabase db, $PhotoIndexTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$PhotoIndexTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$PhotoIndexTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$PhotoIndexTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> accountId = const Value.absent(),
                Value<String> ranchId = const Value.absent(),
                Value<String> recordId = const Value.absent(),
                Value<int> photoIndex = const Value.absent(),
                Value<String> variant = const Value.absent(),
                Value<String?> tempPath = const Value.absent(),
                Value<String?> localPath = const Value.absent(),
                Value<int?> byteSize = const Value.absent(),
                Value<String?> sha256 = const Value.absent(),
                Value<String> downloadState = const Value.absent(),
                Value<String> uploadState = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PhotoIndexCompanion(
                accountId: accountId,
                ranchId: ranchId,
                recordId: recordId,
                photoIndex: photoIndex,
                variant: variant,
                tempPath: tempPath,
                localPath: localPath,
                byteSize: byteSize,
                sha256: sha256,
                downloadState: downloadState,
                uploadState: uploadState,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String accountId,
                required String ranchId,
                required String recordId,
                required int photoIndex,
                required String variant,
                Value<String?> tempPath = const Value.absent(),
                Value<String?> localPath = const Value.absent(),
                Value<int?> byteSize = const Value.absent(),
                Value<String?> sha256 = const Value.absent(),
                Value<String> downloadState = const Value.absent(),
                Value<String> uploadState = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PhotoIndexCompanion.insert(
                accountId: accountId,
                ranchId: ranchId,
                recordId: recordId,
                photoIndex: photoIndex,
                variant: variant,
                tempPath: tempPath,
                localPath: localPath,
                byteSize: byteSize,
                sha256: sha256,
                downloadState: downloadState,
                uploadState: uploadState,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$PhotoIndexTableProcessedTableManager =
    ProcessedTableManager<
      _$RanchDatabase,
      $PhotoIndexTable,
      PhotoIndexData,
      $$PhotoIndexTableFilterComposer,
      $$PhotoIndexTableOrderingComposer,
      $$PhotoIndexTableAnnotationComposer,
      $$PhotoIndexTableCreateCompanionBuilder,
      $$PhotoIndexTableUpdateCompanionBuilder,
      (
        PhotoIndexData,
        BaseReferences<_$RanchDatabase, $PhotoIndexTable, PhotoIndexData>,
      ),
      PhotoIndexData,
      PrefetchHooks Function()
    >;

class $RanchDatabaseManager {
  final _$RanchDatabase _db;
  $RanchDatabaseManager(this._db);
  $$ContractCacheTableTableManager get contractCache =>
      $$ContractCacheTableTableManager(_db, _db.contractCache);
  $$LocalZonesTableTableManager get localZones =>
      $$LocalZonesTableTableManager(_db, _db.localZones);
  $$LocalFlocksTableTableManager get localFlocks =>
      $$LocalFlocksTableTableManager(_db, _db.localFlocks);
  $$LocalDevicesTableTableManager get localDevices =>
      $$LocalDevicesTableTableManager(_db, _db.localDevices);
  $$LocalBatchesTableTableManager get localBatches =>
      $$LocalBatchesTableTableManager(_db, _db.localBatches);
  $$LocalSheepTableTableManager get localSheep =>
      $$LocalSheepTableTableManager(_db, _db.localSheep);
  $$ArchivedWoolBatchesTableTableManager get archivedWoolBatches =>
      $$ArchivedWoolBatchesTableTableManager(_db, _db.archivedWoolBatches);
  $$WoolRecordsTableTableManager get woolRecords =>
      $$WoolRecordsTableTableManager(_db, _db.woolRecords);
  $$AckQueueTableTableManager get ackQueue =>
      $$AckQueueTableTableManager(_db, _db.ackQueue);
  $$CloudQueueTableTableManager get cloudQueue =>
      $$CloudQueueTableTableManager(_db, _db.cloudQueue);
  $$OfflineFieldQueueTableTableManager get offlineFieldQueue =>
      $$OfflineFieldQueueTableTableManager(_db, _db.offlineFieldQueue);
  $$PhotoIndexTableTableManager get photoIndex =>
      $$PhotoIndexTableTableManager(_db, _db.photoIndex);
}
