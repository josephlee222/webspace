package nav

import (
	"errors"
	"testing"

	"github.com/josephlee222/webspace/server/internal/contract"
)

// An L-shaped corridor: 0 -- 1 -- 2 along x, then 2 -- 3 along z, and a
// point 4 off on its own.
func corridor(t *testing.T) *Graph {
	t.Helper()
	g, err := New([]Vec{{0, 0, 0}, {5, 0, 0}, {10, 0, 0}, {10, 0, 10}, {50, 0, 50}},
		[][2]int{{0, 1}, {1, 2}, {2, 3}})
	if err != nil {
		t.Fatal(err)
	}
	return g
}

func TestRouteFollowsLinksAndPulls(t *testing.T) {
	g := corridor(t)
	r, err := g.Route(Vec{0.1, 0, 0}, Vec{10, 0, 9.9})
	if err != nil {
		t.Fatal(err)
	}
	// 0 -> 1 -> 2 is a straight run, but only linked hop by hop: the
	// corner (2) stays, the ends snap.
	want := []Vec{{0.1, 0, 0}, {5, 0, 0}, {10, 0, 0}, {10, 0, 9.9}}
	if len(r) != len(want) {
		t.Fatalf("route %v, want %v", r, want)
	}
	for i := range want {
		if r[i] != want[i] {
			t.Fatalf("route %v, want %v", r, want)
		}
	}
	// A direct link lets the route skip the middle point.
	g2, _ := New([]Vec{{0, 0, 0}, {5, 0, 0}, {10, 0, 0}}, [][2]int{{0, 1}, {1, 2}, {0, 2}})
	if r, _ := g2.Route(Vec{0, 0, 0}, Vec{10, 0, 0}); len(r) != 2 {
		t.Fatalf("pulled route %v, want two points", r)
	}
}

func TestRouteWithoutGraphIsStraight(t *testing.T) {
	var g *Graph
	r, err := g.Route(Vec{1, 0, 1}, Vec{4, 0, 5})
	if err != nil || len(r) != 2 || r[1] != (Vec{4, 0, 5}) {
		t.Fatalf("got %v %v", r, err)
	}
}

func TestNoWayAndLimits(t *testing.T) {
	g := corridor(t)
	if _, err := g.Route(Vec{0, 0, 0}, Vec{50, 0, 50}); !errors.Is(err, ErrNoWay) {
		t.Fatalf("got %v, want ErrNoWay", err)
	}
	if _, err := New([]Vec{{0, 0, 0}}, [][2]int{{0, 0}}); err == nil {
		t.Fatal("a link to itself is refused")
	}
	if _, err := New([]Vec{{0, 0, 0}}, [][2]int{{0, 3}}); err == nil {
		t.Fatal("a link past the points is refused")
	}
	if _, err := New(make([]Vec, contract.MaxNavPoints+1), nil); err == nil {
		t.Fatal("too many points")
	}
	// A long chain is cut at MaxRoute points.
	pts := make([]Vec, 200)
	var links [][2]int
	for i := range pts {
		pts[i] = Vec{float64(i), 0, float64(i % 2)}
		if i > 0 {
			links = append(links, [2]int{i - 1, i})
		}
	}
	long, _ := New(pts, links)
	r, err := long.Route(pts[0], pts[199])
	if err != nil || len(r) != MaxRoute {
		t.Fatalf("got %d points %v", len(r), err)
	}
}

func TestNearestPrefersTheSameFloor(t *testing.T) {
	g, _ := New([]Vec{{0, 0, 0}, {0, 3, 1.5}}, nil)
	if n := g.Nearest(Vec{0, 2.2, 2}); n != 1 {
		t.Fatalf("nearest %d", n)
	}
	if n := g.Nearest(Vec{0, 0.2, 1.4}); n != 0 {
		t.Fatalf("nearest %d: a floor above loses to the one you stand on", n)
	}
}

func BenchmarkRoute1024(b *testing.B) {
	pts := make([]Vec, 0, 1024)
	var links [][2]int
	for z := 0; z < 32; z++ {
		for x := 0; x < 32; x++ {
			pts = append(pts, Vec{float64(x) * 2, 0, float64(z) * 2})
			i := len(pts) - 1
			if x > 0 {
				links = append(links, [2]int{i - 1, i})
			}
			if z > 0 {
				links = append(links, [2]int{i - 32, i})
			}
		}
	}
	g, _ := New(pts, links)
	b.ResetTimer()
	for range b.N {
		if _, err := g.Route(Vec{0, 0, 0}, Vec{62, 0, 62}); err != nil {
			b.Fatal(err)
		}
	}
}

func TestPartsNameLinkedGroups(t *testing.T) {
	g, err := New([]Vec{{0, 0, 0}, {1, 0, 0}, {5, 0, 0}, {6, 0, 0}, {9, 0, 0}}, [][2]int{{0, 1}, {2, 3}})
	if err != nil {
		t.Fatal(err)
	}
	if g.Part(0) != g.Part(1) || g.Part(2) != g.Part(3) || g.Part(0) == g.Part(2) || g.Part(4) == g.Part(3) {
		t.Fatalf("parts %d %d %d %d %d", g.Part(0), g.Part(1), g.Part(2), g.Part(3), g.Part(4))
	}
}
