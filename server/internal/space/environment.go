package space

import (
	"encoding/json"
	"fmt"
	"image"
	_ "image/jpeg" // sky image sizes
	_ "image/png"
	"maps"
	"math"
	"net/url"
	"os"
	"regexp"
	"slices"
)

// The manifest's "environment" object, as the client reads it
// (client/native/core/src/manifest.cpp read_environment): gravity, the sky
// image, the accent colour and the look of the space (sky_colors, sun,
// ambient, fog, edges). Unknown keys are allowed, so newer manifests still
// validate; an "edges" value this server does not know is a note, not a
// problem, for the same reason.

var colourRE = regexp.MustCompile(`^#[0-9A-Fa-f]{6}$`)

// numberRange is the allowed range of a numeric look field.
type numberRange struct{ lo, hi float64 }

// envObjects lists the look's nested objects and their fields: a colour
// field maps to nil, a number field to its range, "shadows" to a bool.
var envObjects = map[string]map[string]*numberRange{
	"sky_colors": {"top": nil, "horizon": nil, "ground": nil},
	"sun": {
		"yaw":       {-360, 360},
		"elevation": {0, 90},
		"color":     nil,
		"energy":    {0, 16},
		"shadows":   nil,
	},
	"ambient": {"color": nil, "energy": {0, 16}},
	"fog":     {"color": nil, "density": {0, 1}},
	// 0.4.0: rain falling and wet ground (0 to 1), wind slanting the rain.
	"weather": {"rain": {0, 1}, "wet": {0, 1}, "wind": {0, 30}, "wind_yaw": {-360, 360}},
}

// EdgeStyles are the values of environment.edges the client knows.
var EdgeStyles = []string{"crisp", "smooth"}

// SkyPresets and SkyHorizons are the environment.skybox values the client
// knows (client/runtime/sky/sky_presets.gd). Others are notes, not
// problems: a client that does not know one falls back to its default.
var (
	SkyPresets  = []string{"day", "pastel", "sunset", "night", "overcast"}
	SkyHorizons = []string{"hills", "city", "trees", "none"}
	// SkySkylines draw over a "city" horizon (0.4.0); older clients keep the city.
	SkySkylines = []string{"megacity"}
)

// skyboxNumbers lists the numeric fields of environment.skybox objects.
var skyboxNumbers = map[string]map[string]numberRange{
	"clouds": {"cover": {0, 1}, "speed": {0, 10}},
	"time":   {"hour": {0, 24}, "cycle_minutes": {0, 1440}},
}

func checkEnvironment(root *os.Root, raw json.RawMessage, rep *Report) {
	if len(raw) == 0 || string(raw) == "null" {
		return
	}
	var env map[string]json.RawMessage
	if err := json.Unmarshal(raw, &env); err != nil {
		rep.addf("environment must be an object")
		return
	}
	if g, ok := env["gravity"]; ok {
		if n, ok := number(g); !ok || math.Abs(n) > 1000 {
			rep.addf("environment.gravity must be a number from -1000 to 1000")
		}
	}
	if v, ok := env["accent"]; ok {
		checkColour("environment.accent", v, rep)
	}
	if v, ok := env["sky"]; ok {
		var sky string
		if json.Unmarshal(v, &sky) != nil {
			rep.addf("environment.sky must be a string")
		} else if sky != "" {
			checkLocalFile(root, "environment.sky", sky, rep)
		}
	}
	if v, ok := env["edges"]; ok {
		var edges string
		if json.Unmarshal(v, &edges) != nil {
			rep.addf("environment.edges must be a string")
		} else if !slices.Contains(EdgeStyles, edges) {
			rep.Notes = append(rep.Notes, fmt.Sprintf("environment.edges %q is not one of %v; clients ignore it", edges, EdgeStyles))
		}
	}
	if v, ok := env["skybox"]; ok {
		checkSkybox(root, v, rep)
	}
	for _, name := range slices.Sorted(maps.Keys(envObjects)) { // problems in a stable order
		v, ok := env[name]
		if !ok {
			continue
		}
		where := "environment." + name
		var obj map[string]json.RawMessage
		if json.Unmarshal(v, &obj) != nil || obj == nil {
			rep.addf("%s must be an object", where)
			continue
		}
		fields := envObjects[name]
		for _, key := range slices.Sorted(maps.Keys(fields)) {
			fv, ok := obj[key]
			if !ok {
				continue
			}
			field := where + "." + key
			switch r := fields[key]; {
			case key == "shadows":
				var b bool
				if json.Unmarshal(fv, &b) != nil {
					rep.addf("%s must be true or false", field)
				}
			case r == nil:
				checkColour(field, fv, rep)
			default:
				if n, ok := number(fv); !ok || n < r.lo || n > r.hi {
					rep.addf("%s must be a number from %g to %g", field, r.lo, r.hi)
				}
			}
		}
	}
}

// checkSkybox checks environment.skybox (v0.2): the client refuses the
// whole space when a field has the wrong type or range, so these are
// problems; unknown names are notes.
func checkSkybox(root *os.Root, raw json.RawMessage, rep *Report) {
	const where = "environment.skybox"
	var box map[string]json.RawMessage
	if json.Unmarshal(raw, &box) != nil || box == nil {
		rep.addf("%s must be an object", where)
		return
	}
	for _, f := range []struct {
		key   string
		known []string
	}{{"preset", SkyPresets}, {"horizon", SkyHorizons}, {"skyline", SkySkylines}} {
		v, ok := box[f.key]
		if !ok {
			continue
		}
		var s string
		if json.Unmarshal(v, &s) != nil {
			rep.addf("%s.%s must be a string", where, f.key)
		} else if !slices.Contains(f.known, s) {
			rep.Notes = append(rep.Notes, fmt.Sprintf("%s.%s %q is not one of %v; clients use their default", where, f.key, s, f.known))
		}
	}
	for _, name := range slices.Sorted(maps.Keys(skyboxNumbers)) {
		v, ok := box[name]
		if !ok {
			continue
		}
		var obj map[string]json.RawMessage
		if json.Unmarshal(v, &obj) != nil || obj == nil {
			rep.addf("%s.%s must be an object", where, name)
			continue
		}
		fields := skyboxNumbers[name]
		for _, key := range slices.Sorted(maps.Keys(fields)) {
			if fv, ok := obj[key]; ok {
				r := fields[key]
				if n, ok := number(fv); !ok || n < r.lo || n > r.hi {
					rep.addf("%s.%s.%s must be a number from %g to %g", where, name, key, r.lo, r.hi)
				}
			}
		}
		if c, ok := obj["color"]; ok && name == "clouds" {
			checkColour(where+".clouds.color", c, rep)
		}
	}
	if v, ok := box["image"]; ok {
		var img string
		if json.Unmarshal(v, &img) != nil {
			rep.addf("%s.image must be a string", where)
		} else if img != "" {
			checkSkyImage(root, where+".image", img, rep)
		}
	}
	if v, ok := box["cubemap"]; ok {
		var faces []string
		if json.Unmarshal(v, &faces) != nil || len(faces) != 6 {
			rep.addf("%s.cubemap must list six images: +X -X +Y -Y +Z -Z", where)
			return
		}
		for i, f := range faces {
			checkSkyImage(root, fmt.Sprintf("%s.cubemap[%d]", where, i), f, rep)
		}
	}
}

// checkSkyImage checks a sky image in the space folder against the
// client's caps (SpaceEnvironment MAX_SKY_SIDE and MAX_SKY_BYTES): it must
// exist, fit in 32 MB and, for PNG and JPEG, be at most 8192 px a side.
func checkSkyImage(root *os.Root, field, ref string, rep *Report) {
	p, err := localPath(ref)
	if err != nil {
		if !isAbsoluteURL(ref) {
			rep.addf("%s %q: %v", field, ref, err)
		}
		return
	}
	f, err := root.Open(p)
	if err != nil {
		rep.addf("%s %q: %v", field, ref, cleanErr(err))
		return
	}
	defer f.Close()
	if st, err := f.Stat(); err == nil && st.Size() > MaxSkyBytes {
		rep.addf("%s %q is %d bytes; skies are at most %d", field, ref, st.Size(), MaxSkyBytes)
		return
	}
	if cfg, _, err := image.DecodeConfig(f); err == nil && max(cfg.Width, cfg.Height) > MaxSkySide {
		rep.addf("%s %q is %dx%d; skies are at most %d px a side", field, ref, cfg.Width, cfg.Height, MaxSkySide)
	}
}

// The client's sky image caps.
const (
	MaxSkyBytes = 32 << 20
	MaxSkySide  = 8192
)

func checkColour(field string, v json.RawMessage, rep *Report) {
	var s string
	if json.Unmarshal(v, &s) != nil || !colourRE.MatchString(s) {
		rep.addf("%s must be a colour like #ff5fa2", field)
	}
}

// checkLocalFile checks that a relative URL names a file in the space
// folder; absolute URLs are the client's to check against assetOrigins.
func checkLocalFile(root *os.Root, field, ref string, rep *Report) {
	p, err := localPath(ref)
	if err != nil {
		if isAbsoluteURL(ref) {
			return
		}
		rep.addf("%s %q: %v", field, ref, err)
		return
	}
	if _, err := root.Stat(p); err != nil {
		rep.addf("%s %q: %v", field, ref, cleanErr(err))
	}
}

func number(v json.RawMessage) (float64, bool) {
	var n float64
	if json.Unmarshal(v, &n) != nil || math.IsNaN(n) || math.IsInf(n, 0) {
		return 0, false
	}
	return n, true
}

// isAbsoluteURL reports an https URL on another origin (assetOrigins).
func isAbsoluteURL(ref string) bool {
	u, err := url.Parse(ref)
	return err == nil && u.Scheme == "https" && u.Host != ""
}
