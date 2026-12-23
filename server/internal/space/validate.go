// Package space reads and checks space folders (a space.json manifest plus
// the files it points to).
//
// Validate checks the manifest's required fields, that every scene and chunk
// file is a well-formed GLB whose size and hash match the manifest, that it
// needs no glTF extension the client lacks, and that it fits the content
// budget of its device tier (budget.go).
package space

import (
	"bytes"
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"net/url"
	"os"
	"path"
	"regexp"
	"strings"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/gltfstat"
	"github.com/josephlee222/webspace/server/internal/portalstyle"
	"github.com/josephlee222/webspace/server/internal/static"
	"github.com/josephlee222/webspace/server/internal/textclean"
)

// Format is the only manifest format this server understands.
const Format = "webspace/1"

// ManifestName is the manifest's file name inside a space folder.
const ManifestName = "space.json"

// Manifest holds the space.json fields the validator reads. Unknown fields
// are allowed so newer manifests still load.
type Manifest struct {
	Format       string   `json:"format"`
	Title        string   `json:"title"`
	Description  string   `json:"description,omitempty"`
	Thumbnail    string   `json:"thumbnail,omitempty"`
	Scene        *Scene   `json:"scene"`
	Chunks       []Chunk  `json:"chunks,omitempty"`
	Spawn        string   `json:"spawn,omitempty"`
	AssetOrigins []string `json:"assetOrigins,omitempty"`
	MinClient    string   `json:"minClient,omitempty"`
	// Bounds is the box avatars move in ([min, max], metres). Positions are
	// quantised to 16 bits per axis inside it, so a tighter box means finer
	// steps. Optional: DefaultBounds when left out.
	Bounds *[2][3]float64 `json:"bounds,omitempty"`
	// Environment is the space's look and physics (gravity, sky, sun, fog,
	// ...); checked field by field in environment.go.
	Environment json.RawMessage `json:"environment,omitempty"`
	// Logic names the space's public logic.json (things, zones,
	// interactables, panes, sounds). Rules live in logic/, which wsd never
	// serves (package logic).
	Logic string `json:"logic,omitempty"`
	// Credits are the spaces this one was remixed from, the newest first.
	Credits []Credit `json:"credits,omitempty"`
}

// Credit names a space another was remixed from.
type Credit struct {
	Title string `json:"title"`
	// By is its maker's name, when they let it be shown.
	By string `json:"by,omitempty"`
	// Address is where it was, as people type it: make.example.org/garden.
	Address string `json:"address,omitempty"`
}

// Check says what is wrong with a credit ("" for nothing).
func (c Credit) Check() string {
	switch {
	case c.Title == "" || c.Title != textclean.Line(c.Title, contract.MaxCreditTitle):
		return fmt.Sprintf("title is 1 to %d plain characters", contract.MaxCreditTitle)
	case c.By != textclean.Line(c.By, contract.MaxNameLen):
		return fmt.Sprintf("by is a name of at most %d plain characters", contract.MaxNameLen)
	case len(c.Address) > contract.MaxCreditAddress || c.Address != "" && !creditAddress.MatchString(c.Address):
		return "address is a space's, like make.example.org/garden"
	}
	return ""
}

var creditAddress = regexp.MustCompile(`^([A-Za-z0-9._-]+|\[[0-9A-Fa-f:.]+\])(:[0-9]{1,5})?(/[a-z0-9-]+)*/?$`)

// DefaultBounds is the room box when space.json has no bounds: 512 m across
// and 256 m tall, a 7.8 mm position step.
var DefaultBounds = [2][3]float64{{-256, -64, -256}, {256, 192, 256}}

// MaxBoundsExtent caps each axis of the room box (6.2 cm step at the cap).
const MaxBoundsExtent = 4096

// RoomBounds returns the manifest's bounds, or DefaultBounds.
func (m *Manifest) RoomBounds() [2][3]float64 {
	if m.Bounds == nil {
		return DefaultBounds
	}
	return *m.Bounds
}

// CheckBounds reports what is wrong with a room box, or "" when it is fine.
func CheckBounds(b [2][3]float64) string {
	for k := 0; k < 3; k++ {
		ext := b[1][k] - b[0][k]
		if !(ext > 0) {
			return fmt.Sprintf("bounds: min is not below max on axis %d", k)
		}
		if ext > MaxBoundsExtent {
			return fmt.Sprintf("bounds: axis %d spans %g m, more than %d m", k, ext, MaxBoundsExtent)
		}
	}
	return ""
}

// Asset is a file reference with optional integrity data.
type Asset struct {
	URL    string `json:"url,omitempty"`
	SHA256 string `json:"sha256,omitempty"`
	Bytes  int64  `json:"bytes,omitempty"`
}

// Scene is either one scene for every device ({"url": ...}) or one per tier
// ({"mobile": {...}, "desktop": {...}}).
type Scene struct {
	Asset
	Mobile  *Asset `json:"mobile,omitempty"`
	Desktop *Asset `json:"desktop,omitempty"`
}

// Tiered reports whether the scene names a file per device tier.
func (s *Scene) Tiered() bool { return s.Mobile != nil || s.Desktop != nil }

// Chunk is a streamed part of a large space.
type Chunk struct {
	Asset
	ID     string        `json:"id"`
	Bounds [2][3]float64 `json:"bounds"`
	// Load and Free are the streaming radii in metres from Bounds (the app
	// defaults them to contract.DefaultChunkLoad and Load*contract.ChunkFreeFactor).
	Load *float64 `json:"load,omitempty"`
	Free *float64 `json:"free,omitempty"`
	// Covers names coarser chunks this one stands in for: the app hides
	// them while every chunk covering them is shown.
	Covers []string `json:"covers,omitempty"`
}

// Report is the outcome of Validate. Problems is empty when the space is valid.
type Report struct {
	Manifest *Manifest
	// SceneBytes is the size of the default (mobile) scene file.
	SceneBytes int64
	// Budgets has one row per scene or chunk file that was measured.
	Budgets  []BudgetRow
	Problems []string
	// Notes are observations that do not fail validation.
	Notes []string

	links map[string]bool // portal node names in the scenes read, for logic.json portals
}

// OK reports whether no problems were found.
func (r *Report) OK() bool { return len(r.Problems) == 0 }

func (r *Report) addf(format string, args ...any) {
	r.Problems = append(r.Problems, fmt.Sprintf(format, args...))
}

// Validate checks the space folder at dir. It returns an error only when the
// folder cannot be opened; everything wrong with the space is in the Report.
// All reads go through os.Root, so a manifest cannot point outside dir.
func Validate(dir string) (*Report, error) {
	root, err := os.OpenRoot(dir)
	if err != nil {
		return nil, err
	}
	defer root.Close()

	rep := &Report{}
	m, err := readManifest(root)
	if err != nil {
		rep.addf("%s: %v", ManifestName, err)
		return rep, nil
	}
	rep.Manifest = m
	if author := authorFiles(root); len(author) > 0 {
		more := ""
		if len(author) > 5 {
			more = fmt.Sprintf(" and %d more", len(author)-5)
			author = author[:5]
		}
		rep.Notes = append(rep.Notes, fmt.Sprintf("not served (author files): %s%s", strings.Join(author, ", "), more))
	}

	if m.Format != Format {
		rep.addf("format is %q, want %q", m.Format, Format)
	}
	if strings.TrimSpace(m.Title) == "" {
		rep.addf("title is missing")
	}
	switch {
	case m.Scene == nil || (m.Scene.URL == "" && !m.Scene.Tiered()):
		rep.addf("scene.url is missing")
		return rep, nil
	case m.Scene.Tiered() && m.Scene.URL != "":
		rep.addf("scene has both url and per-tier scenes; use one form")
	case m.Scene.Tiered():
		if m.Scene.Mobile == nil {
			rep.addf("scene.mobile is missing (mobile is the default tier)")
		} else {
			checkFile(root, "scene.mobile", m.Scene.Mobile, Mobile, rep)
		}
		if m.Scene.Desktop != nil {
			checkFile(root, "scene.desktop", m.Scene.Desktop, Desktop, rep)
		}
	default:
		// One scene for every device must fit the mobile budget.
		checkFile(root, "scene", &m.Scene.Asset, Mobile, rep)
	}
	ids := map[string]bool{}
	for i := range m.Chunks {
		c := &m.Chunks[i]
		label := fmt.Sprintf("chunks[%d]", i)
		if c.ID == "" {
			rep.addf("%s.id is missing", label)
		} else if ids[c.ID] {
			rep.addf("%s.id %q is used twice", label, c.ID)
		}
		ids[c.ID] = true
		for k := 0; k < 3; k++ {
			if c.Bounds[0][k] > c.Bounds[1][k] {
				rep.addf("%s.bounds: min is above max on axis %d", label, k)
				break
			}
		}
		checkChunkRadii(label, c, rep)
		// A chunk is shown together with nearby chunks, so each one is held
		// to the mobile budget on its own; the streamer keeps few in view.
		checkFile(root, label, &c.Asset, Mobile, rep)
	}
	checkChunkCovers(m.Chunks, rep)
	if len(m.Credits) > contract.MaxCredits {
		rep.addf("credits names at most %d spaces", contract.MaxCredits)
	}
	for i, c := range m.Credits {
		if p := c.Check(); p != "" {
			rep.addf("credits[%d].%s", i, p)
		}
	}
	if m.Bounds != nil {
		if p := CheckBounds(*m.Bounds); p != "" {
			rep.addf("%s", p)
		}
	}
	for _, o := range m.AssetOrigins {
		u, err := url.Parse(o)
		if err != nil || u.Scheme != "https" || u.Host == "" || (u.Path != "" && u.Path != "/") {
			rep.addf("assetOrigins entry %q must be an https origin like https://cdn.example.com", o)
		}
	}
	if len(m.AssetOrigins) > 0 {
		rep.Notes = append(rep.Notes, "browsers load files from another host only when it allows them (Access-Control-Allow-Origin): check "+
			strings.Join(m.AssetOrigins, ", "))
	}
	checkEnvironment(root, m.Environment, rep)
	checkLogic(root, m, rep)
	if m.Thumbnail != "" {
		if tn, err := localPath(m.Thumbnail); err != nil {
			rep.addf("thumbnail %q: %v", m.Thumbnail, err)
		} else if _, err := root.Stat(tn); err != nil {
			rep.addf("thumbnail %q: %v", m.Thumbnail, cleanErr(err))
		}
	}
	return rep, nil
}

func readManifest(root *os.Root) (*Manifest, error) {
	f, err := root.Open(ManifestName)
	if err != nil {
		return nil, cleanErr(err)
	}
	defer f.Close()
	data, err := io.ReadAll(io.LimitReader(f, contract.MaxManifestBytes+1))
	if err != nil {
		return nil, err
	}
	if len(data) > contract.MaxManifestBytes {
		return nil, fmt.Errorf("larger than %d bytes", contract.MaxManifestBytes)
	}
	var m Manifest
	dec := json.NewDecoder(bytes.NewReader(data))
	if err := dec.Decode(&m); err != nil {
		return nil, fmt.Errorf("invalid JSON: %v", err)
	}
	if dec.More() {
		return nil, errors.New("invalid JSON: data after the top-level object")
	}
	return &m, nil
}

// localPath turns a manifest URL into a slash path inside the space folder.
// v1 sample spaces keep their files local; absolute URLs (other origins) are
// checked by the client against assetOrigins, not here.
func localPath(ref string) (string, error) {
	u, err := url.Parse(ref)
	if err != nil {
		return "", err
	}
	if u.Scheme != "" || u.Host != "" {
		return "", errors.New("must be a relative URL for a local check")
	}
	if u.Path == "" || strings.HasPrefix(u.Path, "/") {
		return "", errors.New("must be a relative path")
	}
	p := path.Clean(u.Path)
	if p == ".." || strings.HasPrefix(p, "../") {
		return "", errors.New("points outside the space folder")
	}
	return p, nil
}

// glbHeaderSize is magic + version + length.
const glbHeaderSize = 12

// checkFile checks one scene or chunk file named by a manifest entry: it
// stays inside the folder, is a GLB whose size and hash match, needs only
// supported extensions, and fits the tier's budget.
func checkFile(root *os.Root, label string, a *Asset, tier Tier, rep *Report) {
	if a.URL == "" {
		rep.addf("%s.url is missing", label)
		return
	}
	name, err := localPath(a.URL)
	if err != nil {
		rep.addf("%s.url %q: %v", label, a.URL, err)
		return
	}
	f, err := root.Open(name)
	if err != nil {
		rep.addf("%s %q: %v", label, name, cleanErr(err))
		return
	}
	defer f.Close()

	h := sha256.New()
	var hdr [glbHeaderSize]byte
	n, err := io.ReadFull(f, hdr[:])
	h.Write(hdr[:n])
	if err != nil {
		rep.addf("%s %q: too short for a GLB header", label, name)
		return
	}
	rest, err := io.Copy(h, f)
	if err != nil {
		rep.addf("%s %q: %v", label, name, err)
		return
	}
	size := int64(n) + rest
	if label == "scene" || label == "scene.mobile" {
		rep.SceneBytes = size
	}

	if string(hdr[0:4]) != "glTF" {
		rep.addf("%s %q: not a GLB file (bad magic)", label, name)
		return
	}
	if v := binary.LittleEndian.Uint32(hdr[4:8]); v != 2 {
		rep.addf("%s %q: GLB version %d, want 2", label, name, v)
	}
	if l := int64(binary.LittleEndian.Uint32(hdr[8:12])); l != size {
		rep.addf("%s %q: GLB header says %d bytes, file has %d", label, name, l, size)
		return
	}
	if a.Bytes != 0 && a.Bytes != size {
		rep.addf("%s.bytes is %d, file has %d", label, a.Bytes, size)
	}
	if a.SHA256 != "" {
		if got := hex.EncodeToString(h.Sum(nil)); !strings.EqualFold(got, a.SHA256) {
			rep.addf("%s.sha256 does not match the file (file is %s)", label, got)
		}
	}

	st, err := gltfstat.Read(f, size)
	if err != nil {
		rep.addf("%s %q: %v", label, name, err)
		return
	}
	for _, e := range st.Unsupported {
		rep.addf("%s %q requires glTF extension %s, which the client does not support", label, name, e)
	}
	for _, note := range st.Notes {
		rep.Notes = append(rep.Notes, fmt.Sprintf("%s %q: %s", label, name, note))
	}
	for _, m := range st.LitMeshes {
		rep.addf("%s %q: mesh %q is reached by %d %s lights; phones light a mesh with at most %d, "+
			"so shorten their ranges, use fewer, or split the mesh", label, name, m.Node, m.Lights, m.Kind,
			contract.MaxLightsPerMesh)
	}
	for _, sp := range st.SpawnsInPortals {
		rep.Notes = append(rep.Notes, fmt.Sprintf("%s %q: spawn %q stands %.1f m from portal %q, so the camera "+
			"(%.1f m behind) starts inside the portal; move the spawn at least %.0f m out", label, name, sp.Spawn,
			sp.Gap, sp.Portal, gltfstat.CameraBack, gltfstat.MinSpawnGap))
	}
	checkPortalStyles(root, label, name, st, rep)
	if rep.links == nil {
		rep.links = map[string]bool{}
	}
	for _, n := range st.Links {
		rep.links[n] = true
	}
	checkBudget(label, size, st, tier, rep)
}

// checkPortalStyles reports bad portal styles and files they name that are
// missing or too big. Paths are relative to the scene file.
func checkPortalStyles(root *os.Root, label, scene string, st *gltfstat.Stats, rep *Report) {
	dir := path.Dir(scene)
	for _, ps := range st.PortalStyles {
		r := portalstyle.Check(ps.Value)
		for _, p := range r.Problems {
			rep.addf("%s %q: portal %q: style %s", label, scene, ps.Node, p)
		}
		for _, n := range r.Notes {
			rep.Notes = append(rep.Notes, fmt.Sprintf("%s %q: portal %q: style %s", label, scene, ps.Node, n))
		}
		for _, f := range r.Files {
			p := path.Join(dir, f.Path)
			info, err := root.Stat(p)
			switch {
			case err != nil:
				rep.addf("%s %q: portal %q: style %s %q: %v", label, scene, ps.Node, f.Key, f.Path, cleanErr(err))
			case f.Key != "texture" && info.Size() > contract.MaxPortalSoundBytes:
				rep.addf("%s %q: portal %q: style %s %q is %d KB, at most %d KB", label, scene, ps.Node, f.Key,
					f.Path, info.Size()>>10, contract.MaxPortalSoundBytes>>10)
			}
		}
	}
}

// cleanErr drops the path from fs errors (it is already in the message).
func cleanErr(err error) error {
	var pe *fs.PathError
	if errors.As(err, &pe) {
		return pe.Err
	}
	return err
}

// authorFiles lists the files and folders wsd never serves from this space
// (static.AuthorFile), so authors see what stays private.
func authorFiles(root *os.Root) []string {
	var out []string
	_ = fs.WalkDir(root.FS(), ".", func(p string, d fs.DirEntry, err error) error {
		if err != nil || p == "." {
			return nil
		}
		if static.AuthorFile(p) {
			out = append(out, p)
			if d.IsDir() {
				return fs.SkipDir
			}
		}
		return nil
	})
	return out
}

func checkChunkRadii(label string, c *Chunk, rep *Report) {
	ok := true
	for _, r := range []struct {
		name string
		v    *float64
	}{{"load", c.Load}, {"free", c.Free}} {
		if r.v != nil && !(*r.v >= 1 && *r.v <= contract.MaxChunkRadius) {
			rep.addf("%s.%s must be a number from 1 to %g", label, r.name, contract.MaxChunkRadius)
			ok = false
		}
	}
	if ok && c.Load != nil && c.Free != nil && *c.Free < *c.Load {
		rep.addf("%s.free must be at least load", label)
	}
}

// checkChunkCovers: covers name other, existing chunks, once each, and
// never loop back (a chunk cannot stand in for itself through others).
func checkChunkCovers(chunks []Chunk, rep *Report) {
	index := make(map[string]int, len(chunks))
	for i, c := range chunks {
		if _, seen := index[c.ID]; !seen {
			index[c.ID] = i
		}
	}
	links := make([][]int, len(chunks))
	for i, c := range chunks {
		label := fmt.Sprintf("chunks[%d].covers", i)
		if len(c.Covers) > contract.MaxChunkCovers {
			rep.addf("%s has more than %d ids", label, contract.MaxChunkCovers)
			continue
		}
		seen := map[string]bool{}
		for _, id := range c.Covers {
			to, ok := index[id]
			switch {
			case id == c.ID:
				rep.addf("%s names the chunk itself", label)
			case seen[id]:
				rep.addf("%s names %q twice", label, id)
			case !ok:
				rep.addf("%s names unknown chunk %q", label, id)
			default:
				links[i] = append(links[i], to)
			}
			seen[id] = true
		}
	}
	// Depth-first search with an explicit stack: 0 unseen, 1 on the path, 2 done.
	state := make([]uint8, len(chunks))
	type frame struct{ node, next int }
	for start := range chunks {
		if state[start] != 0 || len(links[start]) == 0 {
			continue
		}
		stack := []frame{{start, 0}}
		state[start] = 1
		for len(stack) > 0 {
			top := &stack[len(stack)-1]
			if top.next == len(links[top.node]) {
				state[top.node] = 2
				stack = stack[:len(stack)-1]
				continue
			}
			to := links[top.node][top.next]
			top.next++
			switch state[to] {
			case 1:
				rep.addf("chunks covers loop back to %q", chunks[to].ID)
				return
			case 0:
				state[to] = 1
				stack = append(stack, frame{to, 0})
			}
		}
	}
}
