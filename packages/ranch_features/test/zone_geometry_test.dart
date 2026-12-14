import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_features/ranch_features.dart';

Map<String, Object> ring(List<List<num>> points) => {
  'type': 'Polygon',
  'coordinates': [points],
};

void main() {
  test('保存单外环时经度在前且自动闭合，读取时恢复编辑顶点', () {
    const vertices = [
      ZoneVertex(150, -30),
      ZoneVertex(151, -30),
      ZoneVertex(151, -31),
    ];
    final json = ZoneGeometry.polygon(vertices);
    final points = (json['coordinates'] as List).single as List;
    expect(points, [
      [150.0, -30.0],
      [151.0, -30.0],
      [151.0, -31.0],
      [150.0, -30.0],
    ]);
    expect(ZoneGeometry.read(json), vertices);
    expect(
      ZoneGeometry.read(ZoneGeometry.polygon(vertices.reversed.toList())),
      vertices.reversed.toList(),
    );
  });
  test('拒绝未闭合、少于三个不同点、重复顶点和零面积', () {
    for (final coordinates in [
      [
        [0, 0],
        [1, 0],
        [0, 1],
        [1, 1],
      ],
      [
        [0, 0],
        [1, 0],
        [1, 0],
        [0, 0],
      ],
      [
        [0, 0],
        [1, 0],
        [0, 1],
        [1, 0],
        [0, 0],
      ],
      [
        [0, 0],
        [1, 1],
        [2, 2],
        [0, 0],
      ],
    ]) {
      expect(ZoneGeometry.read(ring(coordinates)), isNull);
    }
  });
  test('拒绝自交、非相邻接触与共线边重叠', () {
    for (final coordinates in [
      [
        [0, 0],
        [3, 3],
        [0, 3],
        [3, 0],
        [0, 0],
      ],
      [
        [0, 0],
        [4, 0],
        [4, 4],
        [2, 0],
        [0, 4],
        [0, 0],
      ],
      [
        [0, 0],
        [3, 0],
        [1, 0],
        [1, 2],
        [0, 2],
        [0, 0],
      ],
      [
        [0, 0],
        [4, 0],
        [4, 3],
        [1, 3],
        [1, 0],
        [3, 0],
        [3, 2],
        [0, 2],
        [0, 0],
      ],
    ]) {
      expect(ZoneGeometry.read(ring(coordinates)), isNull);
    }
  });
  test('允许同向共线且不重叠的相邻边', () {
    expect(
      ZoneGeometry.read(
        ring([
          [0, 0],
          [1, 0],
          [2, 0],
          [2, 2],
          [0, 2],
          [0, 0],
        ]),
      ),
      isNotNull,
    );
  });
  test('拒绝越界、非数值、非有限坐标、洞和 MultiPolygon', () {
    for (final coordinates in [
      [
        [181, 0],
        [1, 0],
        [0, 1],
        [181, 0],
      ],
      [
        [0, 91],
        [1, 0],
        [0, 1],
        [0, 91],
      ],
      [
        [double.nan, 0],
        [1, 0],
        [0, 1],
        [double.nan, 0],
      ],
      [
        [0, double.infinity],
        [1, 0],
        [0, 1],
        [0, double.infinity],
      ],
    ]) {
      expect(ZoneGeometry.read(ring(coordinates)), isNull);
    }
    expect(
      ZoneGeometry.read({
        'type': 'Polygon',
        'coordinates': [
          [
            ['x', 0],
            [1, 0],
            [0, 1],
            ['x', 0],
          ],
        ],
      }),
      isNull,
    );
    expect(
      ZoneGeometry.read({
        'type': 'Polygon',
        'coordinates': [
          [
            [0, 0],
            [3, 0],
            [3, 3],
            [0, 0],
          ],
          [
            [1, 1],
            [2, 1],
            [2, 2],
            [1, 1],
          ],
        ],
      }),
      isNull,
    );
    expect(
      ZoneGeometry.read({'type': 'MultiPolygon', 'coordinates': []}),
      isNull,
    );
    expect(ZoneGeometry.read('invalid JSON'), isNull);
    expect(
      () => ZoneGeometry.polygon([const ZoneVertex(0, 0)]),
      throwsFormatException,
    );
  });
}
