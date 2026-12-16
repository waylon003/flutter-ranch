import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:ranch_features/src/zone_map_bitmaps.dart';
import 'package:ranch_ui/ranch_ui.dart';

void main() {
  testWidgets('顶点是居中的圆点且透明边缘提供48dp触摸范围', (tester) async {
    await tester.runAsync(() async {
      final bitmap =
          await ZoneMapBitmaps().point(start: true, ratio: 2) as BytesMapBitmap;
      expect(bitmap.width, 48);
      expect(bitmap.height, 48);
      final codec = await ui.instantiateImageCodec(bitmap.byteData);
      final image = (await codec.getNextFrame()).image;
      final raw = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!.buffer.asUint8List();
      expect(image.width, 96);
      expect(raw[3], 0);
      expect(raw[((48 * 96 + 48) * 4) + 3], 255);
      // 圆点的下方是透明区域，不能出现默认图钉的尖角。
      expect(raw[((78 * 96 + 48) * 4) + 3], 0);
      image.dispose();
      codec.dispose();
    });
  });
  testWidgets('距离标签随系统文字放大且相同标签复用图标', (tester) async {
    await tester.runAsync(() async {
      final renderer = ZoneMapBitmaps();
      final normal =
          await renderer.distance(
                '152 m',
                ratio: 2,
                textScaler: TextScaler.noScaling,
              )
              as BytesMapBitmap;
      final large =
          await renderer.distance(
                '152 m',
                ratio: 2,
                textScaler: TextScaler.linear(2),
              )
              as BytesMapBitmap;
      expect(large.width, greaterThan(normal.width!));
      expect(large.height, greaterThan(normal.height!));
      expect(
        await renderer.distance(
          '152 m',
          ratio: 2,
          textScaler: TextScaler.noScaling,
        ),
        same(normal),
      );
    });
  });
  testWidgets('分区设备图标徽标保证48dp最小触控区且按分区颜色和数量缓存', (tester) async {
    await tester.runAsync(() async {
      final renderer = ZoneMapBitmaps();
      final badgeA =
          await renderer.zoneDeviceBadge(
                count: 3,
                zoneColor: MoxtonColors.zonePalette[0],
                selected: false,
                ratio: 2,
                textScaler: TextScaler.noScaling,
              )
              as BytesMapBitmap;
      final badgeACached =
          await renderer.zoneDeviceBadge(
                count: 3,
                zoneColor: MoxtonColors.zonePalette[0],
                selected: false,
                ratio: 2,
                textScaler: TextScaler.noScaling,
              )
              as BytesMapBitmap;
      final badgeB =
          await renderer.zoneDeviceBadge(
                count: 12,
                zoneColor: MoxtonColors.zonePalette[1],
                selected: true,
                zoneLabel: 'North paddock',
                ratio: 2,
                textScaler: TextScaler.noScaling,
              )
              as BytesMapBitmap;
      expect(badgeA.width, greaterThanOrEqualTo(48));
      expect(badgeA.height, greaterThanOrEqualTo(48));
      expect(badgeACached, same(badgeA));
      expect(badgeB, isNot(same(badgeA)));
      expect(badgeB.height, greaterThan(badgeA.height!));
    });
  });
}
