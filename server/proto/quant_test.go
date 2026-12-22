package protogo

import (
	"encoding/json"
	"math"
	"math/rand/v2"
	"os"
	"testing"
)

type vectors struct {
	Pos []struct {
		V, Lo, Hi float64
		Want      uint16
	}
	Rot []struct {
		Q    [4]float64
		Want uint32
	}
	Vel []struct {
		V    float64
		Want int16
	}
}

func loadVectors(t *testing.T) vectors {
	t.Helper()
	b, err := os.ReadFile("../../proto/testdata/quant_vectors.json")
	if err != nil {
		t.Fatal(err)
	}
	var v vectors
	if err := json.Unmarshal(b, &v); err != nil {
		t.Fatal(err)
	}
	if len(v.Pos) == 0 || len(v.Rot) == 0 || len(v.Vel) == 0 {
		t.Fatal("empty vectors")
	}
	return v
}

// The same file is checked by the C++ tests (proto/cpp/tests/test_quant.cpp).
func TestQuantVectors(t *testing.T) {
	v := loadVectors(t)
	for _, c := range v.Pos {
		if got := QuantizeAxis(c.V, c.Lo, c.Hi); got != c.Want {
			t.Errorf("pos %v in [%v,%v]: %d, want %d", c.V, c.Lo, c.Hi, got, c.Want)
		}
	}
	for _, c := range v.Rot {
		if got := QuantizeRot(c.Q); got != c.Want {
			t.Errorf("rot %v: %#x, want %#x", c.Q, got, c.Want)
		}
	}
	for _, c := range v.Vel {
		if got := QuantizeVel(c.V); got != c.Want {
			t.Errorf("vel %v: %d, want %d", c.V, got, c.Want)
		}
	}
}

func TestPositionErrorIsHalfAStep(t *testing.T) {
	b := Bounds{Min: [3]float64{-50, -10, -50}, Max: [3]float64{50, 40, 50}}
	step := b.Step()
	if step[0] > 0.0016 {
		t.Errorf("a 100 m room should have ~1.5 mm steps, got %v", step[0])
	}
	r := rand.New(rand.NewPCG(1, 2))
	for range 10000 {
		p := [3]float64{r.Float64()*100 - 50, r.Float64()*50 - 10, r.Float64()*100 - 50}
		got := DequantizePos(QuantizePos(p, b), b)
		for i := range 3 {
			if math.Abs(got[i]-p[i]) > step[i]/2+1e-12 {
				t.Fatalf("%v -> %v: axis %d off by %v", p, got, i, got[i]-p[i])
			}
		}
	}
}

func TestRotationRoundTrip(t *testing.T) {
	r := rand.New(rand.NewPCG(3, 4))
	worst := 0.0
	for range 10000 {
		q := [4]float64{r.NormFloat64(), r.NormFloat64(), r.NormFloat64(), r.NormFloat64()}
		n := math.Sqrt(q[0]*q[0] + q[1]*q[1] + q[2]*q[2] + q[3]*q[3])
		for i := range q {
			q[i] /= n
		}
		got := DequantizeRot(QuantizeRot(q))
		dot := math.Abs(q[0]*got[0] + q[1]*got[1] + q[2]*got[2] + q[3]*got[3])
		angle := 2 * math.Acos(math.Min(1, dot)) * 180 / math.Pi
		worst = math.Max(worst, angle)
	}
	// 10 bits over [-0.707, 0.707] is about 0.08 degrees per step.
	if worst > 0.25 {
		t.Errorf("worst rotation error %.3f degrees", worst)
	}
	if id := DequantizeRot(QuantizeRot([4]float64{0, 0, 0, 0})); id != [4]float64{0, 0, 0, 1} {
		t.Errorf("zero quaternion should become identity, got %v", id)
	}
}

func TestVelocityClamps(t *testing.T) {
	if QuantizeVel(1e9) != math.MaxInt16 || QuantizeVel(-1e9) != math.MinInt16 || QuantizeVel(math.NaN()) != 0 {
		t.Error("velocity not clamped")
	}
	if DequantizeVel(QuantizeVel(3.21)) != 3.21 {
		t.Error("cm/s round trip")
	}
}
