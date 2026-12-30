// 用 UTC 午夜表示牧场日历日，跨夏令时比较日期时一天仍为 24 小时。
DateTime ranchDay(DateTime instant, String? timeZone) {
  final utc = instant.toUtc();
  // 牧场可选的澳洲时区及新西兰，按当地现行夏令时规则换算。
  final (standard, summer) = switch (timeZone) {
    'Australia/Perth' => (480, 0),
    'Australia/Eucla' => (525, 0),
    'Australia/Darwin' => (570, 0),
    'Australia/Brisbane' => (600, 0),
    'Australia/Adelaide' || 'Australia/Broken_Hill' => (570, 60),
    'Australia/Lord_Howe' => (630, 30),
    'Pacific/Auckland' => (720, 60),
    'Pacific/Chatham' => (765, 60),
    _ => (600, 60), // Sydney（默认）、Melbourne 和 Hobart
  };
  var offset = standard;
  if (summer != 0) {
    final nz = standard >= 720;
    // 澳大利亚 10 月首个周日、新西兰 9 月最后一个周日开始，均于 4 月首个周日结束。
    DateTime transition(int month, int day, int minutes) {
      final base = DateTime.utc(utc.year, month, day);
      return base.add(Duration(days: 7 - base.weekday, minutes: minutes));
    }

    final start = transition(
      nz ? 9 : 10,
      nz ? 24 : 1,
      120 - (nz ? 720 : standard),
    );
    final end = transition(
      4,
      1,
      120 - (nz ? 720 : standard) - (summer == 30 ? 30 : 0),
    );
    if (utc.isBefore(end) || !utc.isBefore(start)) offset += summer;
  }
  final local = utc.add(Duration(minutes: offset));
  return DateTime.utc(local.year, local.month, local.day);
}
