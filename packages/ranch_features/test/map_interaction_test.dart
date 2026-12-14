import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_features/ranch_features.dart';

void main() {
  const a = ZoneVertex(147, -35),
      b = ZoneVertex(147.001, -35),
      c = ZoneVertex(147.001, -35.001),
      d = ZoneVertex(147, -35.001);
  test('绘制显式闭合，撤销重做保持顶点顺序，添加新点后清重做', () {
    final drawing = ZoneDrawing();
    expect(drawing.add(a), true);
    expect(drawing.add(b), true);
    expect(drawing.canClose, false);
    drawing.add(c);
    expect(drawing.canClose, true);
    drawing.undo();
    expect(drawing.canRedo, true);
    drawing.redo();
    expect(drawing.points, [a, b, c]);
    drawing.undo();
    drawing.add(d);
    expect(drawing.canRedo, false);
    expect(drawing.add(a), false);
  });
  test('自交轮廓不能完成，拖点后可恢复，面积和周长使用真实地理单位', () {
    final crossed = ZoneDrawing([a, c, b, d]);
    expect(crossed.canClose, false);
    final rectangle = ZoneDrawing([a, b, c, d]);
    expect(rectangle.canClose, true);
    expect(rectangle.hectares, closeTo(1.015, 0.02));
    expect(rectangle.perimeterMeters, inInclusiveRange(400, 410));
    rectangle.move(1, a);
    expect(rectangle.canClose, false);
  });
  test('距离标签逐段绑定边线，闭合后补回起点的一段，撤销不留下旧段', () {
    final drawing = ZoneDrawing([a, b, c, d]);
    expect(drawing.edges(), hasLength(3));
    final closed = drawing.edges(closed: true);
    expect(closed, hasLength(4));
    expect(closed.last.from, d);
    expect(closed.last.to, a);
    expect(closed.first.meters, closeTo(91.188, 0.1));
    expect(closed.first.midpoint.longitude, closeTo(147.0005, 1e-8));
    drawing.undo();
    expect(drawing.edges(), hasLength(2));
    expect(
      ZoneDrawing([
        const ZoneVertex(147, -35),
        const ZoneVertex(147.02, -35),
      ]).edges().single.meters,
      greaterThan(1800),
    );
  });
  test('跨180度经线的距离标签位于短线段中央', () {
    const edge = ZoneEdge(ZoneVertex(179, -35), ZoneVertex(-179, -35));
    expect(edge.midpoint.longitude.abs(), closeTo(180, 1e-9));
  });
}
