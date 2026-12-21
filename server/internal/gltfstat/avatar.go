package gltfstat

import (
	"fmt"
	"io"
	"strings"

	"github.com/josephlee222/webspace/server/internal/contract"
)

// AvatarBudget is the phone budget for a shared avatar (v0.2 M9.3). It
// matches the app's (client/native/core avatar.hpp), so a file the app
// imported is never refused here, and a file refused here is never shown.
type AvatarBudget struct {
	Bytes        int64
	Triangles    int64
	Textures     int
	TextureSide  int
	Materials    int
	Bones        int
	SpringChains int
}

// DefaultAvatarBudget is the app's budget.
var DefaultAvatarBudget = AvatarBudget{
	Bytes: contract.MaxAvatarBytes, Triangles: 32000, Textures: 4, TextureSide: 2048,
	Materials: 8, Bones: 128, SpringChains: 32,
}

// Measure is one line of a budget: what was found against its limit. Keys
// are the app's: bytes, triangles, textures, texture_side, materials,
// bones, spring_chains.
type Measure struct {
	Key   string `json:"key"`
	Value int64  `json:"value"`
	Limit int64  `json:"limit"`
}

// Over reports whether the value is past the limit.
func (m Measure) Over() bool { return m.Value > m.Limit }

// AvatarStats is what an avatar file holds.
type AvatarStats struct {
	Format   string // "vrm1", "vrm0" or "gltf"
	Skinned  bool   // has a skin with joints
	Measures []Measure
	// ExtensionsRequired that the app cannot load.
	Unsupported []string
}

// Over lists the measures past their limit.
func (a *AvatarStats) Over() []Measure {
	var out []Measure
	for _, m := range a.Measures {
		if m.Over() {
			out = append(out, m)
		}
	}
	return out
}

// Problem is why the file cannot be a shared avatar, or "" when it can.
func (a *AvatarStats) Problem() string {
	switch {
	case !a.Skinned:
		return "the model has no skeleton"
	case len(a.Unsupported) > 0:
		return fmt.Sprintf("needs glTF extensions the app lacks: %v", a.Unsupported)
	}
	if over := a.Over(); len(over) > 0 {
		m := over[0]
		return fmt.Sprintf("%s is %d, limit %d", m.Key, m.Value, m.Limit)
	}
	return ""
}

// ReadAvatar measures an avatar GLB (a .vrm is a GLB) the way the app does:
// triangles per mesh (not per instance), images, the largest embedded
// image's side, materials, distinct skin joints and spring chains. Like
// Read it decodes only the JSON chunk and image headers.
func ReadAvatar(r io.ReaderAt, size int64, budget AvatarBudget) (*AvatarStats, error) {
	g, err := open(r, size)
	if err != nil {
		return nil, err
	}
	d := &g.doc
	if len(d.Nodes) > MaxNodes || len(d.Accessors) > MaxNodes {
		return nil, fmt.Errorf("lists too many nodes or accessors")
	}
	a := &AvatarStats{Format: "gltf"}
	springs := 0
	switch {
	case d.Extensions.VRM1 != nil:
		a.Format = "vrm1"
		if d.Extensions.Spring != nil {
			for _, s := range d.Extensions.Spring.Springs {
				if len(s.Joints) > 0 {
					springs++
				}
			}
		}
	case d.Extensions.VRM0 != nil:
		a.Format = "vrm0"
		for _, b := range d.Extensions.VRM0.Secondary.BoneGroups {
			if len(b.Bones) > 0 {
				springs++
			}
		}
	}
	for _, e := range d.ExtensionsRequired {
		// VRM's own extensions describe the rig, not the geometry: the app
		// reads them itself.
		if !Supported[e] && !strings.HasPrefix(e, "VRM") {
			a.Unsupported = append(a.Unsupported, e)
		}
	}
	var tris int64
	for _, m := range d.Meshes {
		for _, p := range m.Primitives {
			tris += primitiveTriangles(d, p.Mode, p.Indices, p.Attributes)
		}
	}
	joints := map[int]bool{}
	for _, s := range d.Skins {
		for _, j := range s.Joints {
			if j >= 0 {
				joints[j] = true
			}
		}
	}
	a.Skinned = len(joints) > 0
	a.Measures = []Measure{
		{"bytes", size, budget.Bytes},
		{"triangles", tris, budget.Triangles},
		{"textures", int64(len(d.Images)), int64(budget.Textures)},
		{"texture_side", int64(largestImageSide(d, r, g.binStart, g.binLen)), int64(budget.TextureSide)},
		{"materials", int64(len(d.Materials)), int64(budget.Materials)},
		{"bones", int64(len(joints)), int64(budget.Bones)},
		{"spring_chains", int64(springs), int64(budget.SpringChains)},
	}
	return a, nil
}

// largestImageSide is the longest side of the embedded images whose
// headers can be read.
func largestImageSide(d *doc, r io.ReaderAt, binStart, binLen int64) uint32 {
	var side uint32
	for _, img := range d.Images {
		if img.BufferView == nil || binStart < 0 || *img.BufferView < 0 || *img.BufferView >= len(d.BufferViews) {
			continue
		}
		v := d.BufferViews[*img.BufferView]
		if v.ByteOffset < 0 || v.ByteLength <= 0 || v.ByteOffset+v.ByteLength > binLen {
			continue
		}
		head := make([]byte, min(v.ByteLength, 64<<10))
		if _, err := r.ReadAt(head, binStart+v.ByteOffset); err != nil {
			continue
		}
		if w, h, _, ok := imageSize(head); ok {
			side = max(side, w, h)
		}
	}
	return side
}
