package voxbuild

import (
	"bytes"
	"math"
	"testing"

	"github.com/josephlee222/webspace/server/internal/pyjson"
)

// navRoom is a 20 x 20 m floor with a wall across the middle and a 2 m door
// at its east end, a table (an island on top), a 0.25 m step up to a stage
// and a roof over the stage's back.
func navRoom() *Scene {
	s := NewScene("t")
	s.colBox("floor", floats(0, -0.25, 0), floats(20, 0.5, 20), pyjson.Float(0))
	s.colBox("wall", floats(-1.5, 1.5, 0), floats(17, 3, 0.4), pyjson.Float(0)) // x -10..7; the door is x 7..10
	s.colBox("table", floats(-5, 0.4, 5), floats(2, 0.8, 1.5), pyjson.Float(0))
	s.colBox("stage", floats(5, 0.125, 6), floats(6, 0.25, 4), pyjson.Float(0))
	s.colBox("roof", floats(5, 3.5, 7), floats(6, 0.2, 2), pyjson.Float(0))
	return s
}

func navOf(t *testing.T, s *Scene, starts ...[3]float64) (pts [][3]float64, links [][2]int) {
	t.Helper()
	g, err := s.navGenerate(starts)
	if err != nil {
		t.Fatal(err)
	}
	for _, p := range g.Points {
		pts = append(pts, [3]float64{num(p[0]), num(p[1]), num(p[2])})
	}
	for _, l := range g.Links {
		links = append(links, [2]int{int(num(l[0])), int(num(l[1]))})
	}
	return pts, links
}

func dist(a, b [3]float64) float64 {
	return math.Sqrt((a[0]-b[0])*(a[0]-b[0]) + (a[1]-b[1])*(a[1]-b[1]) + (a[2]-b[2])*(a[2]-b[2]))
}

func nearest(pts [][3]float64, p [3]float64) int {
	best := 0
	for i := range pts {
		if dist(pts[i], p) < dist(pts[best], p) {
			best = i
		}
	}
	return best
}

// way is the shortest route from a to b over the links (Bellman-Ford; the
// server runs A*), or nil.
func way(pts [][3]float64, links [][2]int, a, b int) []int {
	far, came := make([]float64, len(pts)), make([]int, len(pts))
	for i := range far {
		far[i], came[i] = math.Inf(1), -1
	}
	far[a] = 0
	for changed := true; changed; {
		changed = false
		for _, l := range links {
			for _, e := range [2][2]int{l, {l[1], l[0]}} {
				if d := far[e[0]] + dist(pts[e[0]], pts[e[1]]); d < far[e[1]]-1e-9 {
					far[e[1]], came[e[1]], changed = d, e[0], true
				}
			}
		}
	}
	if math.IsInf(far[b], 1) {
		return nil
	}
	path := []int{b}
	for came[path[0]] >= 0 {
		path = append([]int{came[path[0]]}, path...)
	}
	return path
}

func TestNavPointsStandOnReachableFloor(t *testing.T) {
	pts, _ := navOf(t, navRoom(), [3]float64{0, 0, 8})
	stage := false
	for _, p := range pts {
		switch y := math.Round(p[1]*100) / 100; y {
		case 0:
		case 0.25:
			stage = true
		default:
			t.Errorf("%v is on neither the floor nor the stage", p)
		}
		if p[0] < 7.3 && p[2] > -0.5 && p[2] < 0.5 {
			t.Errorf("%v is inside the wall", p)
		}
		if p[0] > -6.3 && p[0] < -3.7 && p[2] > 4 && p[2] < 6 {
			t.Errorf("%v is under or on the table", p)
		}
	}
	if !stage {
		t.Error("no point on the stage, one step up")
	}
}

func TestNavGoesThroughTheDoor(t *testing.T) {
	pts, links := navOf(t, navRoom(), [3]float64{0, 0, 8})
	path := way(pts, links, nearest(pts, [3]float64{-6, 0, -6}), nearest(pts, [3]float64{-6, 0, 6}))
	if path == nil {
		t.Fatal("no way from one side of the wall to the other")
	}
	crossed := false
	for i := 1; i < len(path); i++ {
		a, b := pts[path[i-1]], pts[path[i]]
		if (a[2] < 0) != (b[2] < 0) { // this link crosses the wall's line
			crossed = true
			if x := a[0] + (b[0]-a[0])*(-a[2]/(b[2]-a[2])); x <= 7.2 {
				t.Errorf("the way crosses the wall's line at x %.2f, not at the door", x)
			}
		}
	}
	if !crossed {
		t.Error("the way never crosses the wall's line")
	}
}

func TestNavLinksNeverCrossObstacles(t *testing.T) {
	pts, links := navOf(t, navRoom(), [3]float64{0, 0, 8})
	for _, l := range links {
		a, b := pts[l[0]], pts[l[1]]
		for _, f := range []float64{0.25, 0.5, 0.75} {
			x, z := a[0]+(b[0]-a[0])*f, a[2]+(b[2]-a[2])*f
			if x > -6 && x < -4 && z > 4.25 && z < 5.75 {
				t.Errorf("link %v crosses the table", l)
			}
		}
	}
}

func TestNavFileIsAGoodGraph(t *testing.T) {
	s := navRoom()
	a, err1 := s.navGenerate([][3]float64{{0, 0, 8}})
	b, err2 := s.navGenerate([][3]float64{{0, 0, 8}})
	if err1 != nil || err2 != nil || !bytes.Equal(a.Text(), b.Text()) {
		t.Fatalf("the same colliders gave other bytes (%v, %v)", err1, err2)
	}
	v, err := pyjson.Parse(a.Text())
	if err != nil {
		t.Fatal(err)
	}
	if bad := checkNav(v, "nav"); len(bad) > 0 {
		t.Error(bad)
	}
}

func TestNavWithoutStartsKeepsEveryIsland(t *testing.T) {
	pts, _ := navOf(t, navRoom())
	for _, p := range pts {
		if math.Abs(p[1]-0.8) < 0.01 {
			return
		}
	}
	t.Error("the table top is an island and has no points")
}

func TestNavTurnedAndRoundCollidersBlock(t *testing.T) {
	s := NewScene("t")
	s.colBox("floor", floats(0, -0.25, 0), floats(12, 0.5, 12), pyjson.Float(0))
	s.colBox("crate", floats(0, 0.5, 0), floats(2, 1, 2), pyjson.Float(45))
	s.colCyl("tree", floats(3, 0, 3), pyjson.Float(0.5), pyjson.Float(3))
	pts, _ := navOf(t, s, [3]float64{-5, 0, -5})
	if len(pts) == 0 {
		t.Fatal("no points")
	}
	for _, p := range pts {
		if math.Abs(p[0])+math.Abs(p[2]) <= 1.4 {
			t.Errorf("%v is inside the turned crate", p)
		}
		if math.Hypot(p[0]-3, p[2]-3) <= 0.5 {
			t.Errorf("%v is inside the tree", p)
		}
	}
}
