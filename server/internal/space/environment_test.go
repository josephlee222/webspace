package space

import (
	"bytes"
	"image"
	"image/png"
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/contract"
)

func envSpace(t *testing.T, env string, files map[string][]byte) *Report {
	t.Helper()
	if files == nil {
		files = map[string][]byte{}
	}
	files["s.glb"] = glb(48)
	return mustValidate(t, writeSpace(t, `{"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"environment":`+env+`}`, files))
}

func TestEnvironmentLook(t *testing.T) {
	rep := envSpace(t, `{
		"gravity": -9.81, "accent": "#FF5FA2", "sky": "sky.png", "edges": "crisp",
		"sky_colors": {"top": "#7ab8ff", "horizon": "#ffe6c7", "ground": "#6a8f5a"},
		"sun": {"yaw": -30, "elevation": 55, "color": "#fff1d6", "energy": 1.2, "shadows": true},
		"ambient": {"color": "#c9d8ff", "energy": 0.6},
		"fog": {"color": "#dfe9ff", "density": 0.004},
		"weather": {"rain": 0.4, "wet": 0.8, "wind": 6, "wind_yaw": 30},
		"future": {"anything": 1}
	}`, map[string][]byte{"sky.png": []byte("png")})
	if !rep.OK() {
		t.Fatalf("problems: %q", rep.Problems)
	}
	if len(rep.Notes) != 0 {
		t.Errorf("notes: %q", rep.Notes)
	}
}

func TestEnvironmentProblems(t *testing.T) {
	cases := []struct{ name, env, want string }{
		{"not an object", `[]`, "environment must be an object"},
		{"gravity", `{"gravity": "down"}`, "environment.gravity"},
		{"gravity range", `{"gravity": 5000}`, "environment.gravity"},
		{"accent", `{"accent": "pink"}`, "environment.accent must be a colour"},
		{"sky missing", `{"sky": "sky.png"}`, `environment.sky "sky.png"`},
		{"sky escape", `{"sky": "../sky.png"}`, "outside the space folder"},
		{"sky type", `{"sky": 3}`, "environment.sky must be a string"},
		{"edges type", `{"edges": true}`, "environment.edges must be a string"},
		{"sky_colors type", `{"sky_colors": "#fff"}`, "environment.sky_colors must be an object"},
		{"sky colour", `{"sky_colors": {"top": "#12345"}}`, "environment.sky_colors.top must be a colour"},
		{"sun elevation", `{"sun": {"elevation": 120}}`, "environment.sun.elevation must be a number from 0 to 90"},
		{"sun yaw type", `{"sun": {"yaw": "east"}}`, "environment.sun.yaw"},
		{"sun shadows", `{"sun": {"shadows": "yes"}}`, "environment.sun.shadows must be true or false"},
		{"ambient energy", `{"ambient": {"energy": -1}}`, "environment.ambient.energy"},
		{"fog density", `{"fog": {"density": 2}}`, "environment.fog.density must be a number from 0 to 1"},
		{"weather type", `{"weather": "rain"}`, "environment.weather must be an object"},
		{"rain", `{"weather": {"rain": 2}}`, "environment.weather.rain must be a number from 0 to 1"},
		{"wind", `{"weather": {"wind": 50}}`, "environment.weather.wind must be a number from 0 to 30"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			rep := envSpace(t, c.env, nil)
			if rep.OK() {
				t.Fatal("expected problems")
			}
			wantProblem(t, rep, c.want)
		})
	}
}

func TestEnvironmentUnknownEdgesIsANote(t *testing.T) {
	rep := envSpace(t, `{"edges": "soft"}`, nil)
	if !rep.OK() {
		t.Fatalf("problems: %q", rep.Problems)
	}
	if len(rep.Notes) != 1 || !strings.Contains(rep.Notes[0], `"soft"`) {
		t.Errorf("notes: %q", rep.Notes)
	}
}

func TestEnvironmentSkyOnAnotherOrigin(t *testing.T) {
	if rep := envSpace(t, `{"sky": "https://cdn.example.com/sky.ktx2"}`, nil); !rep.OK() {
		t.Fatalf("problems: %q", rep.Problems)
	}
}

func pngOf(w, h int) []byte {
	var b bytes.Buffer
	if err := png.Encode(&b, image.NewGray(image.Rect(0, 0, w, h))); err != nil {
		panic(err)
	}
	return b.Bytes()
}

func TestEnvironmentSkybox(t *testing.T) {
	faces := map[string][]byte{}
	for _, f := range []string{"px", "nx", "py", "ny", "pz", "nz"} {
		faces["sky/"+f+".png"] = pngOf(4, 4)
	}
	faces["pano.png"] = pngOf(8, 4)
	rep := envSpace(t, `{"sky": "pano.png", "skybox": {
		"preset": "pastel", "horizon": "city", "skyline": "megacity",
		"clouds": {"cover": 0.4, "speed": 2, "color": "#ffffff"},
		"time": {"hour": 17.5, "cycle_minutes": 30},
		"image": "pano.png",
		"cubemap": ["sky/px.png", "sky/nx.png", "sky/py.png", "sky/ny.png", "sky/pz.png", "sky/nz.png"],
		"future": true
	}}`, faces)
	if !rep.OK() {
		t.Fatalf("problems: %q", rep.Problems)
	}
	if len(rep.Notes) != 0 {
		t.Errorf("notes: %q", rep.Notes)
	}
}

func TestEnvironmentSkyboxUnknownNamesAreNotes(t *testing.T) {
	rep := envSpace(t, `{"skybox": {"preset": "aurora", "horizon": "mountains"}}`, nil)
	if !rep.OK() {
		t.Fatalf("problems: %q", rep.Problems)
	}
	if len(rep.Notes) != 2 || !strings.Contains(rep.Notes[0], `"aurora"`) || !strings.Contains(rep.Notes[1], `"mountains"`) {
		t.Errorf("notes: %q", rep.Notes)
	}
}

func TestEnvironmentSkyboxProblems(t *testing.T) {
	cases := []struct{ name, env, want string }{
		{"not an object", `{"skybox": "day"}`, "environment.skybox must be an object"},
		{"preset type", `{"skybox": {"preset": 3}}`, "environment.skybox.preset must be a string"},
		{"cover", `{"skybox": {"clouds": {"cover": 2}}}`, "environment.skybox.clouds.cover must be a number from 0 to 1"},
		{"cloud colour", `{"skybox": {"clouds": {"color": "white"}}}`, "environment.skybox.clouds.color must be a colour"},
		{"hour", `{"skybox": {"time": {"hour": 25}}}`, "environment.skybox.time.hour must be a number from 0 to 24"},
		{"time type", `{"skybox": {"time": 12}}`, "environment.skybox.time must be an object"},
		{"image missing", `{"skybox": {"image": "nope.png"}}`, `environment.skybox.image "nope.png"`},
		{"five faces", `{"skybox": {"cubemap": ["a", "b", "c", "d", "e"]}}`, "must list six images"},
		{"face missing", `{"skybox": {"cubemap": ["a", "b", "c", "d", "e", "f"]}}`, `environment.skybox.cubemap[0] "a"`},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			rep := envSpace(t, c.env, nil)
			if rep.OK() {
				t.Fatal("expected problems")
			}
			wantProblem(t, rep, c.want)
		})
	}
}

func TestEnvironmentSkyImageTooLarge(t *testing.T) {
	rep := envSpace(t, `{"skybox": {"image": "big.png"}}`, map[string][]byte{"big.png": pngOf(contract.MaxSkySide+1, 1)})
	wantProblem(t, rep, "skies are at most 8192 px a side")
}
