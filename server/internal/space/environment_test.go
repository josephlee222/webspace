package space

import (
	"strings"
	"testing"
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
