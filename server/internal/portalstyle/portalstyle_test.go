package portalstyle

import (
	"encoding/json"
	"os"
	"path/filepath"
	"slices"
	"sort"
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/contract"
)

func TestGoodStylePasses(t *testing.T) {
	r := Check(json.RawMessage(`{"frame":"arch","surface":"swirl","particles":"sparkles","sound":"chimes",
		"enter_sound":"portal/in.ogg","transition":"warp","arrive":"sparkle","color":"#8fb6ff","label":"Gallery",
		"texture":"portal/./sky.png","scroll":[0.1,-0.5]}`))
	if len(r.Problems) != 0 || len(r.Notes) != 0 {
		t.Fatalf("problems %q notes %q", r.Problems, r.Notes)
	}
	want := []File{{"enter_sound", "portal/in.ogg"}, {"texture", "portal/sky.png"}}
	if !slices.Equal(r.Files, want) {
		t.Errorf("files %v", r.Files)
	}
}

func TestBadValuesAreProblems(t *testing.T) {
	cases := map[string]string{
		`[]`:                 "must be an object",
		`{"frame":"tunnel"}`: `frame "tunnel" is not one of`,
		`{"color":"blue"}`:   `color "blue" must look like`,
		`{"label":"` + strings.Repeat("x", 49) + `"}`: "label is 49 characters",
		`{"texture":"../x.png"}`:                      "inside the space folder",
		`{"texture":"a.gif"}`:                         ".png, .jpg or .ktx2",
		`{"sound":"https://x/y.ogg"}`:                 "inside the space folder",
		`{"sound":"drums"}`:                           "neither a built-in sound",
		`{"scroll":[9,0]}`:                            "within ±4",
		`{"scroll":[1]}`:                              "two numbers",
		`{"particles":3}`:                             "particles must be text",
	}
	for in, want := range cases {
		r := Check(json.RawMessage(in))
		if len(r.Problems) != 1 || !strings.Contains(r.Problems[0], want) {
			t.Errorf("%s: problems %q, want %q", in, r.Problems, want)
		}
	}
}

// Blender custom properties are text: a style may be JSON in a string.
func TestStyleAsText(t *testing.T) {
	r := Check(json.RawMessage(`"{\"frame\":\"ring\",\"color\":\"#5b9cff\"}"`))
	if len(r.Problems) != 0 {
		t.Fatalf("problems %q", r.Problems)
	}
	for in, want := range map[string]string{`"arch"`: "must be an object", `"{\"frame\":\"hoop\"}"`: `frame "hoop"`} {
		if r := Check(json.RawMessage(in)); len(r.Problems) != 1 || !strings.Contains(r.Problems[0], want) {
			t.Errorf("%s: problems %q, want %q", in, r.Problems, want)
		}
	}
}

func TestUnknownKeysAreNotes(t *testing.T) {
	r := Check(json.RawMessage(`{"glow":"lots"}`))
	if len(r.Problems) != 0 || len(r.Notes) != 1 {
		t.Fatalf("problems %q notes %q", r.Problems, r.Notes)
	}
}

// The schema for authors' editors lists the same keys and values.
func TestSchemaMatches(t *testing.T) {
	b, err := os.ReadFile(filepath.Join("..", "..", "..", "docs", "schemas", "portal-style.schema.json"))
	if err != nil {
		t.Fatal(err)
	}
	var s struct {
		Properties map[string]struct {
			Enum []string `json:"enum"`
		} `json:"properties"`
	}
	if err := json.Unmarshal(b, &s); err != nil {
		t.Fatal(err)
	}
	var keys []string
	for k := range s.Properties {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	if !slices.Equal(keys, Keys()) {
		t.Errorf("schema keys %v, Go %v", keys, Keys())
	}
	for key, want := range map[string][]string{"frame": contract.PortalFrames, "surface": contract.PortalSurfaces, "particles": contract.PortalParticles,
		"transition": contract.PortalTransitions, "arrive": contract.PortalArrives} {
		if !slices.Equal(s.Properties[key].Enum, want) {
			t.Errorf("%s: schema %v, Go %v", key, s.Properties[key].Enum, want)
		}
	}
}
