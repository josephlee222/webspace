package admin

import (
	"errors"
	"net/http"

	"github.com/josephlee222/webspace/server/internal/httpjson"
	"github.com/josephlee222/webspace/server/internal/moderation"
)

// ReportList is the part of moderation.Reports the Reports section uses
// (v0.3 M15-C). Nil when wsd takes no reports.
type ReportList interface {
	List() []moderation.Report
	Resolve(id string, done bool) error
	Open() int
}

// ReportsAnswer is GET /admin/api/reports.
type ReportsAnswer struct {
	On      bool                `json:"on"`
	Reports []moderation.Report `json:"reports"`
}

// ResolveRequest is POST /admin/api/reports/resolve.
type ResolveRequest struct {
	ID   string `json:"id"`
	Done bool   `json:"done"`
}

func (h *Handler) registerReports() {
	h.mux.HandleFunc("GET "+Prefix+"/api/reports", h.reportList)
	h.mux.HandleFunc("POST "+Prefix+"/api/reports/resolve", h.reportResolve)
}

func (h *Handler) reportList(w http.ResponseWriter, _ *http.Request) {
	a := ReportsAnswer{On: h.cfg.Reports != nil, Reports: []moderation.Report{}}
	if a.On {
		if list := h.cfg.Reports.List(); list != nil {
			a.Reports = list
		}
	}
	httpjson.Write(w, http.StatusOK, a)
}

func (h *Handler) reportResolve(w http.ResponseWriter, r *http.Request) {
	if h.cfg.Reports == nil {
		http.Error(w, "reports are off ([reports] enabled = false)", http.StatusNotFound)
		return
	}
	var q ResolveRequest
	if !readJSON(w, r, &q) {
		return
	}
	if err := h.cfg.Reports.Resolve(q.ID, q.Done); err != nil {
		code := http.StatusInternalServerError
		if errors.Is(err, moderation.ErrNoReport) {
			code = http.StatusNotFound
		}
		http.Error(w, err.Error(), code)
		return
	}
	h.cfg.Log.Info("admin: report", "id", q.ID, "resolved", q.Done)
	if q.Done {
		h.cfg.Audit.Add("admin", "report", "Resolved report "+q.ID)
	} else {
		h.cfg.Audit.Add("admin", "report", "Reopened report "+q.ID)
	}
	httpjson.Write(w, http.StatusOK, map[string]any{"id": q.ID, "resolved": q.Done})
}
