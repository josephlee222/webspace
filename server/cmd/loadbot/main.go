// Command loadbot joins a space's room with many headless clients that walk
// random paths, and reports what each client receives. It is the load test
// behind Gate M4 (100 bots, 20 Hz kept, under 25 KB/s per client).
//
//	go run ./cmd/loadbot -url http://127.0.0.1:8080/plaza -n 100 -d 60s
//	go run ./cmd/loadbot -url ... -n 100 -d 60s -max-kbps 25 -min-hz 19   # exit 1 if over
//	go run ./cmd/loadbot -url ... -avatars 10   # bots share 10 custom avatars (v0.2 M9.12)
//	go run ./cmd/loadbot -url .../logicroom -press pane_button:vote:choice:a|b|c -max-logic-kbps 2   # space logic (M10.9)
//	go run ./cmd/loadbot -url .../quiz -n 16 -quiz 1 -d 150s -area 7   # play the quiz sample (M11.10)
//	go run ./cmd/loadbot -url .../farm -n 50 -d 300s -play ../samples/farm/logic/bots.json   # a bots script (play.go)
//
// Each bot runs the real join flow (Ed25519 challenge, token, WebSocket,
// Hello), sends Input at the tick rate and Ping at 1 Hz, and acks every
// snapshot so the server sends deltas, like the client does. With -avatars
// they also share custom avatars like the app (HEAD, then PUT with the
// session token, "sha256:<hex>" in the Hello) and fetch each other's. Bots
// speak the current protocol, so a space with logic sends them its state
// and its build canvases; with -press
// they also press a pane button or an interactable now and then; with -play
// they follow a bots script instead of walking at random.
package main

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"math"
	mrand "math/rand/v2"
	"net/http"
	"net/url"
	"os"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/coder/websocket"
	flatbuffers "github.com/google/flatbuffers/go"

	protogo "github.com/josephlee222/webspace/server/proto"
	"github.com/josephlee222/webspace/server/proto/wsproto"
)

func main() {
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr))
}

type options struct {
	url      *url.URL
	n        int
	dur      time.Duration
	ramp     time.Duration
	area     float64
	maxKBps  float64
	minHz    float64
	jsonOut  bool
	idleFrac float64
	pid      int
	maxCores float64
	avatars  int
	files    [][]byte // -avatars: the shared files
	quiz     int      // games the bots must finish (-quiz)
	press    *pressSpec
	play     *playScript
	pressHz  float64
	maxLogic float64
}

// pressSpec is -press: "interact:TARGET" or
// "pane_button:PANE:BUTTON[:V1|V2|...]" (a value picked at random).
type pressSpec struct {
	kind           wsproto.LogicInputKind
	target, button string
	values         []string
}

func parsePress(s string) (*pressSpec, error) {
	parts := strings.Split(s, ":")
	switch {
	case len(parts) == 2 && parts[0] == "interact" && parts[1] != "":
		return &pressSpec{kind: wsproto.LogicInputKindInteract, target: parts[1]}, nil
	case (len(parts) == 3 || len(parts) == 4) && parts[0] == "pane_button" && parts[1] != "" && parts[2] != "":
		p := &pressSpec{kind: wsproto.LogicInputKindPaneButton, target: parts[1], button: parts[2]}
		if len(parts) == 4 {
			p.values = strings.Split(parts[3], "|")
		}
		return p, nil
	}
	return nil, fmt.Errorf("-press %q: want interact:TARGET or pane_button:PANE:BUTTON[:V1|V2]", s)
}

func (p *pressSpec) input(rng *mrand.Rand) protogo.LogicInput {
	in := protogo.LogicInput{Kind: p.kind, Target: p.target, Button: p.button}
	if len(p.values) > 0 {
		in.Value = p.values[rng.IntN(len(p.values))]
	}
	return in
}

func run(args []string, stdout, stderr io.Writer) int {
	fl := flag.NewFlagSet("loadbot", flag.ContinueOnError)
	fl.SetOutput(stderr)
	raw := fl.String("url", "http://127.0.0.1:8080/plaza", "space URL (http or https)")
	var o options
	fl.IntVar(&o.n, "n", 100, "number of bots")
	fl.DurationVar(&o.dur, "d", 60*time.Second, "how long to measure, after everyone joined")
	fl.DurationVar(&o.ramp, "ramp", 5*time.Second, "spread joins over this long")
	fl.Float64Var(&o.area, "area", 30, "bots walk inside a square of this half-width (m)")
	fl.Float64Var(&o.idleFrac, "idle", 0.2, "share of time a bot stands still")
	fl.Float64Var(&o.maxKBps, "max-kbps", 0, "fail if any bot receives more than this (KB/s); 0: no check")
	fl.Float64Var(&o.minHz, "min-hz", 0, "fail if any bot gets fewer snapshots per second; 0: no check")
	fl.BoolVar(&o.jsonOut, "json", false, "print the report as JSON")
	fl.IntVar(&o.pid, "pid", 0, "server process to measure CPU of (Linux, same machine)")
	fl.Float64Var(&o.maxCores, "max-cores", 0, "fail if the server uses more CPU cores than this; needs -pid")
	fl.IntVar(&o.avatars, "avatars", 0, "bots share this many distinct custom avatars (needs [avatars] on the server)")
	press := fl.String("press", "", "space logic: each bot presses interact:TARGET or pane_button:PANE:BUTTON[:V1|V2]")
	fl.Float64Var(&o.pressHz, "press-hz", 0.5, "presses per second per bot, with -press")
	fl.Float64Var(&o.maxLogic, "max-logic-kbps", 0, "fail if any bot receives more logic traffic than this (KB/s); 0: no check")
	fl.IntVar(&o.quiz, "quiz", 0, "play the quiz sample (bot 0 starts games, everyone answers each question once); fail unless this many games finish")
	playFile := fl.String("play", "", "follow this bots script (webspace-bots/1) instead of walking at random; fail unless each bot finishes it once")
	if err := fl.Parse(args); err != nil {
		return 2
	}
	if *playFile != "" {
		s, err := loadPlay(*playFile)
		if err != nil {
			fmt.Fprintln(stderr, "loadbot:", err)
			return 2
		}
		o.play = s
	}
	if *press != "" {
		p, err := parsePress(*press)
		if err != nil {
			fmt.Fprintln(stderr, "loadbot:", err)
			return 2
		}
		o.press = p
	}
	u, err := url.Parse(*raw)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
		fmt.Fprintln(stderr, "loadbot: -url must be an http(s) space URL")
		return 2
	}
	o.url = u
	if o.play != nil && o.play.builds() {
		stands, err := fetchCanvases(strings.TrimSuffix(u.String(), "/"))
		if err != nil {
			fmt.Fprintln(stderr, "loadbot: reading the space's canvases:", err)
			return 2
		}
		o.play.stands = stands
	}
	for i := range o.avatars {
		o.files = append(o.files, avatarFile(i))
	}

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	bots := make([]*bot, o.n)
	var joined sync.WaitGroup
	var failed atomic.Int32
	for i := range bots {
		bots[i] = &bot{id: i, rng: mrand.New(mrand.NewPCG(uint64(i), 7))}
		if o.play != nil {
			bots[i].plr = newPlayer(o.play)
		}
		joined.Add(1)
		go func(b *bot) {
			time.Sleep(time.Duration(float64(o.ramp) * float64(b.id) / float64(o.n)))
			if b.err = b.join(ctx, &o); b.err != nil {
				failed.Add(1)
				joined.Done()
				return
			}
			joined.Done()
			b.loop(ctx, &o)
		}(bots[i])
	}
	joined.Wait()
	if f := failed.Load(); f > 0 {
		for _, b := range bots {
			if b.err != nil {
				fmt.Fprintf(stderr, "loadbot: bot %d: %v\n", b.id, b.err)
				break
			}
		}
		fmt.Fprintf(stderr, "loadbot: %d of %d bots could not join\n", f, o.n)
		return 1
	}
	if o.avatars > 0 {
		rep := checkAvatars(ctx, bots, &o)
		fmt.Fprintf(stdout, "shared avatars: %d of %d in the room, %d fetched\n", rep.seen, min(o.avatars, o.n), rep.fetched)
		if rep.err != nil {
			fmt.Fprintln(stderr, "FAIL:", rep.err)
			return 1
		}
	}
	time.Sleep(2 * time.Second) // let deltas settle after the last join
	for _, b := range bots {
		b.mark()
	}
	var cpu0 time.Duration
	if o.pid != 0 {
		if cpu0, err = processCPU(o.pid); err != nil {
			fmt.Fprintln(stderr, "loadbot:", err)
			return 2
		}
	}
	start := time.Now()
	if o.quiz > 0 {
		// Play until the games are done (or -d runs out).
		for time.Since(start) < o.dur && bots[0].games.Load() < int64(o.quiz) {
			time.Sleep(100 * time.Millisecond)
		}
	} else {
		time.Sleep(o.dur)
	}
	elapsed := time.Since(start)
	rep := report(bots, elapsed)
	if o.pid != 0 {
		cpu1, err := processCPU(o.pid)
		if err != nil {
			fmt.Fprintln(stderr, "loadbot:", err)
			return 1
		}
		rep.ServerCores = (cpu1 - cpu0).Seconds() / elapsed.Seconds()
	}
	cancel()

	if o.jsonOut {
		enc := json.NewEncoder(stdout)
		enc.SetIndent("", "  ")
		_ = enc.Encode(rep)
	} else {
		fmt.Fprintf(stdout, "bots %d, %.0f s measured\n", rep.Bots, rep.Seconds)
		fmt.Fprintf(stdout, "downstream per bot: avg %.2f KB/s, max %.2f KB/s\n", rep.AvgKBps, rep.MaxKBps)
		fmt.Fprintf(stdout, "snapshots per bot:  avg %.2f /s, min %.2f /s, longest gap %d ms\n", rep.AvgHz, rep.MinHz, rep.MaxGapMS)
		fmt.Fprintf(stdout, "dropped bots %d, kicks %d, errors %d, corrections %d\n", rep.Dropped, rep.Kicks, rep.Errors, rep.Corrections)
		if rep.LogicStates > 0 || rep.Presses > 0 {
			fmt.Fprintf(stdout, "logic per bot:      avg %.2f KB/s, max %.2f KB/s (%d states, %d effects, %d presses)\n",
				rep.AvgLogicKBps, rep.MaxLogicKBps, rep.LogicStates, rep.LogicEffects, rep.Presses)
		}
		if o.quiz > 0 {
			fmt.Fprintf(stdout, "quiz:               %d games finished, %d answers\n", rep.QuizGames, rep.QuizAnswers)
		}
		if o.play != nil {
			fmt.Fprintf(stdout, "play:               %d rounds finished (fewest by one bot %d), %d steps skipped (pane hidden, may not build)\n",
				rep.PlayRounds, rep.PlayFewest, rep.PlaySkipped)
			if rep.BuildEdits > 0 {
				fmt.Fprintf(stdout, "build:              %d blocks sent, %d messages changed nothing (refused or no change), %d edit batches received\n",
					rep.BuildEdits, rep.BuildRefused, rep.CanvasBatches)
			}
		}
		if o.pid != 0 {
			fmt.Fprintf(stdout, "server CPU: %.3f cores\n", rep.ServerCores)
		}
	}
	if o.quiz > 0 && rep.QuizGames < int64(o.quiz) {
		fmt.Fprintf(stderr, "FAIL: %d of %d quiz games finished in %s\n", rep.QuizGames, o.quiz, o.dur)
		return 1
	}
	code := 0
	if o.play != nil && rep.PlayFewest == 0 {
		fmt.Fprintf(stderr, "FAIL: a bot did not finish the bots script once in %s\n", o.dur)
		code = 1
	}
	if rep.Dropped > 0 {
		fmt.Fprintf(stderr, "FAIL: %d bots lost their connection\n", rep.Dropped)
		code = 1
	}
	if o.maxKBps > 0 && rep.MaxKBps > o.maxKBps {
		fmt.Fprintf(stderr, "FAIL: a bot received %.2f KB/s, over %.2f\n", rep.MaxKBps, o.maxKBps)
		code = 1
	}
	if o.maxLogic > 0 && rep.MaxLogicKBps > o.maxLogic {
		fmt.Fprintf(stderr, "FAIL: a bot received %.2f KB/s of logic, over %.2f\n", rep.MaxLogicKBps, o.maxLogic)
		code = 1
	}
	if o.maxLogic > 0 && rep.LogicStates == 0 {
		fmt.Fprintln(stderr, "FAIL: no logic state arrived: does the space have logic?")
		code = 1
	}
	if o.maxCores > 0 && o.pid != 0 && rep.ServerCores > o.maxCores {
		fmt.Fprintf(stderr, "FAIL: server used %.3f cores, over %.3f\n", rep.ServerCores, o.maxCores)
		code = 1
	}
	if o.minHz > 0 && rep.MinHz < o.minHz {
		fmt.Fprintf(stderr, "FAIL: a bot got %.2f snapshots/s, under %.2f\n", rep.MinHz, o.minHz)
		code = 1
	}
	return code
}

// Report is the load test result.
type Report struct {
	Bots        int     `json:"bots"`
	Seconds     float64 `json:"seconds"`
	AvgKBps     float64 `json:"avg_kbps"`
	MaxKBps     float64 `json:"max_kbps"`
	AvgHz       float64 `json:"avg_hz"`
	MinHz       float64 `json:"min_hz"`
	MaxGapMS    int64   `json:"max_gap_ms"`
	Dropped     int     `json:"dropped"`
	Kicks       int64   `json:"kicks"`
	Errors      int64   `json:"errors"`
	Corrections int64   `json:"corrections"`
	ServerCores float64 `json:"server_cores,omitempty"`
	// Space logic: LogicState and LogicEffect bytes (part of the KB/s above).
	AvgLogicKBps float64 `json:"avg_logic_kbps"`
	MaxLogicKBps float64 `json:"max_logic_kbps"`
	LogicStates  int64   `json:"logic_states"`
	LogicEffects int64   `json:"logic_effects"`
	Presses      int64   `json:"presses"`
	// The quiz (-quiz): games bot 0 saw finish, and answers sent.
	QuizGames   int64 `json:"quiz_games,omitempty"`
	QuizAnswers int64 `json:"quiz_answers,omitempty"`
	// A bots script (-play): rounds all bots finished, the fewest one bot
	// finished, and presses skipped because their pane was not shown.
	PlayRounds  int64 `json:"play_rounds,omitempty"`
	PlayFewest  int64 `json:"play_fewest,omitempty"`
	PlaySkipped int64 `json:"play_skipped,omitempty"`
	// Build steps: blocks the bots sent, Build messages that changed
	// nothing (refused, or no change), and edit batches the bots received
	// (everyone's).
	BuildEdits    int64 `json:"build_edits,omitempty"`
	BuildRefused  int64 `json:"build_refused,omitempty"`
	CanvasBatches int64 `json:"canvas_batches,omitempty"`
}

func report(bots []*bot, d time.Duration) Report {
	r := Report{Bots: len(bots), Seconds: d.Seconds(), MinHz: math.Inf(1), PlayFewest: -1}
	var kbps, hz, logic []float64
	for _, b := range bots {
		bytes, snaps := b.bytes.Load()-b.bytes0, b.snaps.Load()-b.snaps0
		kbps = append(kbps, float64(bytes)/1024/d.Seconds())
		logic = append(logic, float64(b.logicBytes.Load()-b.logicBytes0)/1024/d.Seconds())
		r.LogicStates += b.logicStates.Load() - b.states0
		r.LogicEffects += b.logicEffects.Load() - b.effects0
		r.Presses += b.presses.Load() - b.press0
		r.QuizAnswers += b.answers.Load()
		hz = append(hz, float64(snaps)/d.Seconds())
		r.MaxGapMS = max(r.MaxGapMS, b.maxGap.Load()/int64(time.Millisecond))
		r.Kicks += b.kicks.Load()
		r.Errors += b.errs.Load()
		r.Corrections += b.corrections.Load()
		if b.dropped.Load() {
			r.Dropped++
		}
		r.BuildRefused += b.refused.Load()
		r.CanvasBatches += b.canvasBatches.Load()
		if b.plr != nil {
			loops, skips, edits := b.plr.stats()
			r.PlayRounds += loops
			r.PlaySkipped += skips
			r.BuildEdits += edits
			if r.PlayFewest < 0 || loops < r.PlayFewest {
				r.PlayFewest = loops
			}
		}
	}
	r.PlayFewest = max(r.PlayFewest, 0)
	for i := range kbps {
		r.AvgKBps += kbps[i] / float64(len(kbps))
		r.AvgHz += hz[i] / float64(len(hz))
		r.AvgLogicKBps += logic[i] / float64(len(logic))
	}
	r.MaxLogicKBps = slices.Max(logic)
	r.QuizGames = bots[0].games.Load()
	r.MaxKBps = slices.Max(kbps)
	r.MinHz = slices.Min(hz)
	return r
}

type bot struct {
	id   int
	rng  *mrand.Rand
	err  error
	conn *websocket.Conn
	w    protogo.Welcome

	bytes, snaps         atomic.Int64
	bytes0, snaps0       int64
	maxGap               atomic.Int64
	kicks, errs          atomic.Int64
	corrections          atomic.Int64
	dropped              atomic.Bool
	lastTick, lastSnapNs atomic.Int64
	measuring            atomic.Bool

	logicBytes                atomic.Int64
	logicBytes0               int64
	states0, effects0, press0 int64
	logicStates, logicEffects atomic.Int64
	presses                   atomic.Int64
	// Build canvases (0.4.0): edit batches received, and this bot's own
	// Build messages echoed back empty: refused, or nothing to change
	// (erasing an empty cell).
	canvasBatches, refused atomic.Int64

	// The quiz (-quiz): the room's machine state and round as read.
	quizMu         sync.Mutex
	quizState      string
	quizRound      string
	games, answers atomic.Int64

	plr *player // -play: the bots script this bot follows
}

// quiz returns the quiz's state and round as the room last said.
func (b *bot) quiz() (string, string) {
	b.quizMu.Lock()
	defer b.quizMu.Unlock()
	return b.quizState, b.quizRound
}

// readQuiz keeps the quiz's state and round; bot 0 counts finished games.
func (b *bot) readQuiz(st protogo.LogicState) {
	b.quizMu.Lock()
	defer b.quizMu.Unlock()
	for _, m := range st.Machines {
		if m.Name == "quiz" {
			if m.State == "results" && b.quizState != "results" && b.quizState != "" {
				b.games.Add(1)
			}
			b.quizState = m.State
		}
	}
	for _, v := range st.Vars {
		if v.Name == "round" {
			b.quizRound = v.JSON
		}
	}
}

// mark starts the measured window.
func (b *bot) mark() {
	b.bytes0, b.snaps0, b.logicBytes0 = b.bytes.Load(), b.snaps.Load(), b.logicBytes.Load()
	b.states0, b.effects0, b.press0 = b.logicStates.Load(), b.logicEffects.Load(), b.presses.Load()
	b.maxGap.Store(0)
	b.measuring.Store(true)
}

var errStatus = errors.New("unexpected status")

func postJSON(ctx context.Context, u string, body any) (map[string]any, error) {
	raw, _ := json.Marshal(body)
	req, _ := http.NewRequestWithContext(ctx, http.MethodPost, u, bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	var out map[string]any
	_ = json.NewDecoder(resp.Body).Decode(&out)
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("%w %d from %s: %v", errStatus, resp.StatusCode, u, out)
	}
	return out, nil
}

// join runs the spec's join flow and reads the Welcome.
func (b *bot) join(ctx context.Context, o *options) error {
	pub, priv, _ := ed25519.GenerateKey(rand.Reader)
	origin := o.url.Scheme + "://" + o.url.Host
	space := o.url.Path
	ch, err := postJSON(ctx, origin+"/api/session", map[string]string{
		"space": space, "key": base64.RawURLEncoding.EncodeToString(pub),
	})
	if err != nil {
		return err
	}
	nonce, _ := ch["nonce"].(string)
	sig := ed25519.Sign(priv, []byte("webspace-session-v1\n"+o.url.Host+"\n"+space+"\n"+nonce))
	v, err := postJSON(ctx, origin+"/api/session/verify", map[string]string{
		"nonce": nonce, "signature": base64.RawURLEncoding.EncodeToString(sig),
	})
	if err != nil {
		return err
	}
	room, _ := v["room"].(string)
	tok, _ := v["token"].(string)
	dctx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	// wsd 0.2 takes the token as a subprotocol (kept out of access logs);
	// older servers only from the address.
	addr, opts := room+"?token="+url.QueryEscape(tok), (*websocket.DialOptions)(nil)
	if v["room_auth"] == "subprotocol" {
		addr, opts = room, &websocket.DialOptions{Subprotocols: []string{"webspace", "webspace.token." + tok}}
	}
	conn, _, err := websocket.Dial(dctx, addr, opts)
	if err != nil {
		return err
	}
	conn.SetReadLimit(64 << 10)
	b.conn = conn
	var avatar string
	if len(o.files) > 0 {
		if avatar, err = shareAvatar(ctx, origin, v, o.files[b.id%len(o.files)]); err != nil {
			return err
		}
	}
	fb := flatbuffers.NewBuilder(256)
	hello := protogo.EncodeHello(fb, protogo.Hello{Name: fmt.Sprintf("bot-%03d", b.id), AvatarURL: avatar, ClientVersion: "loadbot",
		Protocol: uint16(wsproto.ProtocolVersionCurrent)})
	if err := conn.Write(dctx, websocket.MessageBinary, hello); err != nil {
		return err
	}
	for {
		_, data, err := conn.Read(dctx)
		if err != nil {
			return err
		}
		env, err := protogo.Decode(data)
		if err != nil {
			continue
		}
		if w, ok := protogo.ReadWelcome(env); ok {
			b.w = w
			return nil
		}
		if r, msg, ok := protogo.ReadKick(env); ok {
			return fmt.Errorf("kicked before welcome: %v %s", r, msg)
		}
	}
}

func (b *bot) loop(ctx context.Context, o *options) {
	go b.read(ctx)
	rate := int(b.w.TickRate)
	if rate == 0 {
		rate = 20
	}
	dt := 1 / float64(rate)
	tick := time.NewTicker(time.Second / time.Duration(rate))
	defer tick.Stop()
	fb := flatbuffers.NewBuilder(256)

	pos := [3]float64{b.rng.Float64()*2*o.area - o.area, 0, b.rng.Float64()*2*o.area - o.area}
	if b.plr != nil && o.play.Start != nil {
		// Near the script's start, a step apart, like people at a spawn.
		s := *o.play.Start
		pos = [3]float64{s[0] + b.rng.Float64() - 0.5, s[1], s[2] + b.rng.Float64() - 0.5}
	}
	var target [3]float64
	var speed, idle float64
	pick := func() {
		target = [3]float64{b.rng.Float64()*2*o.area - o.area, 0, b.rng.Float64()*2*o.area - o.area}
		speed = []float64{1.6, 4.5}[b.rng.IntN(2)]
		if b.rng.Float64() < o.idleFrac {
			idle = 1 + b.rng.Float64()*4 // seconds
		}
	}
	pick()
	var seq uint32
	sinceP := 0
	// Presses come at random moments, -press-hz on average.
	nextPress := func() float64 { return b.rng.ExpFloat64() / max(o.pressHz, 0.001) }
	pressIn := nextPress()
	// The quiz: one answer a question, 1 to 6 s after it shows.
	answered, answerIn, startIn := "", -1.0, 0.0
	for {
		select {
		case <-ctx.Done():
			b.conn.Close(websocket.StatusNormalClosure, "")
			return
		case <-tick.C:
		}
		var vel [3]float64
		var anim uint8
		var play *protogo.LogicInput
		if b.plr != nil {
			pos, vel, play = b.plr.tick(dt, pos, b.rng)
			if sp := math.Hypot(vel[0], vel[2]); sp > 0 {
				target = [3]float64{pos[0] + vel[0], 0, pos[2] + vel[2]}
				anim = 1
				if sp > 2 {
					anim = 2
				}
			}
		} else if idle > 0 {
			idle -= dt
		} else {
			dx, dz := target[0]-pos[0], target[2]-pos[2]
			d := math.Hypot(dx, dz)
			if d < speed*dt {
				pos[0], pos[2] = target[0], target[2]
				pick()
			} else {
				vel = [3]float64{dx / d * speed, 0, dz / d * speed}
				pos[0] += vel[0] * dt
				pos[2] += vel[2] * dt
				anim = 1
				if speed > 2 {
					anim = 2
				}
			}
		}
		yaw := math.Atan2(target[0]-pos[0], target[2]-pos[2])
		seq++
		in := protogo.Input{
			Seq: seq, AckTick: uint32(b.lastTick.Load()),
			State: protogo.Avatar{
				Pos:  protogo.QuantizePos(pos, b.w.Bounds),
				Vel:  [3]int16{protogo.QuantizeVel(vel[0]), 0, protogo.QuantizeVel(vel[2])},
				Rot:  protogo.QuantizeRot([4]float64{0, math.Sin(yaw / 2), 0, math.Cos(yaw / 2)}),
				Anim: anim, Flags: 1,
			},
		}
		if err := b.write(ctx, protogo.EncodeInput(fb, in)); err != nil {
			return
		}
		if play != nil {
			if err := b.write(ctx, protogo.EncodeLogicInput(fb, *play)); err != nil {
				return
			}
			b.presses.Add(1)
		}
		if o.press != nil {
			if pressIn -= dt; pressIn <= 0 {
				pressIn = nextPress()
				if err := b.write(ctx, protogo.EncodeLogicInput(fb, o.press.input(b.rng))); err != nil {
					return
				}
				b.presses.Add(1)
			}
		}
		if o.quiz > 0 {
			var in *protogo.LogicInput
			state, round := b.quiz()
			startIn -= dt
			switch {
			case state == "lobby" && b.id == 0 && startIn <= 0:
				startIn = 2 // the lobby screen's Start, again until the room moves on
				in = &protogo.LogicInput{Kind: wsproto.LogicInputKindPaneButton, Target: "lobby", Button: "start"}
			case state == "asking" && round != answered:
				if answerIn < 0 {
					answerIn = 1 + 5*b.rng.Float64()
				} else if answerIn -= dt; answerIn <= 0 {
					answered, answerIn = round, -1
					in = &protogo.LogicInput{Kind: wsproto.LogicInputKindPaneButton, Target: "answer", Button: "answer",
						Value: string(rune('a' + b.rng.IntN(4)))}
					b.answers.Add(1)
				}
			}
			if in != nil {
				if err := b.write(ctx, protogo.EncodeLogicInput(fb, *in)); err != nil {
					return
				}
				b.presses.Add(1)
			}
		}
		if sinceP++; sinceP >= rate {
			sinceP = 0
			if err := b.write(ctx, protogo.EncodePing(fb, uint64(time.Now().UnixMicro()))); err != nil {
				return
			}
		}
	}
}

func (b *bot) write(ctx context.Context, frame []byte) error {
	wctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	return b.conn.Write(wctx, websocket.MessageBinary, frame)
}

func (b *bot) read(ctx context.Context) {
	for {
		_, data, err := b.conn.Read(ctx)
		if err != nil {
			if ctx.Err() == nil {
				b.dropped.Store(true)
			}
			return
		}
		b.bytes.Add(int64(len(data)) + 4) // + WebSocket header
		env, err := protogo.Decode(data)
		if err != nil {
			continue
		}
		switch env.MessageType() {
		case wsproto.MessageSnapshot:
			s, ok := protogo.ReadSnapshot(env)
			if !ok {
				continue
			}
			now := time.Now().UnixNano()
			if last := b.lastSnapNs.Swap(now); last != 0 && b.measuring.Load() {
				if gap := now - last; gap > b.maxGap.Load() {
					b.maxGap.Store(gap)
				}
			}
			b.snaps.Add(1)
			b.lastTick.Store(int64(s.Tick))
			for _, a := range s.Avatars {
				if a.ID == b.w.YourID {
					b.corrections.Add(1)
				}
			}
		case wsproto.MessageLogicState:
			b.logicBytes.Add(int64(len(data)) + 4)
			b.logicStates.Add(1)
			if st, ok := protogo.ReadLogicState(env); ok {
				b.readQuiz(st)
				if b.plr != nil {
					b.plr.readPanes(st)
				}
			}
		case wsproto.MessageLogicEffect:
			b.logicBytes.Add(int64(len(data)) + 4)
			b.logicEffects.Add(1)
		case wsproto.MessageLogicCanvasEdits:
			b.logicBytes.Add(int64(len(data)) + 4)
			batches, _ := protogo.ReadLogicCanvasEdits(env)
			b.canvasBatches.Add(int64(len(batches)))
			for _, x := range batches {
				if x.By == b.w.YourID && len(x.Edits) == 0 {
					b.refused.Add(1)
				}
			}
		case wsproto.MessageKick:
			b.kicks.Add(1)
		case wsproto.MessageError:
			b.errs.Add(1)
		}
	}
}

// avatarFile is a small rigged GLB, different for each i: the smallest file
// the server's avatar budget check accepts.
func avatarFile(i int) []byte {
	js := []byte(fmt.Sprintf(`{"asset":{"version":"2.0"},"nodes":[{"name":"hips"}],"skins":[{"joints":[0]}],"extras":{"bot":%d}}`, i))
	for len(js)%4 != 0 {
		js = append(js, ' ')
	}
	var b bytes.Buffer
	b.WriteString("glTF")
	_ = binary.Write(&b, binary.LittleEndian, uint32(2))
	_ = binary.Write(&b, binary.LittleEndian, uint32(20+len(js)))
	_ = binary.Write(&b, binary.LittleEndian, uint32(len(js)))
	_ = binary.Write(&b, binary.LittleEndian, uint32(0x4E4F534A)) // "JSON"
	b.Write(js)
	return b.Bytes()
}

// shareAvatar does what the app does at join: HEAD the file's address on
// the session's avatars endpoint and PUT it only when missing. Returns the
// Hello's avatar ref.
func shareAvatar(ctx context.Context, origin string, session map[string]any, file []byte) (string, error) {
	base, _ := session["avatars"].(string)
	if base == "" {
		return "", errors.New("the server does not share avatars (no [avatars] in its wsd.toml)")
	}
	sum := sha256.Sum256(file)
	id := hex.EncodeToString(sum[:])
	u := origin + base + id
	head, err := http.NewRequestWithContext(ctx, http.MethodHead, u, nil)
	if err != nil {
		return "", err
	}
	resp, err := http.DefaultClient.Do(head)
	if err != nil {
		return "", err
	}
	resp.Body.Close()
	if resp.StatusCode == http.StatusNotFound {
		put, _ := http.NewRequestWithContext(ctx, http.MethodPut, u, bytes.NewReader(file))
		tok, _ := session["token"].(string)
		put.Header.Set("Authorization", "Bearer "+tok)
		put.Header.Set("Content-Type", "model/gltf-binary")
		if resp, err = http.DefaultClient.Do(put); err != nil {
			return "", err
		}
		msg, _ := io.ReadAll(io.LimitReader(resp.Body, 512))
		resp.Body.Close()
		if resp.StatusCode != http.StatusCreated && resp.StatusCode != http.StatusOK {
			return "", fmt.Errorf("avatar upload: %d %s", resp.StatusCode, bytes.TrimSpace(msg))
		}
	} else if resp.StatusCode != http.StatusOK {
		return "", fmt.Errorf("avatar HEAD: %d", resp.StatusCode)
	}
	return "sha256:" + id, nil
}

type avatarReport struct {
	seen, fetched int
	err           error
}

// checkAvatars reads the shared avatar refs the last bot's Welcome listed
// (everyone before it) and fetches each once, as a client would.
func checkAvatars(ctx context.Context, bots []*bot, o *options) avatarReport {
	var r avatarReport
	last := bots[len(bots)-1]
	refs := map[string]bool{}
	for _, u := range last.w.Users {
		if id, ok := strings.CutPrefix(u.AvatarURL, "sha256:"); ok {
			refs[id] = true
		}
	}
	r.seen = len(refs)
	if want := min(o.avatars, o.n-1); r.seen < want {
		r.err = fmt.Errorf("the room shows %d shared avatars, want %d", r.seen, want)
		return r
	}
	origin := o.url.Scheme + "://" + o.url.Host
	for id := range refs {
		req, _ := http.NewRequestWithContext(ctx, http.MethodGet, origin+"/api/avatars/"+id, nil)
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			r.err = err
			return r
		}
		body, _ := io.ReadAll(resp.Body)
		resp.Body.Close()
		sum := sha256.Sum256(body)
		if resp.StatusCode != http.StatusOK || hex.EncodeToString(sum[:]) != id {
			r.err = fmt.Errorf("fetching avatar %s: %d, %d bytes", id[:12], resp.StatusCode, len(body))
			return r
		}
		r.fetched++
	}
	return r
}
