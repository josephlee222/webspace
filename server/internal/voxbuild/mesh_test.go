package voxbuild

import (
	"math"
	"testing"

	"github.com/josephlee222/webspace/server/internal/pyjson"
)

const (
	stone = 1
	dark  = 2
	water = 3
)

func meshPalette(t *testing.T) *Palette {
	t.Helper()
	p := NewPalette()
	for _, c := range [][2]string{{"#c0c0c0", "voxel"}, {"#404040", "voxel"}, {"#3a7bd5", "water"}} {
		if _, err := p.Add(c[0], c[1], colourExtras{}); err != nil {
			t.Fatal(err)
		}
	}
	return p
}

func meshOf(t *testing.T, g *Grid, hideBottom bool) meshed {
	t.Helper()
	m, err := meshGrid(g, 16, nil, nil, nil, hideBottom)
	if err != nil {
		t.Fatal(err)
	}
	return m
}

func triangleCount(m meshed) int {
	n := 0
	for _, c := range m {
		for _, v := range c {
			n += v.triangles()
		}
	}
	return n
}

func TestEqualFacesMerge(t *testing.T) {
	g := newGrid(t, [3]float64{}, [3]float64{4, 4, 4}, 0.25, meshPalette(t))
	boxOf(g, [3]float64{1, 1, 1}, [3]float64{3, 3, 3}, stone)
	if n := triangleCount(meshOf(t, g, false)); n != 12 {
		t.Errorf("a big cube has %d triangles, want 6 quads", n)
	}
	boxOf(g, [3]float64{1, 1, 1}, [3]float64{2, 3, 3}, dark)
	if n := triangleCount(meshOf(t, g, false)); n != 20 {
		t.Errorf("two colours have %d triangles, want 10 quads", n)
	}
	floor := newGrid(t, [3]float64{}, [3]float64{4, 4, 4}, 0.25, meshPalette(t))
	boxOf(floor, [3]float64{}, [3]float64{1, 1, 1}, stone)
	if n := triangleCount(meshOf(t, floor, true)); n != 10 {
		t.Errorf("%d triangles, want none under the ground layer", n)
	}
}

// Every triangle winds counter-clockwise seen from outside, and a solid is
// closed: as much face area looks each way as the other.
func TestSolidsAreClosedAndFaceOutwards(t *testing.T) {
	g := newGrid(t, [3]float64{}, [3]float64{4, 4, 4}, 0.25, meshPalette(t))
	boxOf(g, [3]float64{1, 1, 1}, [3]float64{3, 2, 3}, stone)
	boxOf(g, [3]float64{1.5, 2, 1.5}, [3]float64{2.5, 3, 2.5}, dark)
	area := map[[3]float64]float64{}
	for _, c := range meshOf(t, g, false) {
		for _, m := range c {
			for i := 0; i < len(m.idx); i += 3 {
				a, b, d := m.pos[m.idx[i]], m.pos[m.idx[i+1]], m.pos[m.idx[i+2]]
				var u, v [3]float64
				for k := range 3 {
					u[k], v[k] = b[k]-a[k], d[k]-a[k]
				}
				n := m.nrm[m.idx[i]]
				dot := (u[1]*v[2]-u[2]*v[1])*n[0] + (u[2]*v[0]-u[0]*v[2])*n[1] + (u[0]*v[1]-u[1]*v[0])*n[2]
				if dot <= 0 {
					t.Fatalf("triangle %d faces inwards", i/3)
				}
				area[n] += dot / 2
			}
		}
	}
	for k := range 3 {
		var up, down [3]float64
		up[k], down[k] = 1, -1
		if area[up] == 0 || math.Abs(area[up]-area[down]) > 1e-6 {
			t.Errorf("axis %d: %g one way, %g the other", k, area[up], area[down])
		}
	}
}

func TestInnerCornersAreShaded(t *testing.T) {
	g := newGrid(t, [3]float64{}, [3]float64{4, 4, 4}, 0.25, meshPalette(t))
	boxOf(g, [3]float64{}, [3]float64{4, 0.25, 4}, stone)
	boxOf(g, [3]float64{2, 0.25, 0}, [3]float64{2.25, 1, 4}, stone)
	base, m := g.Pal.Linear(stone)[0], meshOf(t, g, true)[chunkKey{}]["voxel"]
	bright, shaded := false, false
	for i, p := range m.pos {
		if m.nrm[i] == ([3]float64{0, 1, 0}) && p[1] == 0.25 {
			share := m.col[i][0] / base
			bright = bright || math.Abs(share-1) < 0.01
			shaded = shaded || share < 0.9
		}
	}
	if !bright || !shaded {
		t.Errorf("the floor by the wall: bright %v, shaded %v", bright, shaded)
	}
}

func TestWaterShowsItsBedButNotItself(t *testing.T) {
	g := newGrid(t, [3]float64{}, [3]float64{4, 4, 4}, 0.25, meshPalette(t))
	boxOf(g, [3]float64{}, [3]float64{2, 0.25, 2}, stone)
	boxOf(g, [3]float64{0, 0.25, 0}, [3]float64{2, 0.75, 2}, water)
	c := meshOf(t, g, true)[chunkKey{}]
	if n := c["water"].triangles(); n != 10 {
		t.Errorf("a box of water has %d triangles, want 5 quads and none inside", n)
	}
	for _, n := range c["voxel"].nrm {
		if n == ([3]float64{0, 1, 0}) {
			return
		}
	}
	t.Error("the bed under the water is not drawn")
}

func TestGlowClustersBecomeOneLightEach(t *testing.T) {
	p := NewPalette()
	settings := pyjson.NewObject("range", pyjson.Float(5), "night_only", true)
	if _, err := p.Add("#ffe0a0", "glow", colourExtras{light: settings}); err != nil {
		t.Fatal(err)
	}
	g := newGrid(t, [3]float64{}, [3]float64{16, 4, 16}, 0.25, p)
	boxOf(g, [3]float64{1, 3, 1}, [3]float64{1.5, 3.25, 1.5}, 1) // 4 cubes: one lamp head
	boxOf(g, [3]float64{9, 3, 9}, [3]float64{9.25, 3.25, 9.25}, 1)
	lights, err := glowLights(g, "world")
	if err != nil || len(lights) != 2 {
		t.Fatalf("%d lights, %v, want 2", len(lights), err)
	}
	lt := lights[0]
	if num(lt.Position[0]) != 1.25 || num(lt.Position[1]) != 3.125 || num(lt.Range) != 5 || !lt.NightOnly {
		t.Errorf("light %+v", lt)
	}
}
