package space

import (
	"bytes"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path"
	"sort"
	"strings"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/gltfstat"
	"github.com/josephlee222/webspace/server/internal/logic"
)

// checkLogic loads the space's logic (space.json "logic" plus the
// server-only logic/rules.json) and reports its problems.
func checkLogic(root *os.Root, m *Manifest, rep *Report) {
	p, problems := loadLogic(root, m)
	for _, pr := range problems {
		rep.addf("logic: %s", pr)
	}
	if p != nil && m.Logic != "" {
		rep.Notes = append(rep.Notes, "logic: "+p.Summary())
		checkPanes(root, p, rep)
		checkPortals(p, rep)
		checkNpcFiles(root, p, rep)
		checkSetFiles(root, p, rep)
		for _, n := range p.CanvasNotes() {
			rep.Notes = append(rep.Notes, "logic: "+n)
		}
	}
}

// checkSetFiles reads every prop set model (v0.3 M18): a .glb of at most
// logic.MaxSetModelMB and logic.MaxSetModelTriangles, since apps draw it
// once for each item.
func checkSetFiles(root *os.Root, p *logic.Program, rep *Report) {
	for _, name := range sortedNames(p.Public.Sets) {
		s := p.Public.Sets[name]
		most := int64(0)
		for _, m := range sortedNames(s.Models) {
			label := fmt.Sprintf("logic: sets.%s.models.%s %q", name, m, s.Models[m])
			data, err := readLimited(root, s.Models[m], logic.MaxSetModelMB<<20)
			if err != nil {
				rep.addf("%s: %v", label, err)
				continue
			}
			st, err := gltfstat.Read(bytes.NewReader(data), int64(len(data)))
			if err != nil {
				rep.addf("%s: %v", label, err)
				continue
			}
			if st.Triangles > logic.MaxSetModelTriangles {
				rep.addf("%s: %d triangles, limit %d (it is drawn once for every item)", label, st.Triangles,
					logic.MaxSetModelTriangles)
			}
			most = max(most, st.Triangles)
		}
		rep.Notes = append(rep.Notes, fmt.Sprintf("logic: set %s: %d items, at most %d triangles", name,
			len(s.Points()), most*int64(len(s.Points()))))
	}
}

// checkNpcFiles reads the avatar and model files NPCs name, against the
// app's avatar budget (a phone draws up to 16 of them).
func checkNpcFiles(root *os.Root, p *logic.Program, rep *Report) {
	for _, name := range sortedNames(p.Public.Npcs) {
		d := p.Public.Npcs[name]
		file, model := d.Avatar, false
		if d.Model != "" {
			file, model = d.Model, true
		}
		if file == "" || strings.HasPrefix(file, "builtin:") {
			continue
		}
		label := fmt.Sprintf("logic: npcs.%s %q", name, file)
		data, err := readLimited(root, file, gltfstat.DefaultAvatarBudget.Bytes)
		if err != nil {
			rep.addf("%s: %v", label, err)
			continue
		}
		st, err := gltfstat.ReadAvatar(bytes.NewReader(data), int64(len(data)), gltfstat.DefaultAvatarBudget)
		if err != nil {
			rep.addf("%s: %v", label, err)
			continue
		}
		problem := st.Problem()
		if model && !st.Skinned {
			problem = "" // a creature may move by node animation alone
			if over := st.Over(); len(over) > 0 {
				problem = fmt.Sprintf("%s is %d, limit %d", over[0].Key, over[0].Value, over[0].Limit)
			}
		}
		if problem != "" {
			rep.addf("%s: %s", label, problem)
		}
	}
	if n := p.NavPoints(); n > 0 {
		rep.Notes = append(rep.Notes, fmt.Sprintf("logic: nav graph of %d points", n))
	}
}

// checkPortals makes sure every portal logic.json names is a portal node of
// the scene (once a scene could be read).
func checkPortals(p *logic.Program, rep *Report) {
	if rep.links == nil {
		return
	}
	for _, name := range sortedNames(p.Public.Portals) {
		if node := p.Public.Portals[name].NodeOf(name); !rep.links[node] {
			rep.addf("logic: portals.%s: the scene has no portal node %q (an OMI_link or ws:link node)", name, node)
		}
	}
}

// checkPanes checks every pane document logic.json names (apps download
// and draw them; the room never reads them).
func checkPanes(root *os.Root, p *logic.Program, rep *Report) {
	pixels := 0
	defer func() {
		if pixels > logic.MaxPanePixels {
			rep.addf("logic: the panes draw to %.1f M pixels together, more than %d M (fewer panes, or a lower pixels_per_metre)",
				float64(pixels)/(1<<20), logic.MaxPanePixels>>20)
		}
	}()
	for _, name := range sortedNames(p.Public.Panes) {
		doc := p.Public.Panes[name].Document
		if doc == "" {
			rep.addf("logic: panes.%s has no document, so apps have nothing to draw", name)
			continue
		}
		label := fmt.Sprintf("logic: panes.%s document %q", name, doc)
		data, err := readLimited(root, doc, contract.MaxPaneBytes)
		if err != nil {
			rep.addf("%s: %v", label, err)
			continue
		}
		info, problems := logic.CheckPaneDocument(data)
		for _, pr := range problems {
			rep.addf("%s: %s", label, pr)
		}
		if info == nil {
			continue
		}
		pixels += info.Texture[0] * info.Texture[1]
		for _, t := range info.Timers {
			if !p.HasTimer(t) {
				rep.addf("%s: countdown %q is not a timer in logic/rules.json", label, t)
			}
		}
		rep.Notes = append(rep.Notes, fmt.Sprintf("pane %s: %d blocks, %.4g x %.4g m", name, info.Blocks, info.Width, info.Height))
		for _, n := range info.Notes {
			rep.Notes = append(rep.Notes, fmt.Sprintf("pane %s: %s", name, n))
		}
	}
}

func sortedNames[V any](m map[string]V) []string {
	out := make([]string, 0, len(m))
	for k := range m {
		out = append(out, k)
	}
	sort.Strings(out)
	return out
}

// readLimited reads a file of the space, refusing it past max bytes.
func readLimited(root *os.Root, name string, max int64) ([]byte, error) {
	lp, err := localPath(name)
	if err != nil {
		return nil, err
	}
	f, err := root.Open(lp)
	if err != nil {
		if errors.Is(err, fs.ErrNotExist) {
			return nil, errors.New("file not found")
		}
		return nil, err
	}
	defer f.Close()
	data, err := io.ReadAll(io.LimitReader(f, max+1))
	if err != nil {
		return nil, err
	}
	if int64(len(data)) > max {
		return nil, fmt.Errorf("larger than %d bytes", max)
	}
	return data, nil
}

func loadLogic(root *os.Root, m *Manifest) (*logic.Program, []string) {
	pub := ""
	if m.Logic != "" {
		lp, err := localPath(m.Logic)
		if err != nil {
			return nil, []string{fmt.Sprintf("%q %v", m.Logic, err)}
		}
		if lp == logic.RulesDir || strings.HasPrefix(strings.ToLower(lp), logic.RulesDir+"/") {
			return nil, []string{fmt.Sprintf("%q is in the server-only logic/ folder; put logic.json next to space.json", m.Logic)}
		}
		if path.Ext(lp) != ".json" {
			return nil, []string{fmt.Sprintf("%q must be a .json file", m.Logic)}
		}
		pub = lp
	} else if _, err := root.Stat(logic.RulesDir); errors.Is(err, fs.ErrNotExist) {
		return nil, nil // no logic at all
	}
	return logic.Load(root.FS(), pub)
}

// LoadLogic reads the logic of the space folder dir. The Program is nil
// when the space has no logic or its files have problems (listed).
func LoadLogic(dir string) (*logic.Program, []string, error) {
	root, err := os.OpenRoot(dir)
	if err != nil {
		return nil, nil, err
	}
	defer root.Close()
	m, err := readManifest(root)
	if err != nil {
		return nil, nil, fmt.Errorf("%s: %v", ManifestName, err)
	}
	p, problems := loadLogic(root, m)
	return p, problems, nil
}
