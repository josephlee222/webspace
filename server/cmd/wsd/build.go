package main

import (
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/josephlee222/webspace/server/internal/voxbuild"
)

// buildCmd is `wsd build`: voxel space sources (voxspace.json and .vox
// files, docs/voxel-spaces.md) built into what wsd serves, the same bytes
// as `python tools/build.py space --builder python` (build.py parity checks
// it), then checked like `wsd validate`.
func buildCmd(args []string, stdout, stderr io.Writer) int {
	fl := flag.NewFlagSet("build", flag.ContinueOnError)
	fl.SetOutput(stderr)
	check := fl.Bool("check", false, "fail when the committed space.json or logic files are out of date (scene.glb is still written)")
	out := fl.String("out", "", "build into this folder, with a copy of the files the space serves (default: the source folder)")
	var dirs []string
	for { // flags may come after the folders too (wsd build DIR --check)
		if err := fl.Parse(args); err != nil {
			return 2
		}
		if args = fl.Args(); len(args) == 0 {
			break
		}
		dirs, args = append(dirs, args[0]), args[1:]
	}
	if len(dirs) == 0 {
		fmt.Fprintln(stderr, "wsd build: give at least one voxel space source folder")
		return 2
	}
	if *out != "" && len(dirs) > 1 {
		fmt.Fprintln(stderr, "wsd build: --out takes one source folder")
		return 2
	}
	if *out != "" && *check {
		fmt.Fprintln(stderr, "wsd build: --check compares with the source folder; leave out --out")
		return 2
	}
	code := 0
	for _, dir := range dirs {
		if !buildOne(dir, *out, *check, stdout, stderr) {
			code = 1
		}
	}
	return code
}

func buildOne(dir, out string, check bool, stdout, stderr io.Writer) bool {
	start := time.Now()
	sp, err := voxbuild.Build(dir)
	if err != nil {
		fmt.Fprintf(stderr, "%s: %v\n", dir, err)
		return false
	}
	if sp.AutoColliders > 0 {
		fmt.Fprintf(stdout, "  %d collider boxes made from voxels\n", sp.AutoColliders)
	}
	target := dir
	if out != "" && !sameDir(out, dir) {
		if err := emptyOrBuilt(out); err != nil {
			fmt.Fprintf(stderr, "%s: --out %s: %v\n", dir, out, err)
			return false
		}
		if err := sp.CopySource(out); err != nil {
			fmt.Fprintf(stderr, "%s: copying the source: %v\n", dir, err)
			return false
		}
		target = out
	}
	res, err := sp.Write(target, check)
	if err != nil {
		fmt.Fprintln(stderr, err) // budget problems name the space, one per line
		return false
	}
	for _, l := range res.Lines {
		fmt.Fprintln(stdout, l)
	}
	if len(res.Stale) > 0 {
		fmt.Fprintf(stderr, "%s: stale %s; run wsd build %s (or python tools/build.py space %s) and commit it\n",
			sp.Name, strings.Join(res.Stale, ", "), dir, filepath.ToSlash(dir))
		return false
	}
	fmt.Fprintf(stdout, "  built in %s\n", time.Since(start).Round(time.Millisecond))
	return validateOne(target, stdout, stderr)
}

func sameDir(a, b string) bool {
	x, err1 := filepath.Abs(a)
	y, err2 := filepath.Abs(b)
	return err1 == nil && err2 == nil && filepath.Clean(x) == filepath.Clean(y)
}

// emptyOrBuilt refuses an --out folder that holds something other than an
// earlier build (a space.json), so a typo never mixes a build into
// unrelated files.
func emptyOrBuilt(dir string) error {
	entries, err := os.ReadDir(dir)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	} else if err != nil {
		return err
	}
	if len(entries) == 0 {
		return nil
	}
	if _, err := os.Stat(filepath.Join(dir, "space.json")); err == nil {
		return nil
	}
	return errors.New("the folder is not empty and holds no earlier build (space.json)")
}
