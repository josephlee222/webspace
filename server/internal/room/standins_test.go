package room

import (
	"math"
	"math/rand/v2"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	flatbuffers "github.com/google/flatbuffers/go"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/logic"
	"github.com/josephlee222/webspace/server/internal/space"
	"github.com/josephlee222/webspace/server/internal/voxbuild"
	"github.com/josephlee222/webspace/server/internal/voxfile"
	protogo "github.com/josephlee222/webspace/server/proto"
	"github.com/josephlee222/webspace/server/proto/wsproto"
)

// A lawn of 32 x 32 m with a wall across it (z 0 to 1) that has a gap at its
// east end, a zone behind the wall and coins and a button in front of it.
const tryGame = `{
  "format": "webspace-voxspace", "version": 10, "manifest": {"title": "Try me"},
  "layers": [{"name": "ground", "file": "voxels/ground.vox", "voxel": 0.5, "bounds": {"lo": [-16, -0.5, -16], "hi": [16, 3, 16]}, "collide": "auto"}],
  "spawns": [{"name": "start", "position": [0, 0, 8]}],
  "game": {
    "title": "Hold the back", "teams": [{"name": "Red", "colour": "#e5484d"}, {"name": "Blue", "colour": "#3e7bfa"}],
    "round": {"seconds": 60, "players": 3, "wait": 1}, "counters": [{"name": "rings", "title": "Rings"}],
    "rules": [
      {"when": {"on": "every", "seconds": 1}, "if": [{"is": "only_in", "zone": "back"}], "then": [{"do": "points", "who": "team", "by": 1}]},
      {"when": {"on": "press", "button": "bell"}, "then": [{"do": "counter", "counter": "rings", "change": "add", "by": 1}]}
    ]
  },
  "pieces": [
    {"kind": "team_start", "name": "red", "position": [-10, 0, 12], "settings": {"team": "team1"}},
    {"kind": "team_start", "name": "blue", "position": [10, 0, 12], "yaw": 90, "settings": {"team": "team2"}},
    {"kind": "zone", "name": "back", "position": [-8, 0, -8], "settings": {"width": 4}},
    {"kind": "pickup", "name": "coins", "position": [-4, 0, 4], "settings": {"respawn": 5, "more": [[4, 0, 4]]}},
    {"kind": "button", "name": "bell", "position": [0, 0, 5]}
  ]
}`

func inWall(p [3]float64) bool { return p[2] > 0 && p[2] < 1 && p[0] < 12 }

func buildTryGame(t *testing.T) (*logic.Program, map[string]Place) {
	t.Helper()
	dir := t.TempDir()
	if err := os.MkdirAll(filepath.Join(dir, "voxels"), 0o755); err != nil {
		t.Fatal(err)
	}
	w := &voxfile.World{Size: [3]int{64, 64, 7}, Corner: [3]int{-32, -32, -1}, Cells: make([]byte, 64*64*7)}
	for i := range w.Cells {
		// .vox is z up: x, then y (the space's -z), then z.
		x, y, z := i%64, i/64%64, i/(64*64)
		sz := -16 + float64(63-y)*0.5 + 0.25
		if z == 0 || (sz > 0 && sz < 1 && x < 56) {
			w.Cells[i] = 1
		}
	}
	w.Palette[0] = [4]uint8{92, 154, 72, 255}
	for name, data := range map[string][]byte{voxbuild.Source: []byte(tryGame), "voxels/ground.vox": voxfile.Write(w)} {
		if err := os.WriteFile(filepath.Join(dir, name), data, 0o644); err != nil {
			t.Fatal(err)
		}
	}
	sp, err := voxbuild.Build(dir)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := sp.Write(dir, false); err != nil {
		t.Fatal(err)
	}
	p, problems, err := space.LoadLogic(dir)
	if err != nil || len(problems) > 0 {
		t.Fatal(err, problems)
	}
	if p.NavPoints() == 0 {
		t.Fatal("a game got no walking graph")
	}
	spawns, first, err := space.Spawns(dir)
	if err != nil || first != "start" {
		t.Fatal(first, err)
	}
	places := map[string]Place{"": Place(spawns[first])}
	for n, s := range spawns {
		places[n] = Place(s)
	}
	return p, places
}

// TestStandInsPlayAGame: with one real person who stands still, two stand-ins
// start the rounds, go round the wall to the zone, score, take coins, press
// the button, and leave when the person does.
func TestStandInsPlayAGame(t *testing.T) {
	p, places := buildTryGame(t)
	sp := Space{Path: "/try~draft", MaxUsers: 4, Bounds: protogo.Bounds{Min: [3]float64{-64, -16, -64}, Max: [3]float64{64, 16, 64}}}
	now := time.Unix(1000, 0)
	m := newManager(t, Options{TickRate: 20, Logic: func(string) (*logic.Program, []string) { return p, nil },
		Places: func(string) map[string]Place { return places }})
	m.now = func() time.Time { return now }
	r := &Room{mgr: m, space: sp, instance: 1, seats: 1, b: flatbuffers.NewBuilder(4096), wantStandIns: 2,
		rnd: rand.New(rand.NewPCG(1, 2))}
	r.openLogic(now)
	c := newLogicFake(t, "ada")
	c.Protocol = CanvasProtocol
	r.join(c.Client)
	home := places[""]
	r.applyInput(c.Client, protogo.Input{Seq: 1, State: protogo.Avatar{Pos: protogo.QuantizePos(home.Pos, sp.Bounds)}}, now)

	held := 0.0 // the most points either team had
	names, sent, last := map[string]bool{}, 0, map[uint32][3]float64{}
	for range 20 * 240 {
		now = now.Add(50 * time.Millisecond)
		r.tickWork(m.opt)
		for len(c.Out()) > 0 {
			env, err := protogo.Decode(<-c.Out())
			if err != nil {
				t.Fatal(err)
			}
			if env.MessageType() == wsproto.MessageJoin {
				u, _ := protogo.ReadJoin(env)
				names[u.Name] = true
			}
		}
		scores, _ := r.engine.Full(c.id).Vars["game_scores"].List()
		for _, v := range scores {
			n, _ := v.Num()
			held = max(held, n)
		}
		for _, x := range r.clients {
			if x.standIn == nil {
				continue
			}
			if inWall(x.standIn.pos) {
				t.Fatalf("%s walked into the wall at %v", x.Name, x.standIn.pos)
			}
			if was, ok := last[x.id]; ok && far(was, x.standIn.pos) > 1 {
				sent++
			}
			last[x.id] = x.standIn.pos
		}
	}
	if errs := r.engine.TakeErrors(); len(errs) > 0 {
		t.Fatal(strings.Join(errs, "\n"))
	}
	if !names["Stand-in 1"] || !names["Stand-in 2"] || len(names) != 2 {
		t.Errorf("joined: %v", names)
	}
	if sent < 2 {
		t.Errorf("sent to a team's start %d times", sent)
	}
	if held < 3 {
		t.Errorf("no team had more than %v points: the zone is behind the wall", held)
	}
	st := r.engine.Full(c.id)
	if n, _ := st.Vars["game_round"].Num(); n < 3 {
		t.Errorf("%v rounds in four minutes", st.Vars["game_round"])
	}
	t.Logf("%v, %v points, %v rings, sent %d", st.Vars["game_round"], held, st.Vars["count_rings"], sent)
	if n, _ := st.Vars["count_rings"].Num(); n == 0 && !strings.Contains(strings.Join(r.engine.EventLog(), "\n"), "bell") {
		t.Error("nobody pressed the button")
	}
	if seats := r.seats; seats != 1 {
		t.Errorf("%d seats taken: stand-ins must take none", seats)
	}
	r.remove(c.Client)
	r.tickWork(m.opt)
	if len(r.clients) != 0 || r.standIns != 0 {
		t.Errorf("%d stand-ins stayed without a real person", r.standIns)
	}
}

// TestStandInsComeAndGo: they join an open room when asked and leave when no
// longer wanted; a space without rules gets none.
func TestStandInsComeAndGo(t *testing.T) {
	m := newManager(t, demoLogic(t))
	m.SetStandIns(plaza.Path, 1)
	a := newLogicFake(t, "a")
	r, _ := join(t, m, plaza, a)
	u, _ := protogo.ReadJoin(a.next(wsproto.MessageJoin))
	if u.Name != "Stand-in 1" || u.Key != "" || !strings.HasPrefix(u.AvatarURL, "builtin:") {
		t.Fatalf("%+v", u)
	}
	m.SetStandIns(plaza.Path, 100)
	for range contract.MaxStandIns - 1 {
		a.next(wsproto.MessageJoin)
	}
	m.SetStandIns(plaza.Path, 0)
	for range contract.MaxStandIns {
		a.next(wsproto.MessageLeave)
	}
	if r.seats != 1 {
		t.Fatalf("%d seats", r.seats)
	}

	plain := newManager(t, Options{})
	plain.SetStandIns(plaza.Path, 2)
	b := newFake(t, "b")
	join(t, plain, plaza, b)
	for _, env := range b.frames(100 * time.Millisecond) {
		if env.MessageType() == wsproto.MessageJoin {
			t.Fatal("a stand-in in a space without rules")
		}
	}
}

func TestTurnTo(t *testing.T) {
	for _, c := range [][4]float64{{0, 1, 5, 1}, {0, 1, 0.5, 0.5}, {3, -3, 0.1, 3.1}, {-3, 3, 0.1, -3.1}} {
		if got := turnTo(c[0], c[1], c[2]); math.Abs(got-c[3]) > 1e-9 {
			t.Errorf("turnTo(%v, %v, %v) = %v", c[0], c[1], c[2], got)
		}
	}
}
