package voxbuild

import (
	"math"
	"math/rand/v2"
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

// A strip that is shaded evenly along its length is one quad, whichever way
// it runs.
func TestShadedStripsMergeAlongTheirLength(t *testing.T) {
	for _, alongZ := range []bool{false, true} {
		g := newGrid(t, [3]float64{}, [3]float64{8, 1, 8}, 0.25, meshPalette(t))
		boxOf(g, [3]float64{}, [3]float64{8, 0.25, 8}, stone)
		if alongZ {
			boxOf(g, [3]float64{4, 0.25, 0}, [3]float64{8, 0.5, 8}, dark)
		} else {
			boxOf(g, [3]float64{0, 0.25, 4}, [3]float64{8, 0.5, 8}, dark)
		}
		// The floor: its far part, the strip along the kerb (its two end
		// cubes apart: their outer corners are lighter) and four sides. The
		// kerb: its top, three outer sides, and the inner one in three.
		if n := triangleCount(meshOf(t, g, true)); n != 2*(4+4+4+3) {
			t.Errorf("a kerb along z=%v takes %d triangles", alongZ, n)
		}
	}
}

func TestShoresMergeAlongTheirLength(t *testing.T) {
	g := newGrid(t, [3]float64{}, [3]float64{8, 1, 8}, 0.25, meshPalette(t))
	boxOf(g, [3]float64{}, [3]float64{8, 0.25, 8}, stone)
	boxOf(g, [3]float64{0, 0, 2}, [3]float64{8, 0.25, 6}, water)
	n := 0
	for _, c := range meshOf(t, g, true) {
		n += c["water"].triangles()
	}
	if n > 2*(3+2) { // two shores and the open water between, and the ends
		t.Errorf("a canal takes %d triangles", n)
	}
}

// Merging never changes what is seen: every cube face has the corner colours
// and lights it has when it is meshed alone.
func TestMergingKeepsEveryFacesLook(t *testing.T) {
	rng := rand.New(rand.NewPCG(1, 2))
	for round := range 12 {
		g := newGrid(t, [3]float64{}, [3]float64{4, 2, 4}, 0.25, meshPalette(t))
		boxOf(g, [3]float64{}, [3]float64{4, 0.5, 4}, stone)
		for range 3 + round {
			var lo, hi [3]float64
			for k := range 3 {
				lo[k] = float64(rng.IntN(g.Shape[k])) * 0.25
				hi[k] = min(lo[k]+float64(1+rng.IntN(8))*0.25, float64(g.Shape[k])*0.25)
			}
			boxOf(g, lo, hi, 1+rng.IntN(3))
		}
		merged, alone := meshOf(t, g, true), map[faceAt][4][5]float64{}
		single, err := meshGrid(g, 0.25, nil, nil, nil, true)
		if err != nil {
			t.Fatal(err)
		}
		facesOf(t, single, alone)
		got := map[faceAt][4][5]float64{}
		facesOf(t, merged, got)
		if len(got) != len(alone) {
			t.Fatalf("round %d: %d faces merged, %d alone", round, len(got), len(alone))
		}
		for at, want := range alone {
			have, ok := got[at]
			if !ok {
				t.Fatalf("round %d: the face at %v is missing", round, at)
			}
			for q := range 4 {
				for k := range 5 {
					if math.Abs(have[q][k]-want[q][k]) > 2e-4 {
						t.Fatalf("round %d: corner %d of the face at %v is %v, alone %v", round, q, at, have[q], want[q])
					}
				}
			}
		}
		if triangleCount(merged) >= triangleCount(single) {
			t.Errorf("round %d: nothing merged", round)
		}
	}
}

// faceAt is one cube face: its low corner in cubes and its normal.
type faceAt struct{ cell, normal [3]int }

// facesOf cuts a mesh's quads into cube faces of 0.25 m and adds each one's
// four corners (colour, then TEXCOORD_1), read off the quad it is part of.
func facesOf(t *testing.T, m meshed, out map[faceAt][4][5]float64) {
	t.Helper()
	for _, c := range m {
		for _, mesh := range c {
			for i := 0; i < len(mesh.idx); i += 6 {
				ids := map[uint32]bool{}
				lo, hi := [3]float64{1e9, 1e9, 1e9}, [3]float64{-1e9, -1e9, -1e9}
				for _, id := range mesh.idx[i : i+6] {
					ids[id] = true
					for k := range 3 {
						lo[k], hi[k] = min(lo[k], mesh.pos[id][k]), max(hi[k], mesh.pos[id][k])
					}
				}
				n := mesh.nrm[mesh.idx[i]]
				var side [2]int
				at := faceAt{}
				j := 0
				for k := range 3 {
					at.normal[k] = int(n[k])
					at.cell[k] = int(math.Round(lo[k] / 0.25))
					if n[k] == 0 {
						side[j], j = k, j+1
					}
				}
				look := func(u, v float64) (sum [5]float64) {
					for id := range ids {
						w := 1.0
						for a, x := range [2]float64{u, v} {
							share := (x - lo[side[a]]) / (hi[side[a]] - lo[side[a]])
							if mesh.pos[id][side[a]] == lo[side[a]] {
								share = 1 - share
							}
							w *= share
						}
						for k := range 3 {
							sum[k] += w * mesh.col[id][k]
						}
						if len(mesh.uv2) > 0 {
							sum[3] += w * mesh.uv2[id][0]
							sum[4] += w * mesh.uv2[id][1]
						}
					}
					return sum
				}
				for u := lo[side[0]]; u < hi[side[0]]-0.01; u += 0.25 {
					for v := lo[side[1]]; v < hi[side[1]]-0.01; v += 0.25 {
						f := at
						f.cell[side[0]], f.cell[side[1]] = int(math.Round(u/0.25)), int(math.Round(v/0.25))
						if _, twice := out[f]; twice {
							t.Fatalf("two quads cover the face at %v", f)
						}
						out[f] = [4][5]float64{look(u, v), look(u+0.25, v), look(u+0.25, v+0.25), look(u, v+0.25)}
					}
				}
			}
		}
	}
}
