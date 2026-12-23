package creator

import (
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"errors"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/josephlee222/webspace/server/internal/auth"
	"github.com/josephlee222/webspace/server/internal/clientip"
	"github.com/josephlee222/webspace/server/internal/httpjson"
	"github.com/josephlee222/webspace/server/internal/voxbuild"
)

// The creator API, under /api/create (docs/hosting.md has the table):
//
//	POST   /api/create/session              {"key"} -> {"nonce","expires_in"}
//	POST   /api/create/session/verify       {"nonce","signature"} -> {"token","expires_in","role"}
//	GET    /api/create/me                   role, quota, the spaces this key may edit
//	POST   /api/create/invite/redeem        {"code"}
//	POST   /api/create/spaces               {"path","title"} -> a space
//	GET    /api/create/spaces/{id}
//	PUT    /api/create/spaces/{id}/files    {"files":[{path,sha256,size}]} -> {"missing":[sha256...]}
//	PUT    /api/create/spaces/{id}/blobs/{sha256}   one missing file, raw
//	PUT    /api/create/spaces/{id}/zip      a zipped voxel space folder, raw
//	POST   /api/create/spaces/{id}/draft    build the source -> the report
//	POST   /api/create/spaces/{id}/publish  {"base": live revision}
//	POST   /api/create/spaces/{id}/rollback {"revision"}
//	PUT    /api/create/spaces/{id}/editors  {"editors":[key...]}
//	PUT    /api/create/spaces/{id}/stand_ins  {"count"}: players in the draft to try a game with
//	DELETE /api/create/spaces/{id}
//	GET    /api/create/spaces/{id}/source.zip[?revision=n]
//	PUT    /api/create/spaces/{id}/remix         {"who","name"}: who may remix it
//	POST   /api/create/spaces/{id}/remix/answer  {"key","allow"}: Allow, Not now, or take it back
//
// and for visitors, by the space's address (remix.go):
//
//	GET    /api/create/remix?path=/garden          who made it and who may remix it (no token needed)
//	POST   /api/create/remix/ask                   {"path","name","message"}
//	DELETE /api/create/remix/ask?path=/garden      take the request back
//	GET    /api/create/remix/source.zip?path=/garden  the published source, for people who may
//
// The app signs SignedMessage(host, nonce) with its identity key, as for
// rooms, and sends the token as Authorization: Bearer; every write also
// carries X-WSD-Create: 1, so a page in a browser can't make one.
const (
	APIPrefix   = "/api/create"
	Scope       = "~create" // a creator token's space: no room has it
	WriteHeader = "X-WSD-Create"
	maxJSON     = 64 << 10
	nonceTTL    = time.Minute
	maxNonces   = 1024
	// DraftTokenQuery carries the token in a draft's file links when a
	// header can't (a browser); apps send the header.
	DraftTokenQuery = "create_token"
)

// SignedMessage is what the app signs to get a creator token.
func SignedMessage(host, nonce string) []byte {
	return []byte("webspace-create-v1\n" + host + "\n" + nonce)
}

type nonce struct {
	key     ed25519.PublicKey
	keyText string
	host    string
	expires time.Time
}

type nonces struct {
	mu sync.Mutex
	m  map[string]nonce
}

func (n *nonces) put(id string, v nonce, now time.Time) bool {
	n.mu.Lock()
	defer n.mu.Unlock()
	for k, x := range n.m {
		if now.After(x.expires) {
			delete(n.m, k)
		}
	}
	if len(n.m) >= maxNonces {
		return false
	}
	n.m[id] = v
	return true
}

func (n *nonces) take(id string) (nonce, bool) {
	n.mu.Lock()
	defer n.mu.Unlock()
	v, ok := n.m[id]
	delete(n.m, id)
	return v, ok
}

// Register adds the creator API to mux.
func (s *Service) Register(mux *http.ServeMux) {
	mux.HandleFunc("POST "+APIPrefix+"/session", s.handleChallenge)
	mux.HandleFunc("POST "+APIPrefix+"/session/verify", s.handleVerify)
	mux.HandleFunc("GET "+APIPrefix+"/me", s.authed(false, s.handleMe))
	mux.HandleFunc("POST "+APIPrefix+"/invite/redeem", s.authed(true, s.handleRedeem))
	mux.HandleFunc("POST "+APIPrefix+"/spaces", s.authed(true, s.handleCreate))
	mux.HandleFunc("GET "+APIPrefix+"/spaces/{id}", s.authed(false, s.handleSpace))
	mux.HandleFunc("PUT "+APIPrefix+"/spaces/{id}/files", s.authed(true, s.handleFiles))
	mux.HandleFunc("PUT "+APIPrefix+"/spaces/{id}/blobs/{sha}", s.authed(true, s.handleBlob))
	mux.HandleFunc("PUT "+APIPrefix+"/spaces/{id}/zip", s.authed(true, s.handleZip))
	mux.HandleFunc("POST "+APIPrefix+"/spaces/{id}/draft", s.authed(true, s.handleDraft))
	mux.HandleFunc("POST "+APIPrefix+"/spaces/{id}/publish", s.authed(true, s.handlePublish))
	mux.HandleFunc("POST "+APIPrefix+"/spaces/{id}/rollback", s.authed(true, s.handleRollback))
	mux.HandleFunc("PUT "+APIPrefix+"/spaces/{id}/editors", s.authed(true, s.handleEditors))
	mux.HandleFunc("PUT "+APIPrefix+"/spaces/{id}/stand_ins", s.authed(true, s.handleStandIns))
	mux.HandleFunc("DELETE "+APIPrefix+"/spaces/{id}", s.authed(true, s.handleDelete))
	mux.HandleFunc("GET "+APIPrefix+"/spaces/{id}/source.zip", s.authed(false, s.handleSource))
	mux.HandleFunc("PUT "+APIPrefix+"/spaces/{id}/remix", s.authed(true, s.handleSetRemix))
	mux.HandleFunc("POST "+APIPrefix+"/spaces/{id}/remix/answer", s.authed(true, s.handleAnswer))
	mux.HandleFunc("GET "+APIPrefix+"/remix", s.handleRemix)
	mux.HandleFunc("POST "+APIPrefix+"/remix/ask", s.authed(true, s.handleAsk))
	mux.HandleFunc("DELETE "+APIPrefix+"/remix/ask", s.authed(true, s.handleUnask))
	mux.HandleFunc("GET "+APIPrefix+"/remix/source.zip", s.authed(false, s.handleRemixSource))
}

func (s *Service) handleChallenge(w http.ResponseWriter, r *http.Request) {
	if ok, wait := s.challenges.Allow(clientip.Of(r, s.cfg.TrustProxy)); !ok {
		w.Header().Set("Retry-After", strconv.Itoa(int(wait.Seconds())+1))
		httpjson.Fail(w, http.StatusTooManyRequests, "busy", "too many sign-ins from this address; wait a moment")
		return
	}
	var req struct {
		Key string `json:"key"`
	}
	if !readJSON(w, r, &req, maxJSON) {
		return
	}
	kb, err := base64.RawURLEncoding.DecodeString(req.Key)
	if err != nil || len(kb) != ed25519.PublicKeySize {
		httpjson.Fail(w, http.StatusBadRequest, "bad_request", "key must be a base64url Ed25519 public key")
		return
	}
	b := make([]byte, 24)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	id := base64.RawURLEncoding.EncodeToString(b)
	now := s.cfg.Now()
	if !s.nonces.put(id, nonce{key: kb, keyText: req.Key, host: r.Host, expires: now.Add(nonceTTL)}, now) {
		httpjson.Fail(w, http.StatusServiceUnavailable, "busy", "too many sign-ins at once; try again")
		return
	}
	httpjson.Write(w, http.StatusOK, map[string]any{"nonce": id, "expires_in": int(nonceTTL.Seconds())})
}

func (s *Service) handleVerify(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Nonce     string `json:"nonce"`
		Signature string `json:"signature"`
	}
	if !readJSON(w, r, &req, maxJSON) {
		return
	}
	n, ok := s.nonces.take(req.Nonce)
	sig, err := base64.RawURLEncoding.DecodeString(req.Signature)
	if !ok || s.cfg.Now().After(n.expires) || n.host != r.Host || err != nil ||
		!ed25519.Verify(n.key, SignedMessage(n.host, req.Nonce), sig) {
		httpjson.Fail(w, http.StatusUnauthorized, "bad_signature", "the signature does not match; sign in again")
		return
	}
	if s.cfg.Banned != nil && s.cfg.Banned(n.keyText) {
		httpjson.Fail(w, http.StatusForbidden, "banned", "this key is banned from this server")
		return
	}
	tok, err := s.cfg.Sessions.Issue(n.keyText, Scope, n.host)
	if err != nil {
		httpjson.Fail(w, http.StatusInternalServerError, "error", "could not make a token")
		return
	}
	httpjson.Write(w, http.StatusOK, map[string]any{"token": tok, "expires_in": int(auth.TokenTTL.Seconds()),
		"role": s.Role(n.keyText)})
}

// keyOf checks a creator token from the request: the Authorization header,
// or (for draft file links) the create_token query value.
func (s *Service) keyOf(r *http.Request, query bool) (string, bool) {
	tok, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
	if !ok && query {
		tok = r.URL.Query().Get(DraftTokenQuery)
	}
	if tok == "" || s.cfg.Sessions == nil {
		return "", false
	}
	c, err := s.cfg.Sessions.Verify(tok)
	if err != nil || c.Space != Scope || c.Host != r.Host {
		return "", false
	}
	if s.cfg.Banned != nil && s.cfg.Banned(c.Key) {
		return "", false
	}
	return c.Key, true
}

// gate decides who may download a draft's files: its editors.
func (s *Service) gate(id string, r *http.Request) bool {
	key, ok := s.keyOf(r, true)
	return ok && s.MayEdit(id, key)
}

func (s *Service) authed(write bool, h func(http.ResponseWriter, *http.Request, Actor)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if write && r.Header.Get(WriteHeader) != "1" {
			httpjson.Fail(w, http.StatusForbidden, "forbidden", "writes need the "+WriteHeader+": 1 header")
			return
		}
		key, ok := s.keyOf(r, false)
		if !ok {
			w.Header().Set("WWW-Authenticate", `Bearer realm="wsd creator"`)
			httpjson.Fail(w, http.StatusUnauthorized, "unauthorized", "sign in again (POST "+APIPrefix+"/session)")
			return
		}
		h(w, r, Actor{Key: key})
	}
}

// SpaceView is a space as the API and the admin page show it.
type SpaceView struct {
	ID        string     `json:"id"`
	Path      string     `json:"path"`
	Title     string     `json:"title"`
	Creator   string     `json:"creator"`
	Editors   []string   `json:"editors"`
	Live      int        `json:"live"`
	Revisions []Revision `json:"revisions"`
	Draft     *Draft     `json:"draft"`
	DraftPath string     `json:"draft_path,omitempty"` // served while a good draft exists
	Source    *Source    `json:"source"`
	Remix     Remix      `json:"remix"` // the lists only for those who may answer
	Created   time.Time  `json:"created"`
	Deleted   *time.Time `json:"deleted,omitempty"`
	Can       Can        `json:"can"`
}

// Source sums up a space's latest upload.
type Source struct {
	Files int    `json:"files"`
	Bytes int64  `json:"bytes"`
	Hash  string `json:"hash"`
}

// Can is what the viewer may do with a space.
type Can struct {
	Publish  bool `json:"publish"`
	Rollback bool `json:"rollback"`
	Delete   bool `json:"delete"`
	Editors  bool `json:"editors"`
	Remix    bool `json:"remix"` // who may remix it, and answering requests
	Restore  bool `json:"restore"`
}

// View shows a space to an actor.
func (s *Service) View(a Actor, m *Meta) SpaceView {
	v := SpaceView{ID: m.ID, Path: m.Path, Title: m.Title, Creator: m.Creator, Editors: m.Editors, Live: m.Live,
		Revisions: m.Revisions, Created: m.Created, Deleted: m.Deleted}
	if v.Editors == nil {
		v.Editors = []string{}
	}
	if v.Revisions == nil {
		v.Revisions = []Revision{}
	}
	if d, err := s.store.Draft(m.ID); err == nil && d != nil {
		v.Draft = d
		if d.Report != nil && d.Report.OK {
			v.DraftPath = m.Path + DraftSuffix
		}
	}
	if src, err := s.store.Source(m.ID); err == nil && src != nil {
		v.Source = &Source{Files: len(src), Bytes: src.Bytes(), Hash: src.Hash()}
	}
	manage := s.mayManage(a, m)
	live := m.Deleted == nil
	v.Remix = s.store.Remix(m.ID)
	v.Remix.Declined = nil
	if !manage {
		v.Remix.Asks, v.Remix.Allowed = []Ask{}, []Allowed{}
	}
	v.Can = Can{Publish: live && s.mayEdit(a, m), Rollback: live && manage, Delete: live && manage,
		Editors: live && manage, Remix: live && manage, Restore: !live && s.owner(a)}
	return v
}

func (s *Service) handleMe(w http.ResponseWriter, _ *http.Request, a Actor) {
	role := s.Role(a.Key)
	spaces := []SpaceView{}
	mine := 0
	for _, m := range s.Mine(a) {
		spaces = append(spaces, s.View(a, m))
		if m.Creator == a.Key {
			mine++
		}
	}
	quota := map[string]any{"spaces": mine, "source_mb": s.cfg.Settings.SourceMB,
		"builds_per_hour": s.cfg.Settings.BuildsPerHour}
	if role != "owner" {
		quota["max_spaces"] = s.cfg.Settings.SpacesPerCreator
	}
	httpjson.Write(w, http.StatusOK, map[string]any{"key": a.Key, "role": role, "prefix": s.cfg.Settings.Prefix,
		"voxspace":   voxbuild.Version, // the newest source this server builds
		"can_create": role != "" && (role == "owner" || mine < s.cfg.Settings.SpacesPerCreator),
		"quota":      quota, "spaces": spaces})
}

func (s *Service) handleRedeem(w http.ResponseWriter, r *http.Request, a Actor) {
	var req struct {
		Code string `json:"code"`
	}
	if !readJSON(w, r, &req, maxJSON) {
		return
	}
	if err := s.Redeem(a.Key, strings.TrimSpace(req.Code)); err != nil {
		s.fail(w, err)
		return
	}
	httpjson.Write(w, http.StatusOK, map[string]any{"role": s.Role(a.Key)})
}

func (s *Service) handleCreate(w http.ResponseWriter, r *http.Request, a Actor) {
	var req struct {
		Path  string `json:"path"`
		Title string `json:"title"`
	}
	if !readJSON(w, r, &req, maxJSON) {
		return
	}
	m, err := s.Create(a, req.Path, req.Title)
	if err != nil {
		s.fail(w, err)
		return
	}
	httpjson.Write(w, http.StatusCreated, s.View(a, m))
}

func (s *Service) handleSpace(w http.ResponseWriter, r *http.Request, a Actor) {
	m, err := s.Space(a, r.PathValue("id"))
	if err != nil {
		s.fail(w, err)
		return
	}
	httpjson.Write(w, http.StatusOK, s.View(a, m))
}

func (s *Service) handleFiles(w http.ResponseWriter, r *http.Request, a Actor) {
	body, ok := readBody(w, r, MaxManifest)
	if !ok {
		return
	}
	missing, src, err := s.PutFiles(a, r.PathValue("id"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	out := map[string]any{"missing": missing}
	if src != nil {
		out["source"] = Source{Files: len(src), Bytes: src.Bytes(), Hash: src.Hash()}
	}
	httpjson.Write(w, http.StatusOK, out)
}

func (s *Service) handleBlob(w http.ResponseWriter, r *http.Request, a Actor) {
	sha := r.PathValue("sha")
	if !validSHA(sha) {
		httpjson.Fail(w, http.StatusBadRequest, "bad_request", "the file is named by its SHA-256, 64 lower-case hex digits")
		return
	}
	body, ok := readBody(w, r, s.maxBytes())
	if !ok {
		return
	}
	if err := s.PutBlob(a, r.PathValue("id"), sha, body); err != nil {
		s.fail(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Service) handleZip(w http.ResponseWriter, r *http.Request, a Actor) {
	body, ok := readBody(w, r, s.maxBytes()+1<<20)
	if !ok {
		return
	}
	src, err := s.PutZip(a, r.PathValue("id"), body)
	if err != nil {
		s.fail(w, err)
		return
	}
	httpjson.Write(w, http.StatusOK, map[string]any{"source": Source{Files: len(src), Bytes: src.Bytes(), Hash: src.Hash()}})
}

func (s *Service) handleDraft(w http.ResponseWriter, r *http.Request, a Actor) {
	rep, err := s.BuildDraft(r.Context(), a, r.PathValue("id"))
	if err != nil {
		s.fail(w, err)
		return
	}
	httpjson.Write(w, http.StatusOK, rep)
}

func (s *Service) handlePublish(w http.ResponseWriter, r *http.Request, a Actor) {
	var req struct {
		Base *int `json:"base"`
	}
	if !readJSON(w, r, &req, maxJSON) {
		return
	}
	if req.Base == nil {
		httpjson.Fail(w, http.StatusBadRequest, "bad_request", `send {"base": the live revision you built from} (0 for none)`)
		return
	}
	rev, err := s.Publish(a, r.PathValue("id"), *req.Base)
	if err != nil {
		s.fail(w, err)
		return
	}
	httpjson.Write(w, http.StatusOK, rev)
}

func (s *Service) handleRollback(w http.ResponseWriter, r *http.Request, a Actor) {
	var req struct {
		Revision int `json:"revision"`
	}
	if !readJSON(w, r, &req, maxJSON) {
		return
	}
	if err := s.Rollback(a, r.PathValue("id"), req.Revision); err != nil {
		s.fail(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Service) handleEditors(w http.ResponseWriter, r *http.Request, a Actor) {
	var req struct {
		Editors []string `json:"editors"`
	}
	if !readJSON(w, r, &req, maxJSON) {
		return
	}
	if err := s.SetEditors(a, r.PathValue("id"), req.Editors); err != nil {
		s.fail(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Service) handleStandIns(w http.ResponseWriter, r *http.Request, a Actor) {
	var req struct {
		Count int `json:"count"`
	}
	if !readJSON(w, r, &req, maxJSON) {
		return
	}
	if err := s.SetStandIns(a, r.PathValue("id"), req.Count); err != nil {
		s.fail(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Service) handleDelete(w http.ResponseWriter, r *http.Request, a Actor) {
	if err := s.Delete(a, r.PathValue("id")); err != nil {
		s.fail(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Service) handleSource(w http.ResponseWriter, r *http.Request, a Actor) {
	s.ServeSource(w, r, a, r.PathValue("id"), r.URL.Query().Get("revision"))
}

// ServeSource answers a source as a zip: the latest upload, or a
// revision's ("revision" given).
func (s *Service) ServeSource(w http.ResponseWriter, _ *http.Request, a Actor, id, revision string) {
	m, err := s.get(a, id)
	if err != nil {
		s.fail(w, err)
		return
	}
	var src Manifest
	name := zipName(m)
	if revision != "" {
		n, err := strconv.Atoi(revision)
		if err == nil {
			src, err = s.store.RevSource(m.ID, n)
		}
		if err != nil {
			httpjson.Fail(w, http.StatusNotFound, "not_found", "no such revision")
			return
		}
		name += "-r" + strconv.Itoa(n)
	} else if src, err = s.store.Source(m.ID); err != nil || src == nil {
		httpjson.Fail(w, http.StatusNotFound, "not_found", "no source uploaded yet")
		return
	}
	s.sendZip(w, name, src, func(sha string) ([]byte, error) { return s.store.Blob(m.ID, sha) })
}

// zipName is what a space's downloaded source is called.
func zipName(m *Meta) string { return strings.ReplaceAll(strings.Trim(m.Path, "/"), "/", "-") }

func (s *Service) sendZip(w http.ResponseWriter, name string, src Manifest, get func(sha string) ([]byte, error)) {
	w.Header().Set("Content-Type", "application/zip")
	w.Header().Set("Content-Disposition", `attachment; filename="`+name+`.zip"`)
	w.Header().Set("Cache-Control", "no-store")
	if err := WriteZip(w, src, get); err != nil {
		s.cfg.Log.Warn("creator source zip", "name", name, "err", err)
	}
}

// fail answers an error from the service with its status.
func (s *Service) fail(w http.ResponseWriter, err error) {
	var e *Error
	if !errors.As(err, &e) {
		s.cfg.Log.Error("creator", "err", err)
		httpjson.Fail(w, http.StatusInternalServerError, "error", "something went wrong on the server")
		return
	}
	status, code := http.StatusForbidden, "forbidden"
	switch {
	case errors.Is(e.Kind, ErrNotFound):
		status, code = http.StatusNotFound, "not_found"
	case errors.Is(e.Kind, ErrConflict):
		status, code = http.StatusConflict, "conflict"
	case errors.Is(e.Kind, ErrBusy):
		status, code = http.StatusServiceUnavailable, "busy"
		w.Header().Set("Retry-After", "5")
	case errors.Is(e.Kind, ErrLimit):
		status, code = http.StatusTooManyRequests, "limit"
	}
	httpjson.Fail(w, status, code, e.Msg)
}

// Fail answers an error from the service as the API does (the admin page
// shares it).
func (s *Service) Fail(w http.ResponseWriter, err error) { s.fail(w, err) }

func readJSON(w http.ResponseWriter, r *http.Request, v any, limit int64) bool {
	if err := httpjson.Read(w, r, limit, v); err != nil {
		if httpjson.TooBig(err) {
			httpjson.Fail(w, http.StatusRequestEntityTooLarge, "too_big", "the body is too big")
		} else {
			httpjson.Fail(w, http.StatusBadRequest, "bad_request", "the body must be a JSON object")
		}
		return false
	}
	return true
}

func readBody(w http.ResponseWriter, r *http.Request, limit int64) ([]byte, bool) {
	b, err := httpjson.ReadAll(w, r, limit)
	if err != nil {
		if httpjson.TooBig(err) {
			httpjson.Fail(w, http.StatusRequestEntityTooLarge, "too_big", "the upload is too big")
		} else {
			httpjson.Fail(w, http.StatusBadRequest, "bad_request", "the upload was cut off")
		}
		return nil, false
	}
	return b, true
}
