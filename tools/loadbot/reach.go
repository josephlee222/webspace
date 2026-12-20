package main

import (
	"encoding/json"
	"fmt"
	"io"
	"math"
	"net/http"
	"time"
)

// defaultCanvasRange is the server's logic.DefaultCanvasRange: how near
// (metres from its box) a builder must be when a canvas gives no range.
const defaultCanvasRange = 4.0

// canvasBox is where a canvas stands, from the space's logic.json: a bot
// builds only on canvases within reach, as the room requires (a build
// from too far away is refused, and refusals count as strikes).
type canvasBox struct {
	lo, hi [3]float64
	reach  float64
}

// within reports whether pos is within the canvas's reach.
func (b canvasBox) within(pos [3]float64) bool {
	d2 := 0.0
	for i := range 3 {
		v := math.Max(b.lo[i]-pos[i], math.Max(0, pos[i]-b.hi[i]))
		d2 += v * v
	}
	return d2 <= b.reach*b.reach
}

// canvasBoxes reads the canvases of a logic.json (0.4.0 "canvases"):
// position, size, voxel, yaw and range, as the server places them
// (logic.Canvas.Box).
func canvasBoxes(raw []byte) (map[string]canvasBox, error) {
	var doc struct {
		Canvases map[string]struct {
			At    [3]float64 `json:"at"`
			Size  [3]int     `json:"size"`
			Voxel float64    `json:"voxel"`
			Yaw   float64    `json:"yaw"`
			Range float64    `json:"range"`
		} `json:"canvases"`
	}
	if err := json.Unmarshal(raw, &doc); err != nil {
		return nil, err
	}
	out := map[string]canvasBox{}
	for name, c := range doc.Canvases {
		w, h, d := float64(c.Size[0])*c.Voxel, float64(c.Size[1])*c.Voxel, float64(c.Size[2])*c.Voxel
		rad := c.Yaw * math.Pi / 180
		cos, sin := math.Round(math.Cos(rad)), math.Round(math.Sin(rad))
		b := canvasBox{lo: c.At, hi: c.At, reach: c.Range}
		if b.reach <= 0 {
			b.reach = defaultCanvasRange
		}
		for _, p := range [][2]float64{{0, 0}, {w, 0}, {0, d}, {w, d}} {
			// Godot's turn about +Y: (x, z) -> (x cos + z sin, -x sin + z cos).
			x, z := c.At[0]+p[0]*cos+p[1]*sin, c.At[2]-p[0]*sin+p[1]*cos
			b.lo[0], b.hi[0] = math.Min(b.lo[0], x), math.Max(b.hi[0], x)
			b.lo[2], b.hi[2] = math.Min(b.lo[2], z), math.Max(b.hi[2], z)
		}
		b.hi[1] = c.At[1] + h
		out[name] = b
	}
	return out, nil
}

// fetchCanvasBoxes reads the space's logic.json from spaceURL ("" boxes
// when the space has none): with no boxes, bots build wherever the room
// lets them, as before.
func fetchCanvasBoxes(spaceURL string) (map[string]canvasBox, error) {
	client := &http.Client{Timeout: 20 * time.Second}
	resp, err := client.Get(spaceURL + "/logic.json")
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusNotFound {
		return nil, nil
	}
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("logic.json: %s", resp.Status)
	}
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if err != nil {
		return nil, err
	}
	return canvasBoxes(raw)
}
