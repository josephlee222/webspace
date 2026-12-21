package main

import (
	"flag"
	"fmt"
	"io"
	"os"
	"path/filepath"

	"github.com/josephlee222/webspace/server/internal/voxbuild"
)

// pictureCmd is `wsd picture`: .vox models drawn as small isometric PNGs,
// the way a build draws blueprints. The editor's stamps and templates get
// their pictures from it.
func pictureCmd(args []string, stdout, stderr io.Writer) int {
	fl := flag.NewFlagSet("picture", flag.ContinueOnError)
	fl.SetOutput(stderr)
	var pic voxbuild.Picture
	fl.IntVar(&pic.Size, "size", voxbuild.ThumbSize, "pixels, square")
	fl.Float64Var(&pic.Fill, "fill", 0, "let the model's longer side fill this share of the picture (0.84); 0 draws whole pixels a cube with a margin")
	fl.IntVar(&pic.Cubes, "cubes", 0, "draw a model more than this many cubes across (x + z) in bigger blocks; 0 draws every cube")
	check := fl.Bool("check", false, "write nothing; fail when a picture is missing or out of date")
	fl.Usage = func() {
		fmt.Fprintln(stderr, "wsd picture [flags] MODEL.vox OUT.png [MODEL.vox OUT.png ...]\n"+
			"wsd picture [--check] SPACE...   (blueprints/*.vox into blueprints/thumbs)")
		fl.PrintDefaults()
	}
	if err := fl.Parse(args); err != nil {
		return 2
	}
	args = fl.Args()
	if len(args) == 0 {
		fl.Usage()
		return 2
	}
	stale := 0
	changed := func(path string) {
		if *check {
			stale++
			fmt.Fprintf(stderr, "%s is out of date\n", path)
		} else {
			fmt.Fprintf(stdout, "wrote %s\n", path)
		}
	}
	for len(args) > 0 {
		if info, err := os.Stat(args[0]); err == nil && info.IsDir() {
			made, err := voxbuild.Thumbnails(args[0], *check)
			if err != nil {
				fmt.Fprintf(stderr, "%s: %v\n", args[0], err)
				return 1
			}
			for _, rel := range made {
				changed(filepath.Join(args[0], filepath.FromSlash(rel)))
			}
			args = args[1:]
			continue
		}
		if len(args) < 2 {
			fmt.Fprintf(stderr, "wsd picture: %s needs a picture file after it\n", args[0])
			return 2
		}
		wrote, err := pic.Write(args[0], args[1], *check)
		if err != nil {
			fmt.Fprintf(stderr, "wsd picture: %v\n", err)
			return 1
		}
		if wrote {
			changed(args[1])
		}
		args = args[2:]
	}
	if stale > 0 {
		return 1
	}
	return 0
}
