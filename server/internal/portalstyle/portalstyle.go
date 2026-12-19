// Package portalstyle checks portal styles (v0.3 M16): the "ws:portal_style"
// extras on an OMI_link node, written by voxspace portals[].style. The app
// draws what it knows and falls back to the plain pane, so a bad value never
// breaks a space; `wsd validate` reports it so authors see why.
//
// The allowed values are kept in step with docs/schemas/portal-style.schema.json
// and the app's PortalStyle by tests.
package portalstyle

import (
	"encoding/json"
	"fmt"
	"path"
	"regexp"
	"slices"
	"sort"
	"strings"
	"unicode/utf8"
)

// Extra is the glTF node extras key that holds a style.
const Extra = "ws:portal_style"

// Allowed values per key.
var (
	Frames      = []string{"none", "arch", "ring", "door", "gate"}
	Surfaces    = []string{"none", "clear", "swirl", "shimmer", "stars", "fire", "preview"}
	Particles   = []string{"none", "sparkles", "embers", "snow", "bubbles", "leaves"}
	Transitions = []string{"fade", "iris", "warp", "white", "ink"}
	Arrives     = []string{"none", "ring", "sparkle"}
	// Sounds are the built-in loops and EnterSounds the built-in one-shots;
	// either key also takes an .ogg file in the space folder.
	Sounds      = []string{"none", "chimes", "hum", "wind", "water"}
	EnterSounds = []string{"none", "whoosh", "bell", "pop"}
)

// Limits.
const (
	MaxLabelRunes = 48
	MaxPathBytes  = 256
	MaxScroll     = 4.0
	// MaxSoundBytes is the largest .ogg a style may name (checked by the
	// space validator, which can see the file).
	MaxSoundBytes = 512 << 10
)

// Keys lists every key a style may have, sorted.
func Keys() []string {
	k := []string{"frame", "surface", "texture", "scroll", "particles", "sound", "enter_sound", "transition",
		"arrive", "color", "label"}
	sort.Strings(k)
	return k
}

var colorRe = regexp.MustCompile(`^#[0-9a-fA-F]{6}$`)

// Result is what Check found: Problems an author must fix, Notes about keys
// this version does not know (a newer app may), and the files the style
// names (texture, .ogg sounds), relative to the scene's folder.
type Result struct {
	Problems []string
	Notes    []string
	Files    []File
}

// File is a file a style names.
type File struct {
	Key  string // "texture", "sound" or "enter_sound"
	Path string
}

// MaxText is the longest style written as JSON text (Blender custom
// properties are text).
const MaxText = 4096

// Check reads one style. raw is the JSON value of the Extra key: an object,
// or a string holding one.
func Check(raw json.RawMessage) Result {
	var r Result
	var text string
	if json.Unmarshal(raw, &text) == nil {
		if len(text) > MaxText {
			r.Problems = append(r.Problems, fmt.Sprintf("is %d bytes of text, at most %d", len(text), MaxText))
			return r
		}
		raw = json.RawMessage(text)
	}
	var m map[string]json.RawMessage
	if err := json.Unmarshal(raw, &m); err != nil || m == nil {
		r.Problems = append(r.Problems, "must be an object")
		return r
	}
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	for _, k := range keys {
		v := m[k]
		switch k {
		case "frame":
			r.enum(k, v, Frames)
		case "surface":
			r.enum(k, v, Surfaces)
		case "particles":
			r.enum(k, v, Particles)
		case "transition":
			r.enum(k, v, Transitions)
		case "arrive":
			r.enum(k, v, Arrives)
		case "sound":
			r.sound(k, v, Sounds)
		case "enter_sound":
			r.sound(k, v, EnterSounds)
		case "texture":
			if s, ok := r.str(k, v, MaxPathBytes); ok {
				if p, ok := r.file(k, s); ok {
					ext := strings.ToLower(path.Ext(p))
					if ext != ".png" && ext != ".jpg" && ext != ".jpeg" && ext != ".ktx2" {
						r.addf("texture %q must be a .png, .jpg or .ktx2 file", s)
					} else {
						r.Files = append(r.Files, File{Key: k, Path: p})
					}
				}
			}
		case "scroll":
			var xy []float64
			if err := json.Unmarshal(v, &xy); err != nil || len(xy) != 2 {
				r.addf("scroll must be two numbers [x, y]")
			} else if max(abs(xy[0]), abs(xy[1])) > MaxScroll {
				r.addf("scroll must stay within ±%g repeats a second", MaxScroll)
			}
		case "color":
			if s, ok := r.str(k, v, 7); ok && !colorRe.MatchString(s) {
				r.addf("color %q must look like #8fb6ff", s)
			}
		case "label":
			var s string
			if err := json.Unmarshal(v, &s); err != nil {
				r.addf("label must be text")
			} else if utf8.RuneCountInString(s) > MaxLabelRunes {
				r.addf("label is %d characters, at most %d", utf8.RuneCountInString(s), MaxLabelRunes)
			}
		default:
			r.Notes = append(r.Notes, fmt.Sprintf("unknown key %q is ignored by this version", k))
		}
	}
	return r
}

func (r *Result) addf(format string, a ...any) {
	r.Problems = append(r.Problems, fmt.Sprintf(format, a...))
}

func (r *Result) str(key string, v json.RawMessage, maxLen int) (string, bool) {
	var s string
	if err := json.Unmarshal(v, &s); err != nil {
		r.addf("%s must be text", key)
		return "", false
	}
	if len(s) > maxLen {
		r.addf("%s is too long (%d bytes, at most %d)", key, len(s), maxLen)
		return "", false
	}
	return s, true
}

func (r *Result) enum(key string, v json.RawMessage, allowed []string) {
	if s, ok := r.str(key, v, 32); ok && !slices.Contains(allowed, s) {
		r.addf("%s %q is not one of %s", key, s, strings.Join(allowed, ", "))
	}
}

// sound takes a built-in name or an .ogg file.
func (r *Result) sound(key string, v json.RawMessage, builtIn []string) {
	s, ok := r.str(key, v, MaxPathBytes)
	if !ok || slices.Contains(builtIn, s) {
		return
	}
	if !strings.EqualFold(path.Ext(s), ".ogg") {
		r.addf("%s %q is neither a built-in sound (%s) nor an .ogg file", key, s, strings.Join(builtIn, ", "))
		return
	}
	if p, ok := r.file(key, s); ok {
		r.Files = append(r.Files, File{Key: key, Path: p})
	}
}

// file cleans a relative path inside the space folder.
func (r *Result) file(key, s string) (string, bool) {
	p := path.Clean(s)
	if s == "" || path.IsAbs(s) || strings.Contains(s, "\\") || strings.Contains(s, "://") || p == ".." ||
		strings.HasPrefix(p, "../") {
		r.addf("%s %q must be a file inside the space folder", key, s)
		return "", false
	}
	return p, true
}

func abs(f float64) float64 {
	if f < 0 {
		return -f
	}
	return f
}
