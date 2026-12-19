// Package gltfstat measures a GLB scene for content budgets: triangles, draw
// calls, texture memory and required extensions.
//
// It reads only the GLB's JSON chunk and the few bytes of each embedded
// image header that hold its size, so a 500 MB scene is measured without
// loading its geometry. All reads are bounds-checked: input is untrusted.
package gltfstat

import (
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"

	"github.com/josephlee222/webspace/server/internal/portalstyle"
)

// Limits for what this package will read.
const (
	// MaxJSONBytes caps the GLB JSON chunk (the spec's node cap of 100k
	// keeps real scenes far below this).
	MaxJSONBytes = 64 << 20
	// MaxNodes is the spec's node cap.
	MaxNodes = 100_000
	// maxDepth bounds node-hierarchy recursion against cyclic or deep trees.
	maxDepth = 256
)

// Supported lists the glTF extensions the client can load. A scene that
// requires any other extension is rejected.
var Supported = map[string]bool{
	"KHR_texture_basisu":              true,
	"KHR_mesh_quantization":           true,
	"EXT_meshopt_compression":         true,
	"KHR_texture_transform":           true,
	"KHR_materials_emissive_strength": true,
	"KHR_materials_unlit":             true,
	"KHR_lights_punctual":             true,
	"KHR_audio_emitter":               true,
	"OMI_physics_body":                true,
	"OMI_physics_shape":               true,
	"OMI_spawn_point":                 true,
	"OMI_link":                        true,
	"OMI_seat":                        true,
}

// Stats is what a scene costs to show.
type Stats struct {
	Nodes     int
	Triangles int64 // whole scene, every mesh instance; an upper bound for "in view"
	DrawCalls int   // one per primitive per mesh instance
	// TextureBytes estimates GPU memory: 4 bytes per pixel for PNG/JPEG and
	// 1 byte per pixel for KTX2 (BC7/ASTC), plus a third for mipmaps.
	TextureBytes int64
	Images       int
	// ExtensionsRequired that the client does not support.
	Unsupported []string
	// Notes are non-fatal observations (an image whose size could not be read).
	Notes []string
	// Lights counts KHR_lights_punctual point and spot lights in the scene.
	Lights int
	// LitMeshes lists mesh instances reached by more than MaxLightsPerMesh
	// point (or spot) lights: phones light a mesh with at most 8 of each
	// kind (Godot's Mobile renderer), so the rest would not show there.
	LitMeshes []LitMesh
	// PortalStyles are the "ws:portal_style" extras of the scene's nodes
	// (internal/portalstyle checks them).
	PortalStyles []NodeExtra
	// Links names the scene's portal nodes (OMI_link, or extras ws:link),
	// which logic.json portals refer to.
	Links []string
	// SpawnsInPortals are spawns whose arrival camera would sit inside a
	// portal (v0.3.1, checkSpawns).
	SpawnsInPortals []SpawnPortal
}

// NodeExtra is one node's value for an extras key.
type NodeExtra struct {
	Node  string // the node's name, or "node N"
	Value json.RawMessage
}

// MaxLightsPerMesh is how many point lights and how many spot lights the
// Mobile renderer applies to one mesh instance.
const MaxLightsPerMesh = 8

// maxLightChecks caps lights x meshes pairs tested (an untrusted file could
// ask for billions).
const maxLightChecks = 20_000_000

// LitMesh is a mesh instance with too many lights on it.
type LitMesh struct {
	Node   string // the node's name, or "node N"
	Kind   string // "point" or "spot"
	Lights int
}

type doc struct {
	Scene  *int `json:"scene"`
	Scenes []struct {
		Nodes []int `json:"nodes"`
	} `json:"scenes"`
	Nodes []struct {
		Name        string          `json:"name"`
		Mesh        *int            `json:"mesh"`
		Children    []int           `json:"children"`
		Matrix      []float64       `json:"matrix"`
		Translation []float64       `json:"translation"`
		Rotation    []float64       `json:"rotation"`
		Scale       []float64       `json:"scale"`
		Extensions  nodeExtras      `json:"extensions"`
		Extras      json.RawMessage `json:"extras"` // read leniently: any JSON
	} `json:"nodes"`
	Extensions struct {
		Lights struct {
			Lights []struct {
				Type  string   `json:"type"`
				Range *float64 `json:"range"`
			} `json:"lights"`
		} `json:"KHR_lights_punctual"`
		VRM1   *json.RawMessage `json:"VRMC_vrm"`
		Spring *struct {
			Springs []struct {
				Joints []json.RawMessage `json:"joints"`
			} `json:"springs"`
		} `json:"VRMC_springBone"`
		VRM0 *struct {
			Secondary struct {
				BoneGroups []struct {
					Bones []json.RawMessage `json:"bones"`
				} `json:"boneGroups"`
			} `json:"secondaryAnimation"`
		} `json:"VRM"`
	} `json:"extensions"`
	Skins []struct {
		Joints []int `json:"joints"`
	} `json:"skins"`
	Materials []json.RawMessage `json:"materials"`
	Meshes    []struct {
		Primitives []struct {
			Mode       *int           `json:"mode"`
			Indices    *int           `json:"indices"`
			Attributes map[string]int `json:"attributes"`
		} `json:"primitives"`
	} `json:"meshes"`
	Accessors []struct {
		Count         int64     `json:"count"`
		ComponentType int       `json:"componentType"`
		Normalized    bool      `json:"normalized"`
		Min           []float64 `json:"min"`
		Max           []float64 `json:"max"`
	} `json:"accessors"`
	BufferViews []struct {
		Buffer     int   `json:"buffer"`
		ByteOffset int64 `json:"byteOffset"`
		ByteLength int64 `json:"byteLength"`
	} `json:"bufferViews"`
	Images []struct {
		URI        string `json:"uri"`
		MimeType   string `json:"mimeType"`
		BufferView *int   `json:"bufferView"`
	} `json:"images"`
	ExtensionsRequired []string `json:"extensionsRequired"`
}

type nodeExtras struct {
	Light *struct {
		Light int `json:"light"`
	} `json:"KHR_lights_punctual"`
	Link  *json.RawMessage `json:"OMI_link"`
	Spawn *json.RawMessage `json:"OMI_spawn_point"`
}

const (
	chunkJSON = 0x4E4F534A
	chunkBIN  = 0x004E4942
)

// Read measures the GLB in r (an io.ReaderAt over size bytes).
func Read(r io.ReaderAt, size int64) (*Stats, error) {
	g, err := open(r, size)
	if err != nil {
		return nil, err
	}
	d, binStart, binLen := &g.doc, g.binStart, g.binLen
	s := &Stats{Nodes: len(d.Nodes)}
	if s.Nodes > MaxNodes {
		return nil, fmt.Errorf("%d nodes, limit %d", s.Nodes, MaxNodes)
	}
	for _, e := range d.ExtensionsRequired {
		if !Supported[e] {
			s.Unsupported = append(s.Unsupported, e)
		}
	}
	countMeshes(d, s)
	countImages(d, r, binStart, binLen, s)
	checkLights(d, s)
	readPortalStyles(d, s)
	checkSpawns(d, s)
	return s, nil
}

func readPortalStyles(d *doc, s *Stats) {
	for i, n := range d.Nodes {
		var ex map[string]json.RawMessage
		if len(n.Extras) > 0 && n.Extras[0] == '{' {
			_ = json.Unmarshal(n.Extras, &ex) // lenient: other extras are not ours
		}
		if _, link := ex["ws:link"]; (link || n.Extensions.Link != nil) && n.Name != "" {
			s.Links = append(s.Links, n.Name)
		}
		if v, ok := ex[portalstyle.Extra]; ok {
			name := n.Name
			if name == "" {
				name = fmt.Sprintf("node %d", i)
			}
			s.PortalStyles = append(s.PortalStyles, NodeExtra{Node: name, Value: v})
		}
	}
}

// glb is a GLB's parsed JSON and where its BIN chunk sits.
type glb struct {
	doc              doc
	binStart, binLen int64 // binStart < 0 when there is no BIN chunk
}

// open reads the GLB header and JSON chunk and finds the BIN chunk.
func open(r io.ReaderAt, size int64) (*glb, error) {
	var hdr [20]byte
	if size < int64(len(hdr)) {
		return nil, errors.New("too short for a GLB")
	}
	if _, err := r.ReadAt(hdr[:], 0); err != nil {
		return nil, err
	}
	if string(hdr[0:4]) != "glTF" {
		return nil, errors.New("not a GLB file (bad magic)")
	}
	jsonLen := int64(binary.LittleEndian.Uint32(hdr[12:16]))
	if binary.LittleEndian.Uint32(hdr[16:20]) != chunkJSON {
		return nil, errors.New("first GLB chunk is not JSON")
	}
	if jsonLen > MaxJSONBytes || 20+jsonLen > size {
		return nil, fmt.Errorf("JSON chunk of %d bytes is too large or truncated", jsonLen)
	}
	js := make([]byte, jsonLen)
	if _, err := r.ReadAt(js, 20); err != nil {
		return nil, err
	}
	g := &glb{binStart: -1}
	if err := json.Unmarshal(js, &g.doc); err != nil {
		return nil, fmt.Errorf("invalid glTF JSON: %v", err)
	}
	next := 20 + jsonLen + (4-jsonLen%4)%4
	if next+8 <= size {
		var ch [8]byte
		if _, err := r.ReadAt(ch[:], next); err == nil && binary.LittleEndian.Uint32(ch[4:8]) == chunkBIN {
			g.binLen = int64(binary.LittleEndian.Uint32(ch[0:4]))
			g.binStart = next + 8
			if g.binStart+g.binLen > size {
				return nil, errors.New("BIN chunk is truncated")
			}
		}
	}
	return g, nil
}

// countMeshes walks the default scene (or every root if none is named) and
// adds triangles and draw calls per mesh instance.
func countMeshes(d *doc, s *Stats) {
	meshTris := make([]int64, len(d.Meshes))
	for i, m := range d.Meshes {
		for _, p := range m.Primitives {
			meshTris[i] += primitiveTriangles(d, p.Mode, p.Indices, p.Attributes)
		}
	}
	var roots []int
	switch {
	case d.Scene != nil && *d.Scene >= 0 && *d.Scene < len(d.Scenes):
		roots = d.Scenes[*d.Scene].Nodes
	case len(d.Scenes) > 0:
		roots = d.Scenes[0].Nodes
	}
	seen := make([]bool, len(d.Nodes))
	var walk func(n, depth int)
	walk = func(n, depth int) {
		if n < 0 || n >= len(d.Nodes) || seen[n] || depth > maxDepth {
			return
		}
		seen[n] = true
		if m := d.Nodes[n].Mesh; m != nil && *m >= 0 && *m < len(d.Meshes) {
			s.Triangles += meshTris[*m]
			s.DrawCalls += len(d.Meshes[*m].Primitives)
		}
		for _, c := range d.Nodes[n].Children {
			walk(c, depth+1)
		}
	}
	for _, n := range roots {
		walk(n, 0)
	}
}

func primitiveTriangles(d *doc, mode, indices *int, attrs map[string]int) int64 {
	m := 4 // TRIANGLES
	if mode != nil {
		m = *mode
	}
	var n int64
	if indices != nil && *indices >= 0 && *indices < len(d.Accessors) {
		n = d.Accessors[*indices].Count
	} else if p, ok := attrs["POSITION"]; ok && p >= 0 && p < len(d.Accessors) {
		n = d.Accessors[p].Count
	}
	if n < 0 {
		n = 0
	}
	switch m {
	case 4:
		return n / 3
	case 5, 6: // strip, fan
		if n >= 3 {
			return n - 2
		}
	}
	return 0 // points and lines cost no triangles
}

func countImages(d *doc, r io.ReaderAt, binStart, binLen int64, s *Stats) {
	s.Images = len(d.Images)
	for i, img := range d.Images {
		if img.BufferView == nil {
			s.Notes = append(s.Notes, fmt.Sprintf("image %d is external (%q): not counted", i, img.URI))
			continue
		}
		bv := *img.BufferView
		if bv < 0 || bv >= len(d.BufferViews) || binStart < 0 {
			s.Notes = append(s.Notes, fmt.Sprintf("image %d: bad bufferView", i))
			continue
		}
		v := d.BufferViews[bv]
		if v.ByteOffset < 0 || v.ByteLength < 0 || v.ByteOffset+v.ByteLength > binLen {
			s.Notes = append(s.Notes, fmt.Sprintf("image %d: bufferView outside the BIN chunk", i))
			continue
		}
		head := make([]byte, min(v.ByteLength, 64<<10)) // JPEG SOF can sit after EXIF
		if _, err := r.ReadAt(head, binStart+v.ByteOffset); err != nil {
			s.Notes = append(s.Notes, fmt.Sprintf("image %d: %v", i, err))
			continue
		}
		w, h, bpp, ok := imageSize(head)
		if !ok {
			s.Notes = append(s.Notes, fmt.Sprintf("image %d (%s): size not readable, not counted", i, img.MimeType))
			continue
		}
		s.TextureBytes += int64(w) * int64(h) * bpp * 4 / 3
	}
}

// imageSize reads width and height from a PNG, JPEG or KTX2 header and
// returns the GPU bytes per pixel that format ends up as.
func imageSize(b []byte) (w, h uint32, bpp int64, ok bool) {
	switch {
	case len(b) >= 24 && string(b[1:4]) == "PNG":
		return binary.BigEndian.Uint32(b[16:20]), binary.BigEndian.Uint32(b[20:24]), 4, true
	case len(b) >= 28 && string(b[1:7]) == "KTX 20":
		return binary.LittleEndian.Uint32(b[20:24]), binary.LittleEndian.Uint32(b[24:28]), 1, true
	case len(b) >= 4 && b[0] == 0xFF && b[1] == 0xD8:
		w, h, ok := jpegSize(b)
		return w, h, 4, ok
	}
	return 0, 0, 0, false
}

func jpegSize(b []byte) (w, h uint32, ok bool) {
	i := 2
	for i+9 < len(b) {
		if b[i] != 0xFF {
			return 0, 0, false
		}
		marker := b[i+1]
		if marker == 0xD8 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7) {
			i += 2
			continue
		}
		segLen := int(binary.BigEndian.Uint16(b[i+2 : i+4]))
		if marker >= 0xC0 && marker <= 0xCF && marker != 0xC4 && marker != 0xC8 && marker != 0xCC {
			h := uint32(binary.BigEndian.Uint16(b[i+5 : i+7]))
			w := uint32(binary.BigEndian.Uint16(b[i+7 : i+9]))
			return w, h, true
		}
		if segLen < 2 {
			return 0, 0, false
		}
		i += 2 + segLen
	}
	return 0, 0, false
}
