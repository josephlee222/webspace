// Command quantvectors writes proto/testdata/quant_vectors.json: inputs and
// the Go quantiser's outputs. The Go and C++ tests both check them, so the
// two quantisers cannot drift apart. Run after changing quant.go:
//
//	go run ./proto/cmd/quantvectors > ../proto/testdata/quant_vectors.json
package main

import (
	"encoding/json"
	"math"
	"os"

	protogo "github.com/josephlee222/webspace/server/proto"
)

type posCase struct {
	V    float64 `json:"v"`
	Lo   float64 `json:"lo"`
	Hi   float64 `json:"hi"`
	Want uint16  `json:"want"`
}

type rotCase struct {
	Q    [4]float64 `json:"q"`
	Want uint32     `json:"want"`
}

type velCase struct {
	V    float64 `json:"v"`
	Want int16   `json:"want"`
}

func main() {
	var out struct {
		Pos []posCase `json:"pos"`
		Rot []rotCase `json:"rot"`
		Vel []velCase `json:"vel"`
	}
	for _, c := range []posCase{
		{V: 0, Lo: -50, Hi: 50}, {V: -50, Lo: -50, Hi: 50}, {V: 50, Lo: -50, Hi: 50},
		{V: 12.345, Lo: -50, Hi: 50}, {V: -0.0007, Lo: -50, Hi: 50}, {V: 99, Lo: -50, Hi: 50},
		{V: -99, Lo: -50, Hi: 50}, {V: 3.3, Lo: 0, Hi: 10}, {V: 1, Lo: 2, Hi: 2},
		{V: 1000.25, Lo: -2000, Hi: 2000}, {V: 7.77777, Lo: -8, Hi: 8},
	} {
		c.Want = protogo.QuantizeAxis(c.V, c.Lo, c.Hi)
		out.Pos = append(out.Pos, c)
	}
	h := math.Sqrt(0.5)
	for _, q := range [][4]float64{
		{0, 0, 0, 1}, {0, 0, 0, -1}, {1, 0, 0, 0}, {0, h, 0, h}, {0, -h, 0, h},
		{0.1, 0.2, 0.3, 0.927}, {-0.5, 0.5, -0.5, 0.5}, {0.3, -0.7, 0.2, -0.6},
		{0, 0.3826834, 0, 0.9238795}, {2, 0, 0, 0}, {0, 0, 0, 0},
	} {
		out.Rot = append(out.Rot, rotCase{Q: q, Want: protogo.QuantizeRot(q)})
	}
	for _, v := range []float64{0, 1.234, -1.235, 4.5, 400, -400, 0.005, -0.005} {
		out.Vel = append(out.Vel, velCase{V: v, Want: protogo.QuantizeVel(v)})
	}
	enc := json.NewEncoder(os.Stdout)
	enc.SetIndent("", "  ")
	if err := enc.Encode(out); err != nil {
		os.Exit(1)
	}
}
