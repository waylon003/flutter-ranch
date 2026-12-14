package ranch_zone

import (
	"encoding/json"
	"math"

	p "moxton-ranch/backend/internal/platform"
)

type point struct{ x, y float64 }

func cross(a, b, c point) float64 { return (b.x-a.x)*(c.y-a.y) - (b.y-a.y)*(c.x-a.x) }
func on(a, b, c point) bool {
	return cross(a, b, c) == 0 && c.x >= math.Min(a.x, b.x) && c.x <= math.Max(a.x, b.x) && c.y >= math.Min(a.y, b.y) && c.y <= math.Max(a.y, b.y)
}
func intersects(a, b, c, d point) bool {
	x, y, z, w := cross(a, b, c), cross(a, b, d), cross(c, d, a), cross(c, d, b)
	return on(a, b, c) || on(a, b, d) || on(c, d, a) || on(c, d, b) || ((x < 0 && y > 0 || x > 0 && y < 0) && (z < 0 && w > 0 || z > 0 && w < 0))
}
func ValidateBoundary(value any) error {
	if value == nil {
		return nil
	}
	b, ok := value.(map[string]any)
	if !ok || len(b) != 2 || p.S(b, "type") != "Polygon" {
		return p.Validation()
	}
	rings, ok := b["coordinates"].([]any)
	if !ok || len(rings) != 1 {
		return p.Validation()
	}
	ring, ok := rings[0].([]any)
	if !ok || len(ring) < 4 || len(ring) > 1000 {
		return p.Validation()
	}
	pts := make([]point, len(ring))
	for i, v := range ring {
		xy, ok := v.([]any)
		if !ok || len(xy) != 2 {
			return p.Validation()
		}
		x, xok := xy[0].(json.Number)
		y, yok := xy[1].(json.Number)
		if !xok || !yok {
			return p.Validation()
		}
		xf, ex := x.Float64()
		yf, ey := y.Float64()
		if ex != nil || ey != nil || xf < -180 || xf > 180 || yf < -90 || yf > 90 {
			return p.Validation()
		}
		pts[i] = point{xf, yf}
	}
	n := len(pts) - 1
	if pts[0] != pts[n] {
		return p.Validation()
	}
	area := float64(0)
	for i := 0; i < n; i++ {
		a, b := pts[i], pts[i+1]
		if a == b {
			return p.Validation()
		}
		area += (a.x-pts[0].x)*(b.y-pts[0].y) - (b.x-pts[0].x)*(a.y-pts[0].y)
		prev := pts[(i+n-1)%n]
		if cross(prev, a, b) == 0 && (a.x-prev.x)*(b.x-a.x)+(a.y-prev.y)*(b.y-a.y) < 0 {
			return p.Validation()
		}
		for j := i + 1; j < n; j++ {
			if j == i+1 || i == 0 && j == n-1 {
				continue
			}
			if intersects(a, b, pts[j], pts[j+1]) {
				return p.Validation()
			}
		}
	}
	if area == 0 {
		return p.Validation()
	}
	return nil
}
