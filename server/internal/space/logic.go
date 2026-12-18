package space

import (
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path"
	"strings"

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
	}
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
