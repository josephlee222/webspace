package voxbuild

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"slices"
	"strings"
	"sync"

	"github.com/josephlee222/webspace/server/internal/pyjson"
)

// Districts (docs/voxel-spaces.md#districts): parts of a big space the app
// streams on their own. Each is a source folder holding only world, built
// into districts/<id>.glb and listed in space.json as a chunk. The limits
// are the app's and space/validate.go's.
const (
	districtFolder    = "districts"
	districtTriMax    = 160_000
	districtMax       = 4096
	districtRadiusMax = 10_000.0
	districtCoversMax = 64
	// districtJobsMax is the most districts built at once: each holds its
	// own voxels (tens of MB) while it is built.
	districtJobsMax = 8
)

var (
	// districtKeys is what a district's own voxspace.json may hold.
	districtKeys = []string{"format", "version", "budget", "materials", "layers", "lights", "colliders", "props",
		"traffic"}
	districtEntryKeys = []string{"id", "folder", "load", "free", "covers"}
	reDistrictID      = regexp.MustCompile(`^[A-Za-z0-9_-]{1,64}$`)
)

// District is one streamed part of a space, before it is built.
type District struct {
	ID         string
	dir        string // its source folder
	folder     string // the same as written, a slash path in the space folder
	load, free any    // metres, nil for the app's defaults
	covers     []any
	doc        *pyjson.Object
}

// builtDistrict is a district's file and what the base scene needs of it:
// its colliders (nav "auto" walks them) and their box (the edge walls go
// round every district).
type builtDistrict struct {
	glb       []byte
	lo, hi    [3]float64
	colliders []*collider
	hulls     []hull
	edge      *box3
	line      string
	problems  []string
}

type box3 struct{ lo, hi [3]float64 }

func (b *box3) add(lo, hi [3]float64) {
	for k := range 3 {
		b.lo[k], b.hi[k] = min(b.lo[k], lo[k]), max(b.hi[k], hi[k])
	}
}

func emptyBox() *box3 {
	inf := math.Inf(1)
	return &box3{[3]float64{inf, inf, inf}, [3]float64{-inf, -inf, -inf}}
}

// folderPath is a slash path that stays inside the space folder.
func folderPath(s string) bool {
	return reFileChars.MatchString(s) && !strings.HasPrefix(s, "/") && !slices.Contains(strings.Split(s, "/"), "..")
}

// checkDistricts checks districts[]: {id, folder, load?, free?, covers?}.
func checkDistricts(doc *pyjson.Object, version int) error {
	v := getOr(doc, "districts", []any{})
	if pyjson.Truthy(v) && version < 9 {
		return errf("districts needs %s version 9", Source)
	}
	ds, ok := v.([]any)
	if !ok {
		return errf("districts must be a list")
	}
	for i, x := range ds {
		w := fmt.Sprintf("districts[%d]", i)
		d, ok := x.(*pyjson.Object)
		if !ok {
			return errf("%s must be an object", w)
		}
		if unknown := sortedUnknown(d, districtEntryKeys); len(unknown) > 0 {
			return errf("%s: unknown key %s", w, pyjson.ReprString(unknown[0]))
		}
		folder, err := strCheck(get(d, "folder"), w+".folder")
		if err != nil {
			return err
		}
		if !folderPath(folder) {
			return errf("%s.folder is a folder in the space folder (\"districts/market\")", w)
		}
	}
	if problem := districtProblem(ds); problem != "" {
		return errf("districts: %s", problem)
	}
	return nil
}

// districtProblem is the first thing wrong with a district list, or "":
// ids are file names used once, radii are in range with free at least
// load, and covers name other districts, once each, never looping back.
func districtProblem(ds []any) string {
	if len(ds) > districtMax {
		return fmt.Sprintf("more than %d districts", districtMax)
	}
	ids := map[string]*pyjson.Object{}
	for i, x := range ds {
		d := x.(*pyjson.Object)
		id, ok := get(d, "id").(string)
		if !ok || !reDistrictID.MatchString(id) {
			return fmt.Sprintf("district %d: id %s must be 1-64 letters, digits, _ or -", i,
				pyjson.ReprValue(get(d, "id")))
		}
		if ids[id] != nil {
			return fmt.Sprintf("district %s is listed twice", pyjson.ReprString(id))
		}
		ids[id] = d
		for _, key := range []string{"load", "free"} {
			if v := get(d, key); v != nil {
				if f, ok := pyjson.Number(v); !ok || f < 1 || f > districtRadiusMax {
					return fmt.Sprintf("district %s: %s must be a number from 1 to %g", id, key, districtRadiusMax)
				}
			}
		}
		if load, free := get(d, "load"), get(d, "free"); load != nil && free != nil && num(free) < num(load) {
			return fmt.Sprintf("district %s: free must be at least load", id)
		}
		covers, ok := getOr(d, "covers", []any{}).([]any)
		seen := map[string]bool{}
		twice := false
		for _, c := range covers {
			s, isStr := c.(string)
			ok = ok && isStr
			twice = twice || seen[s]
			seen[s] = true
		}
		switch {
		case !ok:
			return fmt.Sprintf("district %s: covers must be a list of district ids", id)
		case len(covers) > districtCoversMax:
			return fmt.Sprintf("district %s: covers more than %d districts", id, districtCoversMax)
		case twice:
			return fmt.Sprintf("district %s: covers names a district twice", id)
		case seen[id]:
			return fmt.Sprintf("district %s: covers itself", id)
		}
	}
	for _, x := range ds {
		d := x.(*pyjson.Object)
		for _, c := range list(d, "covers") {
			if ids[c.(string)] == nil {
				return fmt.Sprintf("district %s: covers unknown district %s", get(d, "id"), pyjson.ReprValue(c))
			}
		}
	}
	const onPath, done = 1, 2
	state := map[string]int{}
	var visit func(id string) string
	visit = func(id string) string {
		state[id] = onPath
		for _, c := range list(ids[id], "covers") {
			next := c.(string)
			if state[next] == onPath {
				return next
			}
			if state[next] == 0 {
				if loop := visit(next); loop != "" {
					return loop
				}
			}
		}
		state[id] = done
		return ""
	}
	for _, x := range ds {
		if id := get(x.(*pyjson.Object), "id").(string); state[id] == 0 {
			if loop := visit(id); loop != "" {
				return fmt.Sprintf("district covers loop back to %s", pyjson.ReprString(loop))
			}
		}
	}
	return ""
}

// loadDistricts reads and checks each district's own voxspace.json.
func (sp *Space) loadDistricts() error {
	for _, x := range list(sp.Doc, "districts") {
		o := x.(*pyjson.Object)
		d := &District{ID: get(o, "id").(string), folder: get(o, "folder").(string), load: get(o, "load"),
			free: get(o, "free"), covers: list(o, "covers")}
		d.dir = filepath.Join(sp.Dir, filepath.FromSlash(d.folder))
		name := filepath.Base(d.dir)
		p := filepath.Join(d.dir, Source)
		data, err := os.ReadFile(p)
		if os.IsNotExist(err) {
			return errf("district %s: %s not found", name, p)
		} else if err != nil {
			return err
		}
		v, err := pyjson.Parse(data)
		if err != nil {
			return errf("%s: not valid JSON (%v)", p, err)
		}
		if d.doc, err = Check(v); err != nil {
			return errf("district %s: %s", name, err)
		}
		if extra := sortedUnknown(d.doc, districtKeys); len(extra) > 0 {
			return errf("district %s: %s belongs in the base %s (a district holds only %s)", name, extra[0], Source,
				strings.Join(districtKeys[3:], ", "))
		}
		sp.Districts = append(sp.Districts, d)
	}
	return nil
}

// build makes the district's file. Problems with what it holds are listed
// in the result; err is a source that cannot be read.
func (d *District) build(generator string) (*builtDistrict, error) {
	sp := &Space{Dir: d.dir, Name: d.ID, Doc: d.doc}
	if err := sp.fill(); err != nil {
		return nil, errf("district %s: %s", d.ID, err)
	}
	s := sp.Scene
	s.edges = "open" // the base scene's edge walls go round every district
	rep, err := s.report(sp.triMax(districtTriMax))
	if err != nil {
		return nil, errf("district %s: %s", d.ID, err)
	}
	out := &builtDistrict{colliders: s.colliders, hulls: s.hulls, problems: rep.problems}
	all := emptyBox()
	for _, b := range s.meshBoxes() {
		all.add(b.lo, b.hi)
	}
	if lo, hi, ok := s.colliderBounds(); ok {
		out.edge = &box3{lo, hi}
		all.add(lo, hi)
	}
	out.lo, out.hi = all.lo, all.hi
	if math.IsInf(all.lo[0], 0) {
		out.problems = append(out.problems, "is empty")
	}
	if len(out.problems) > 0 {
		return out, nil
	}
	if out.glb, err = s.GLB(generator); err != nil {
		return nil, errf("district %s: %s", d.ID, err)
	}
	out.line = fmt.Sprintf("  district %s: %d triangles, %d colliders, %d lights, %d bytes", d.ID, rep.triangles,
		len(s.colliders), len(rep.lights), len(out.glb))
	return out, nil
}

// buildDistricts builds every district, a few at once, in order. The bytes
// are the same however many run together.
func (sp *Space) buildDistricts(generator string) ([]*builtDistrict, error) {
	built := make([]*builtDistrict, len(sp.Districts))
	errs := make([]error, len(sp.Districts))
	next := make(chan int)
	var wg sync.WaitGroup
	for range min(len(sp.Districts), districtJobsMax, runtime.GOMAXPROCS(0)) {
		wg.Go(func() {
			for i := range next {
				built[i], errs[i] = sp.Districts[i].build(generator)
			}
		})
	}
	for i := range sp.Districts {
		next <- i
	}
	close(next)
	wg.Wait()
	var problems []string
	for i, b := range built {
		if errs[i] != nil {
			problems = append(problems, sp.Name+": "+errs[i].Error())
			continue
		}
		for _, p := range b.problems {
			problems = append(problems, fmt.Sprintf("%s: district %s: %s", sp.Name, sp.Districts[i].ID, p))
		}
	}
	if len(problems) > 0 {
		return nil, &Error{strings.Join(problems, "\n")}
	}
	return built, nil
}

// addBuilt gives the base scene the districts' colliders (for nav "auto")
// and collider boxes (for the edge walls).
func (s *Scene) addBuilt(built []*builtDistrict) {
	for _, b := range built {
		if b.edge != nil {
			s.edgeBoxes = append(s.edgeBoxes, *b.edge)
		}
		base := len(s.hulls) + len(s.farHulls)
		s.farHulls = append(s.farHulls, b.hulls...)
		for _, c := range b.colliders {
			if h, ok := c.shape.Get("hull"); ok {
				moved := *c
				moved.shape = c.shape.Copy()
				moved.shape.Set("hull", h.(pyjson.Int)+pyjson.Int(base))
				c = &moved
			}
			s.farColliders = append(s.farColliders, c)
		}
	}
}

// chunkEntries is space.json's chunks for the built districts.
func (sp *Space) chunkEntries(built []*builtDistrict) []any {
	out := make([]any, len(built))
	for i, b := range built {
		d := sp.Districts[i]
		sum := sha256.Sum256(b.glb)
		e := pyjson.NewObject("id", d.ID, "url", districtFolder+"/"+d.ID+".glb", "sha256", hex.EncodeToString(sum[:]),
			"bytes", pyjson.Int(len(b.glb)), "bounds", []any{
				floats(pyjson.RF(b.lo[0]), pyjson.RF(b.lo[1]), pyjson.RF(b.lo[2])),
				floats(pyjson.RF(b.hi[0]), pyjson.RF(b.hi[1]), pyjson.RF(b.hi[2]))})
		if d.load != nil {
			e.Set("load", pyjson.Float(pyjson.RF(num(d.load))))
		}
		if d.free != nil {
			e.Set("free", pyjson.Float(pyjson.RF(num(d.free))))
		}
		if len(d.covers) > 0 {
			e.Set("covers", d.covers)
		}
		out[i] = e
	}
	return out
}

// writeDistricts writes districts/<id>.glb and removes the files of
// districts renamed or removed since the last build.
func (r *Result) writeDistricts(sp *Space, folder string, built []*builtDistrict) error {
	keep := map[string]bool{}
	for i, b := range built {
		name := sp.Districts[i].ID + ".glb"
		keep[name] = true
		if err := r.write(folder, districtFolder+"/"+name, b.glb); err != nil {
			return err
		}
	}
	old, err := filepath.Glob(filepath.Join(folder, districtFolder, "*.glb"))
	if err != nil {
		return err
	}
	for _, p := range old {
		if !keep[filepath.Base(p)] {
			if err := os.Remove(p); err != nil {
				return err
			}
		}
	}
	return nil
}
