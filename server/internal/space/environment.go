package space

import (
	"encoding/json"
	"fmt"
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
}

// EdgeStyles are the values of environment.edges the client knows.
var EdgeStyles = []string{"crisp", "smooth"}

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
