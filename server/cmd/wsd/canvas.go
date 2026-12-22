package main

import (
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path"
	"path/filepath"
	"strconv"
	"time"

	"github.com/josephlee222/webspace/server/internal/atomicfile"
	"github.com/josephlee222/webspace/server/internal/config"
	"github.com/josephlee222/webspace/server/internal/logic"
	"github.com/josephlee222/webspace/server/internal/saved"
	"github.com/josephlee222/webspace/server/internal/voxfile"
)

// wsd data canvas: saved build canvases and slots (0.4.0 M20.12).

const canvasUsage = `usage: wsd data canvas list SPACE
       wsd data canvas export SPACE NAME FILE.vox [--slot] [--canvas NAME]
       wsd data canvas clear SPACE NAME [--slot] --yes
NAME is a saved canvas, or with --slot a slot. export writes a MagicaVoxel
file with the canvas's palette (a slot's from --canvas NAME) when the
space's files are found through the config, else a grey ramp.
`

func dataCanvas(d *saved.Data, cfg *config.Config, rest []string, flags map[string]string, stdout, stderr io.Writer) int {
	if len(rest) < 2 {
		fmt.Fprint(stderr, canvasUsage)
		return 2
	}
	sub, space := rest[0], rest[1]
	kind := "canvas"
	if flags["slot"] != "" {
		kind = "slot"
	}
	var err error
	switch {
	case sub == "list" && len(rest) == 2:
		err = canvasList(d, space, stdout)
	case sub == "export" && len(rest) == 4:
		err = canvasExport(d, cfg, space, kind, rest[2], rest[3], flags["canvas"])
		if err == nil {
			fmt.Fprintf(stdout, "wrote %s\n", rest[3])
		}
	case sub == "clear" && len(rest) == 3:
		if flags["yes"] == "" {
			fmt.Fprintln(stderr, "wsd data: clear deletes the saved build for good; add --yes (export it first if you may want it back)")
			return 2
		}
		if err = d.ClearCanvas(space, kind, rest[2]); err == nil {
			fmt.Fprintln(stdout, "cleared")
		}
	default:
		fmt.Fprint(stderr, canvasUsage)
		return 2
	}
	if err != nil {
		fmt.Fprintln(stderr, "wsd data:", err)
		return 1
	}
	return 0
}

func canvasList(d *saved.Data, space string, w io.Writer) error {
	list, err := d.Canvases(space)
	if err != nil {
		return err
	}
	if len(list) == 0 {
		fmt.Fprintln(w, "no saved canvases or slots")
		return nil
	}
	fmt.Fprintf(w, "%-6s %-32s %-10s %7s %-12s %-16s %8s\n", "KIND", "NAME", "SIZE", "BLOCKS", "OWNER", "SAVED (UTC)", "BYTES")
	for _, c := range list {
		size := fmt.Sprintf("%dx%dx%d", c.Size[0], c.Size[1], c.Size[2])
		at := ""
		if c.SavedAt != 0 {
			at = unixUTC(c.SavedAt)
		}
		fmt.Fprintf(w, "%-6s %-32s %-10s %7d %-12s %-16s %8s\n", c.Kind, c.Name, size, c.Count, c.Owner, at,
			humanBytes(int64(c.Bytes)))
	}
	return nil
}

// canvasExport writes a saved canvas or slot as a .vox, the way the voxel
// kit lays out canvases: x stays, the canvas's y (up) is the file's z, and
// its z runs along the file's -y.
func canvasExport(d *saved.Data, cfg *config.Config, space, kind, name, file, paletteOf string) error {
	cells, size, err := d.CanvasCells(space, kind, name)
	if err != nil {
		return err
	}
	if paletteOf == "" && kind == "canvas" {
		paletteOf = name
	}
	w := &voxfile.World{Size: [3]int{size[0], size[2], size[1]}, Cells: make([]uint8, len(cells))}
	c := &logic.Canvas{Size: size}
	for y := range size[1] {
		for z := range size[2] {
			for x := range size[0] {
				w.Cells[x+w.Size[0]*((size[2]-1-z)+w.Size[1]*y)] = cells[c.Index(x, y, z)]
			}
		}
	}
	for i := range 255 {
		g := uint8(250 - i*200/254)
		w.Palette[i] = [4]uint8{g, g, g, 255}
	}
	for i, hex := range canvasPalette(cfg, space, paletteOf) {
		if v, err := strconv.ParseUint(hex[1:], 16, 32); err == nil && i < 255 {
			w.Palette[i] = [4]uint8{uint8(v >> 16), uint8(v >> 8), uint8(v), 255}
		}
	}
	return atomicfile.Write(file, func(out io.Writer) error {
		_, err := out.Write(voxfile.Write(w))
		return err
	})
}

// canvasPalette finds a canvas's colours in the space's logic.json, or nil.
func canvasPalette(cfg *config.Config, space, canvas string) []string {
	if canvas == "" {
		return nil
	}
	spaces, err := cfg.Resolve()
	if err != nil {
		return nil
	}
	for _, r := range spaces {
		if r.Path != space {
			continue
		}
		var sp struct {
			Logic string `json:"logic"`
		}
		raw, err := os.ReadFile(filepath.Join(r.Root, "space.json"))
		if err != nil || json.Unmarshal(raw, &sp) != nil || sp.Logic == "" {
			return nil
		}
		raw, err = os.ReadFile(filepath.Join(r.Root, filepath.FromSlash(path.Clean(sp.Logic))))
		if err != nil {
			return nil
		}
		pub, err := logic.ParsePublic(raw)
		if err != nil {
			return nil
		}
		def, ok := pub.Canvases[canvas]
		if !ok {
			return nil
		}
		var list []string
		var named string
		if json.Unmarshal(def.Palette, &named) == nil {
			return pub.Palettes[named]
		}
		if json.Unmarshal(def.Palette, &list) == nil {
			return list
		}
	}
	return nil
}

func unixUTC(sec int64) string { return time.Unix(sec, 0).UTC().Format("2006-01-02 15:04") }
