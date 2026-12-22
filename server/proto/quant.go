package protogo

import (
	"math"

	"github.com/josephlee222/webspace/server/proto/wsproto"
)

// Quantisation shared with the C++ client (proto/cpp/include/webspace/proto/
// quant.hpp). Both sides compute in float64 and round half away from zero, so
// they produce the same integers; proto/testdata/quant_vectors.json pins that.

// QuantMax is the largest 16-bit position step.
const QuantMax = 65535

// QuantizeAxis maps v in [lo, hi] to 0..65535 (clamped). A flat axis
// (hi <= lo) quantises to 0.
func QuantizeAxis(v, lo, hi float64) uint16 {
	if !(hi > lo) || math.IsNaN(v) {
		return 0
	}
	t := (v - lo) / (hi - lo)
	t = math.Max(0, math.Min(1, t))
	return uint16(math.Round(t * QuantMax))
}

// DequantizeAxis is the inverse of QuantizeAxis.
func DequantizeAxis(q uint16, lo, hi float64) float64 {
	if !(hi > lo) {
		return lo
	}
	return lo + float64(q)/QuantMax*(hi-lo)
}

// Bounds is a room's box in metres.
type Bounds struct{ Min, Max [3]float64 }

// QuantizePos quantises a position inside b.
func QuantizePos(p [3]float64, b Bounds) [3]uint16 {
	return [3]uint16{
		QuantizeAxis(p[0], b.Min[0], b.Max[0]),
		QuantizeAxis(p[1], b.Min[1], b.Max[1]),
		QuantizeAxis(p[2], b.Min[2], b.Max[2]),
	}
}

// DequantizePos is the inverse of QuantizePos.
func DequantizePos(q [3]uint16, b Bounds) [3]float64 {
	return [3]float64{
		DequantizeAxis(q[0], b.Min[0], b.Max[0]),
		DequantizeAxis(q[1], b.Min[1], b.Max[1]),
		DequantizeAxis(q[2], b.Min[2], b.Max[2]),
	}
}

// Step is the size of one position step on each axis, in metres.
func (b Bounds) Step() [3]float64 {
	return [3]float64{(b.Max[0] - b.Min[0]) / QuantMax, (b.Max[1] - b.Min[1]) / QuantMax, (b.Max[2] - b.Min[2]) / QuantMax}
}

// QuantizeVel converts metres per second to centimetres per second, clamped
// to the int16 range.
func QuantizeVel(v float64) int16 {
	if math.IsNaN(v) {
		return 0
	}
	c := math.Round(v * 100)
	return int16(math.Max(math.MinInt16, math.Min(math.MaxInt16, c)))
}

// DequantizeVel is the inverse of QuantizeVel.
func DequantizeVel(q int16) float64 { return float64(q) / 100 }

const (
	rotBits = 10
	rotMask = 1<<rotBits - 1 // 1023
	// Values use 0..1022 so that 0 lands exactly on 511 (identity and pure
	// yaw rotations come back exact).
	rotSteps = rotMask - 1
)

// QuantizeRot packs a quaternion (x, y, z, w) as smallest-three: the index of
// the largest component in the top 2 bits, then the other three in index
// order, each in [-1/sqrt2, 1/sqrt2] as 10 bits (0..1022). q and -q are the same rotation, so the
// largest component is made positive and not sent.
func QuantizeRot(q [4]float64) uint32 {
	n := math.Sqrt(q[0]*q[0] + q[1]*q[1] + q[2]*q[2] + q[3]*q[3])
	if !(n > 0) || math.IsNaN(n) || math.IsInf(n, 0) {
		q, n = [4]float64{0, 0, 0, 1}, 1
	}
	largest := 0
	for i := 1; i < 4; i++ {
		if math.Abs(q[i]) > math.Abs(q[largest]) {
			largest = i
		}
	}
	sign := 1.0
	if q[largest] < 0 {
		sign = -1
	}
	out := uint32(largest) << 30
	shift := 20
	for i := 0; i < 4; i++ {
		if i == largest {
			continue
		}
		c := sign * q[i] / n * math.Sqrt2 // now in [-1, 1]
		c = math.Max(-1, math.Min(1, c))
		out |= uint32(math.Round((c+1)/2*rotSteps)) << shift
		shift -= rotBits
	}
	return out
}

// DequantizeRot is the inverse of QuantizeRot; the result is normalised.
func DequantizeRot(v uint32) [4]float64 {
	largest := int(v >> 30)
	var q [4]float64
	sum := 0.0
	shift := 20
	for i := 0; i < 4; i++ {
		if i == largest {
			continue
		}
		c := (float64((v>>shift)&rotMask)/rotSteps*2 - 1) / math.Sqrt2
		q[i] = c
		sum += c * c
		shift -= rotBits
	}
	q[largest] = math.Sqrt(math.Max(0, 1-sum))
	n := math.Sqrt(q[0]*q[0] + q[1]*q[1] + q[2]*q[2] + q[3]*q[3])
	for i := range q {
		q[i] /= n
	}
	return q
}

// BoundsOf reads a wire Aabb.
func BoundsOf(a *wsproto.Aabb) Bounds {
	var mn, mx wsproto.Vec3
	a.Min(&mn)
	a.Max(&mx)
	return Bounds{
		Min: [3]float64{float64(mn.X()), float64(mn.Y()), float64(mn.Z())},
		Max: [3]float64{float64(mx.X()), float64(mx.Y()), float64(mx.Z())},
	}
}
