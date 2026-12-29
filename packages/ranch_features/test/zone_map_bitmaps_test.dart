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

  testWidgets('V2.1 分区中心现场状态气泡展示头数与红底 W 停药期角标（不混入设备数），满足 48dp 并按状态缓存', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final renderer = ZoneMapBitmaps();
      final withWhp =
          await renderer.zoneFieldStatusBadge(
                headcount: 180,
                hasWithholding: true,
                zoneColor: MoxtonColors.zonePalette[0],
                selected: true,
                zoneLabel: 'North paddock',
                headUnit: '头',
                ratio: 2,
                textScaler: TextScaler.noScaling,
              )
              as BytesMapBitmap;
      final withWhpCached =
          await renderer.zoneFieldStatusBadge(
                headcount: 180,
                hasWithholding: true,
                zoneColor: MoxtonColors.zonePalette[0],
                selected: true,
                zoneLabel: 'North paddock',
                headUnit: '头',
                ratio: 2,
                textScaler: TextScaler.noScaling,
              )
              as BytesMapBitmap;
      final withoutWhp =
          await renderer.zoneFieldStatusBadge(
                headcount: 180,
                hasWithholding: false,
                zoneColor: MoxtonColors.zonePalette[0],
                selected: true,
                zoneLabel: 'North paddock',
                headUnit: '头',
                ratio: 2,
                textScaler: TextScaler.noScaling,
              )
              as BytesMapBitmap;
      final withWhpCompact =
          await renderer.zoneFieldStatusBadge(
                headcount: 180,
                hasWithholding: true,
                zoneColor: MoxtonColors.zonePalette[0],
                selected: true,
                headUnit: '头',
                ratio: 2,
                textScaler: TextScaler.noScaling,
              )
              as BytesMapBitmap;
      final withoutWhpCompact =
          await renderer.zoneFieldStatusBadge(
                headcount: 180,
                hasWithholding: false,
                zoneColor: MoxtonColors.zonePalette[0],
                selected: true,
                headUnit: '头',
                ratio: 2,
                textScaler: TextScaler.noScaling,
              )
              as BytesMapBitmap;
      final emptyFallback =
          await renderer.zoneFieldStatusBadge(
                headcount: 0,
                hasWithholding: false,
                zoneColor: MoxtonColors.zonePalette[1],
                selected: false,
                zoneLabel: 'Resting paddock',
                headUnit: 'hd',
                ratio: 2,
                textScaler: TextScaler.noScaling,
              )
              as BytesMapBitmap;
      final pureNameBadge =
          await renderer.zoneNameBadge(
                name: 'Resting paddock',
                zoneColor: MoxtonColors.zonePalette[1],
                selected: false,
                ratio: 2,
                textScaler: TextScaler.noScaling,
              )
              as BytesMapBitmap;

      expect(withWhp.width, greaterThanOrEqualTo(48));
      expect(withWhp.height, greaterThanOrEqualTo(48));
      expect(withWhpCached, same(withWhp));
      expect(withoutWhp, isNot(same(withWhp)));
      expect(withWhpCompact.width!, greaterThan(withoutWhpCompact.width!));
      expect(emptyFallback.width, greaterThanOrEqualTo(48));
      expect(emptyFallback.height, greaterThanOrEqualTo(48));
      // 无畜群且无停药期警告时，直接复用简洁分区名称胶囊。
      expect(emptyFallback, same(pureNameBadge));

      // 验证停药期红底 W 像素确实绘制在位图中。
      final codec = await ui.instantiateImageCodec(withWhp.byteData);
      final image = (await codec.getNextFrame()).image;
      final raw = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!.buffer.asUint8List();
      var redPixels = 0;
      for (var i = 0; i < raw.length; i += 4) {
        if (raw[i] > 195 &&
            raw[i + 1] < 85 &&
            raw[i + 2] < 85 &&
            raw[i + 3] > 200) {
          redPixels++;
        }
      }
      expect(redPixels, greaterThan(40));
      image.dispose();
      codec.dispose();
    });
  });

  testWidgets('畜群状态气泡在有头数时绘制牲畜矢量图标，无畜群时直接回退名称胶囊，转场滚轮不裁切且图标位置恒定', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final renderer = ZoneMapBitmaps();
      const zoneColor = Color(0xFF4DA6FF);

      Future<({ui.Image image, List<int> rgba})> decode(
        BytesMapBitmap bitmap,
      ) async {
        final codec = await ui.instantiateImageCodec(bitmap.byteData);
        final image = (await codec.getNextFrame()).image;
        final rgba = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!.buffer.asUint8List();
        codec.dispose();
        return (image: image, rgba: rgba);
      }

      int countColorInRect(
        ui.Image image,
        List<int> rgba,
        Rect pxRect,
        Color target,
      ) {
        final minX = pxRect.left.floor().clamp(0, image.width);
        final maxX = pxRect.right.ceil().clamp(0, image.width);
        final minY = pxRect.top.floor().clamp(0, image.height);
        final maxY = pxRect.bottom.ceil().clamp(0, image.height);
        final tr = (target.r * 255).round();
        final tg = (target.g * 255).round();
        final tb = (target.b * 255).round();
        var count = 0;
        for (var y = minY; y < maxY; y++) {
          for (var x = minX; x < maxX; x++) {
            final idx = (y * image.width + x) * 4;
            final a = rgba[idx + 3];
            if (a < 180) continue;
            if ((rgba[idx] - tr).abs() <= 45 &&
                (rgba[idx + 1] - tg).abs() <= 45 &&
                (rgba[idx + 2] - tb).abs() <= 45) {
              count++;
            }
          }
        }
        return count;
      }

      // 1. 有畜群 vs 无畜群（直接回退纯名称胶囊）及文字缩放校验。
      final withFlock =
          await renderer.zoneFieldStatusBadge(
                headcount: 120,
                hasWithholding: false,
                zoneColor: zoneColor,
                selected: false,
                headUnit: 'hd',
                ratio: 2,
                textScaler: const TextScaler.linear(1.3),
              )
              as BytesMapBitmap;
      final emptyWithName =
          await renderer.zoneFieldStatusBadge(
                headcount: 0,
                hasWithholding: false,
                zoneColor: zoneColor,
                selected: false,
                zoneLabel: '北坡黑麦草场',
                headUnit: '头',
                ratio: 2,
                textScaler: const TextScaler.linear(1.3),
              )
              as BytesMapBitmap;
      final expectedNameOnly =
          await renderer.zoneNameBadge(
                name: '北坡黑麦草场',
                zoneColor: zoneColor,
                selected: false,
                ratio: 2,
                textScaler: const TextScaler.linear(1.3),
              )
              as BytesMapBitmap;
      final scaledNormal =
          await renderer.zoneFieldStatusBadge(
                headcount: 120,
                hasWithholding: false,
                zoneColor: zoneColor,
                selected: false,
                headUnit: 'hd',
                ratio: 2,
                textScaler: TextScaler.noScaling,
              )
              as BytesMapBitmap;

      expect(emptyWithName, same(expectedNameOnly));
      expect(withFlock, isNot(same(emptyWithName)));
      expect(withFlock, isNot(same(scaledNormal)));

      // 校验左侧畜群图标区域存在清晰着色的矢量像素（显著多于旧版 7px 圆点）。
      final flockDecoded = await decode(withFlock);
      final leftIconBand = Rect.fromLTWH(
        flockDecoded.image.width * 0.08,
        flockDecoded.image.height * 0.25,
        flockDecoded.image.width * 0.28,
        flockDecoded.image.height * 0.5,
      );
      final iconPixels = countColorInRect(
        flockDecoded.image,
        flockDecoded.rgba,
        leftIconBand,
        zoneColor,
      );
      expect(iconPixels, greaterThan(90));
      flockDecoded.image.dispose();

      // 2. 转场滚轮动画期间：头数滚动，但胶囊宽度与左侧畜群图标像素坐标保持完全一致。
      final rollStart =
          await renderer.zoneFieldStatusBadge(
                headcount: 145,
                hasWithholding: true,
                zoneColor: zoneColor,
                selected: false,
                zoneLabel: 'North paddock',
                headUnit: 'hd',
                ratio: 2,
                textScaler: const TextScaler.linear(1.3),
                roll: const ZoneHeadRoll(0, 145, 0.15),
              )
              as BytesMapBitmap;
      final rollMid =
          await renderer.zoneFieldStatusBadge(
                headcount: 145,
                hasWithholding: true,
                zoneColor: zoneColor,
                selected: false,
                zoneLabel: 'North paddock',
                headUnit: 'hd',
                ratio: 2,
                textScaler: const TextScaler.linear(1.3),
                roll: const ZoneHeadRoll(0, 145, 0.55),
              )
              as BytesMapBitmap;
      expect(rollStart.width, rollMid.width);
      expect(rollStart.height, rollMid.height);

      final startDecoded = await decode(rollStart);
      final midDecoded = await decode(rollMid);
      final rollIconBand = Rect.fromLTWH(
        startDecoded.image.width * 0.05,
        startDecoded.image.height * 0.34,
        startDecoded.image.width * 0.28,
        startDecoded.image.height * 0.28,
      );
      final startIconPixels = countColorInRect(
        startDecoded.image,
        startDecoded.rgba,
        rollIconBand,
        zoneColor,
      );
      final midIconPixels = countColorInRect(
        midDecoded.image,
        midDecoded.rgba,
        rollIconBand,
        zoneColor,
      );
      expect(startIconPixels, greaterThan(90));
      expect(midIconPixels, startIconPixels);
      startDecoded.image.dispose();
      midDecoded.image.dispose();
    });
  });
}
