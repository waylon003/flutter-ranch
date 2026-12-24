class FarmInventory {
  const FarmInventory({
    required this.id,
    required this.name,
    required this.category,
    required this.remainingQty,
    required this.unit,
    this.meatWhpDays = 0,
    this.esiDays = 0,
    this.costPerUnit,
  });

  final String id;
  final String name;
  final String category;
  final num remainingQty;
  final String unit;
  final int meatWhpDays;
  final int esiDays;
  final num? costPerUnit;

  factory FarmInventory.fromJson(Map<String, dynamic> json) => FarmInventory(
    id: json['id'] as String,
    name: json['name'] as String? ?? '',
    category: json['category'] as String? ?? '',
    remainingQty: json['remaining_qty'] as num? ?? 0,
    unit: json['unit'] as String? ?? '',
    meatWhpDays: (json['meat_whp_days'] as num?)?.toInt() ?? 0,
    esiDays: (json['esi_days'] as num?)?.toInt() ?? 0,
    costPerUnit: json['cost_per_unit'] as num?,
  );

  bool get isFeed => category == 'FEED';
}
