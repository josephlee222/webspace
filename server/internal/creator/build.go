package creator

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"strings"
	"time"

	"github.com/josephlee222/webspace/server/internal/space"
	"github.com/josephlee222/webspace/server/internal/voxbuild"
)

// Build limits: one build at a time per server, each in its own process at
// low priority, stopped after BuildTimeout, its Go heap held near
// BuildMemory (GOMEMLIMIT). The Coolify host is 4 shared cores, and rooms
// come first.
const (
	BuildTimeout = 60 * time.Second
	BuildMemory  = 1 << 30
	maxReport    = 1 << 20
)

// Budget is one measured scene file against its device tier.
type Budget struct {
	Label        string   `json:"label"`
	Tier         string   `json:"tier"`
	Bytes        int64    `json:"bytes"`
	Triangles    int64    `json:"triangles"`
	DrawCalls    int      `json:"draw_calls"`
	TextureBytes int64    `json:"texture_bytes"`
	Over         []string `json:"over,omitempty"`
}

// Report is what a draft build found: the problems that stop a publish,
// notes that don't, the budgets, the oldest app the space lets in, and
// what the new rules do to saved data.
type Report struct {
	OK       bool     `json:"ok"`
	Problems []string `json:"problems"`
	Notes    []string `json:"notes,omitempty"`
	Budgets  []Budget `json:"budgets,omitempty"`
	Title    string   `json:"title,omitempty"`
	MinApp   string   `json:"min_app,omitempty"`
	Bytes    int64    `json:"bytes"` // the build, what visitors download at most
	Saved    []string `json:"saved,omitempty"`
	Seconds  float64  `json:"seconds"`
}

func failed(format string, a ...any) *Report {
	return &Report{Problems: []string{fmt.Sprintf(format, a...)}}
}

// BuildInto builds the voxel space source src into the empty folder out,
// with the files the space serves, and checks it like wsd validate. It is
// what the build worker's child process runs (`wsd creator-build`).
func BuildInto(src, out string) *Report {
	start := time.Now()
	rep := buildInto(src, out)
	rep.OK = len(rep.Problems) == 0
	rep.Seconds = time.Since(start).Seconds()
	if rep.Problems == nil {
		rep.Problems = []string{}
	}
	return rep
}

func buildInto(src, out string) *Report {
	sp, err := voxbuild.Build(src)
	if err != nil {
		return failed("%s", strings.TrimPrefix(err.Error(), src+": "))
	}
	if len(sp.Districts) > 0 {
		// Streaming is for big generated spaces: an uploaded one stays within
		// 128 m and loads whole, and its build stays small.
		return failed("districts: spaces published from the app load whole (leave out districts)")
	}
	if _, err := sp.CopySource(out, false); err != nil {
		return failed("copying the source: %v", err)
	}
	if _, err := sp.Write(out, false); err != nil {
		rep := &Report{}
		for _, l := range strings.Split(strings.TrimSpace(err.Error()), "\n") {
			rep.Problems = append(rep.Problems, l)
		}
		return rep
	}
	v, err := space.Validate(out)
	if err != nil {
		return failed("%v", err)
	}
	rep := &Report{Problems: v.Problems, Notes: v.Notes}
	if v.Manifest != nil {
		rep.Title = v.Manifest.Title
	}
	for _, b := range v.Budgets {
		rep.Budgets = append(rep.Budgets, Budget{Label: b.Label, Tier: b.Tier.Name, Bytes: b.Bytes,
			Triangles: b.Stats.Triangles, DrawCalls: b.Stats.DrawCalls, TextureBytes: b.Stats.TextureBytes, Over: b.Over()})
	}
	if p, problems, err := space.LoadLogic(out); err == nil && len(problems) == 0 && p != nil && p.Public != nil {
		rep.MinApp = p.Public.MinApp
	}
	rep.Bytes = dirBytes(out)
	return rep
}

func dirBytes(dir string) int64 {
	var n int64
	_ = walkFiles(dir, func(_ string, size int64) { n += size })
	return n
}

// Builder builds a source folder into an empty folder.
type Builder interface {
	Build(ctx context.Context, src, out string) (*Report, error)
}

// BuilderFunc adapts a function to Builder.
type BuilderFunc func(ctx context.Context, src, out string) (*Report, error)

// Build implements Builder.
func (f BuilderFunc) Build(ctx context.Context, src, out string) (*Report, error) {
	return f(ctx, src, out)
}

// InProcess builds in wsd's own process: for tests and `wsd creator` tools.
var InProcess = BuilderFunc(func(_ context.Context, src, out string) (*Report, error) {
	return BuildInto(src, out), nil
})

// ExecBuilder runs `<Path> creator-build SRC OUT` (wsd itself) as a child
// process: a build that runs away is stopped without touching the rooms.
type ExecBuilder struct {
	Path    string        // wsd's executable
	Timeout time.Duration // 0: BuildTimeout
}

// Build implements Builder.
func (b ExecBuilder) Build(ctx context.Context, src, out string) (*Report, error) {
	timeout := b.Timeout
	if timeout <= 0 {
		timeout = BuildTimeout
	}
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	cmd := exec.CommandContext(ctx, b.Path, "creator-build", src, out)
	cmd.Env = append(os.Environ(), fmt.Sprintf("GOMEMLIMIT=%dB", BuildMemory), "GOMAXPROCS=2")
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &limited{w: &stdout, n: maxReport}
	cmd.Stderr = &limited{w: &stderr, n: 64 << 10}
	lowPriority(cmd)
	err := cmd.Start()
	if err == nil {
		afterStart(cmd)
		err = cmd.Wait()
	}
	if errors.Is(ctx.Err(), context.DeadlineExceeded) {
		return failed("the build took longer than %s; make the space smaller", timeout), nil
	}
	var rep Report
	if jerr := json.Unmarshal(stdout.Bytes(), &rep); err != nil && stdout.Len() == 0 || jerr != nil {
		msg := strings.TrimSpace(stderr.String())
		if msg == "" && err != nil {
			msg = err.Error()
		}
		return nil, fmt.Errorf("the build stopped: %s", trim(msg))
	}
	return &rep, nil
}

// limited keeps the first n bytes written and drops the rest.
type limited struct {
	w io.Writer
	n int
}

func (l *limited) Write(p []byte) (int, error) {
	if l.n > 0 {
		k := min(len(p), l.n)
		l.w.Write(p[:k])
		l.n -= k
	}
	return len(p), nil
}
