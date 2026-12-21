package voxbuild

import (
	"encoding/json"
	"math"
	"testing"
)

// boxOf fills the cubes of g from lo to hi (metres) with colour c.
func boxOf(g *Grid, lo, hi [3]float64, c int) {
	var a, b [3]int
	for k := range 3 {
		a[k] = int(math.Round((lo[k] - g.Lo[k]) / g.Voxel))
		b[k] = int(math.Round((hi[k] - g.Lo[k]) / g.Voxel))
	}
	for x := a[0]; x < b[0]; x++ {
		for y := a[1]; y < b[1]; y++ {
			for z := a[2]; z < b[2]; z++ {
				g.V[g.Index(x, y, z)] = uint8(c)
			}
		}
	}
}

func newGrid(t *testing.T, lo, hi [3]float64, voxel float64, pal *Palette) *Grid {
	t.Helper()
	g, err := NewGrid(lo, hi, voxel, pal)
	if err != nil {
		t.Fatal(err)
	}
	return g
}

const (
	wall = 1
	pink = 2
	lamp = 3
	holo = 4
)

func neonPalette(t *testing.T, n *Neon) *Palette {
	t.Helper()
	p := NewPalette()
	for _, c := range []struct {
		hex, material string
		neon          *Neon
	}{{"#2d3249", "voxel", nil}, {"#ff2bd6", "glow", n}, {"#fff0c8", "glow", nil},
		{"#3a7bff", "glow", &Neon{Strength: 1, Anim: &Anim{"scroll", 0.5, 0}, Holo: true}}} {
		if _, err := p.Add(c.hex, c.material, colourExtras{neon: c.neon}); err != nil {
			t.Fatal(err)
		}
	}
	return p
}

func pulsing() *Neon {
	return &Neon{Strength: 2.5, Spill: &Spill{2, 1}, Anim: &Anim{"pulse", 1, 0}}
}

// neonStreet is a floor and a wall at z 1, with a pink bar in front of it.
func neonStreet(t *testing.T, p *Palette) *Grid {
	g := newGrid(t, [3]float64{-4, 0, -4}, [3]float64{4, 4, 4}, 0.25, p)
	boxOf(g, [3]float64{-4, 0, -4}, [3]float64{4, 0.25, 4}, wall)
	boxOf(g, [3]float64{-4, 0.25, 1}, [3]float64{4, 4, 1.5}, wall)
	boxOf(g, [3]float64{-1, 1.5, 0.75}, [3]float64{1, 1.75, 1}, pink)
	return g
}

func air(g *Grid) []bool {
	out := make([]bool, len(g.V))
	for i, c := range g.V {
		out[i] = c == Air
	}
	return out
}

func TestNeonLightFallsOffAndWallsBlockIt(t *testing.T) {
	g := neonStreet(t, neonPalette(t, pulsing()))
	f := bake(g, air(g), nil)
	if f == nil {
		t.Fatal("nothing baked")
	}
	at := func(x, y, z float64) [3]int32 {
		var p [3]int
		for k, v := range [3]float64{x, y, z} {
			p[k] = int(math.Floor((v - g.Lo[k]) / g.Voxel))
		}
		l, _ := f.at(p)
		return l
	}
	near, far := at(0, 1.625, 0.625), at(0, 1.625, -0.875) // in front of the bar, and 1.5 m out
	if near[0] <= far[0] {
		t.Errorf("near %v is not brighter than far %v", near, far)
	}
	if near[0] <= near[1] {
		t.Errorf("pink light %v has no more red than green", near)
	}
	if l := at(0, 1.625, 1.625); l != [3]int32{} {
		t.Errorf("light %v behind the wall", l)
	}
	if l := at(0, 1.625, -3.875); l != [3]int32{} {
		t.Errorf("light %v past the radius", l)
	}
}

func TestNeonWithoutSpillBakesNothing(t *testing.T) {
	g := neonStreet(t, neonPalette(t, &Neon{Strength: 2}))
	if bake(g, air(g), nil) != nil {
		t.Error("neon without spill baked light")
	}
}

func TestNeonSpillCrossesLayers(t *testing.T) {
	p := neonPalette(t, pulsing())
	walls := newGrid(t, [3]float64{-4, 0, -4}, [3]float64{4, 4, 4}, 0.25, p)
	boxOf(walls, [3]float64{-4, 0.25, 1}, [3]float64{4, 4, 1.5}, wall)
	signs := newGrid(t, [3]float64{-4, 0, -4}, [3]float64{4, 4, 4}, 0.125, p)
	boxOf(signs, [3]float64{-1, 1.5, 0.875}, [3]float64{1, 1.625, 1}, pink)
	if bake(walls, air(walls), nil) != nil {
		t.Error("the wall layer has no neon cubes of its own")
	}
	f := bake(walls, air(walls), neonSources(signs))
	if f == nil {
		t.Fatal("the other layer's neon lights nothing")
	}
	for i := 0; i < len(f.levels); i += 3 {
		if f.levels[i] > 0 {
			return
		}
	}
	t.Error("the other layer's neon gives no red light")
}

// Photosensitivity: nothing flashes more than three times a second.
func TestNeonFlashesAtMostThreeTimesASecond(t *testing.T) {
	for _, kind := range []string{"blink", "flicker"} {
		if most := neonAnimSpeed[kind][1]; most > 3 {
			t.Errorf("%s goes up to %g a second", kind, most)
		}
	}
}

func TestNeonAnimationsShareRows(t *testing.T) {
	table := &animTable{}
	for i, c := range []struct {
		neon *Neon
		want int
	}{{&Neon{Strength: 1}, 0}, {pulsing(), 1}, {&Neon{Strength: 1, Anim: &Anim{"blink", 1, 0}}, 2}, {pulsing(), 1}} {
		if got, err := table.slot(c.neon); err != nil || got != c.want {
			t.Errorf("%d: slot %d, %v, want %d", i, got, err, c.want)
		}
	}
}

func TestNeonVerticesCarryStrengthSlotAndLight(t *testing.T) {
	chunks, err := meshGrid(neonStreet(t, neonPalette(t, pulsing())), 16, nil, nil, nil, true)
	if err != nil {
		t.Fatal(err)
	}
	neon, lit := 0, 0
	for _, c := range chunks {
		if c["glow"] != nil {
			t.Error("a glow mesh, but no cube has the lamp colour")
		}
		if m := c["neon"]; m != nil {
			for _, uv := range m.uv2 {
				neon++
				if uv != [2]float64{2.5, 1} {
					t.Fatalf("neon vertex carries %v, want strength 2.5 and animation 1", uv)
				}
			}
		}
		m := c["voxel"]
		if len(m.uv2) != len(m.pos) {
			t.Fatalf("%d of %d vertices have light", len(m.uv2), len(m.pos))
		}
		for q := 0; q < len(m.idx); q += 6 {
			lo, hi := m.pos[m.idx[q]], m.pos[m.idx[q]]
			any := false
			for _, i := range m.idx[q : q+6] {
				// Under 4096: exact after the app's 16-bit vertex compression.
				if uv := m.uv2[i]; uv[0] >= 4096 || uv[1] >= 4096 {
					t.Fatalf("light %v does not survive 16-bit attributes", uv)
				} else if uv != ([2]float64{}) {
					any = true
				}
				for k := range 3 {
					lo[k], hi[k] = min(lo[k], m.pos[i][k]), max(hi[k], m.pos[i][k])
				}
			}
			if !any {
				continue
			}
			lit++
			for k := range 3 {
				if hi[k]-lo[k] > lightCell+1e-6 {
					t.Fatalf("a lit quad spans %g m, more than one light cell", hi[k]-lo[k])
				}
			}
		}
	}
	if neon == 0 || lit == 0 {
		t.Errorf("%d neon vertices, %d lit quads", neon, lit)
	}
}

func TestPlainGlowHasNoLightChannel(t *testing.T) {
	g := newGrid(t, [3]float64{-4, 0, -4}, [3]float64{4, 4, 4}, 0.25, neonPalette(t, pulsing()))
	g.Pal.Neon = nil
	boxOf(g, [3]float64{-4, 0, -4}, [3]float64{4, 0.25, 4}, wall)
	boxOf(g, [3]float64{-1, 0.25, 0}, [3]float64{1, 0.5, 0.25}, lamp)
	chunks, err := meshGrid(g, 16, nil, nil, nil, true)
	if err != nil {
		t.Fatal(err)
	}
	for _, c := range chunks {
		for kind, m := range c {
			if len(m.uv2) > 0 {
				t.Errorf("%s has TEXCOORD_1", kind)
			}
		}
	}
}

func TestNeonMaterialsInTheFile(t *testing.T) {
	g := neonStreet(t, neonPalette(t, pulsing()))
	boxOf(g, [3]float64{-2, 0.25, -2}, [3]float64{-1.5, 2, -1.5}, holo)
	s := NewScene("neon test")
	s.layers = append(s.layers, &layer{name: "street", grid: g, chunk: 16})
	glb, err := s.GLB("test")
	if err != nil {
		t.Fatal(err)
	}
	var doc struct {
		Materials []struct {
			Name           string
			AlphaMode      string
			EmissiveFactor []float64
			Extensions     struct {
				WS *struct {
					Kind, Light string
					Anims       []Anim
				} `json:"WS_material"`
			}
		}
	}
	if err := json.Unmarshal(glbJSON(glb), &doc); err != nil {
		t.Fatal(err)
	}
	seen := 0
	for _, m := range doc.Materials {
		ws := m.Extensions.WS
		switch m.Name {
		case "voxel_voxel":
			seen++
			if ws == nil || ws.Kind != "voxel" || ws.Light != "TEXCOORD_1" {
				t.Errorf("voxel: %+v", ws)
			}
		case "voxel_neon":
			seen++
			if ws == nil || ws.Kind != "neon" || len(ws.Anims) != 2 || ws.Anims[0] != (Anim{"pulse", 1, 0}) ||
				ws.Anims[1] != (Anim{"scroll", 0.5, 0}) {
				t.Errorf("neon: %+v", ws)
			}
			if len(m.EmissiveFactor) == 0 {
				t.Error("older apps draw neon as glow: it needs an emissiveFactor")
			}
		case "voxel_holo":
			seen++
			if ws == nil || ws.Kind != "holo" || m.AlphaMode != "BLEND" {
				t.Errorf("holo: %+v, alpha %s", ws, m.AlphaMode)
			}
		}
	}
	if seen != 3 {
		t.Errorf("materials: %+v", doc.Materials)
	}
}
