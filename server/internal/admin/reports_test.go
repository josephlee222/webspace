package admin

import (
	"encoding/json"
	"testing"

	"github.com/josephlee222/webspace/server/internal/moderation"
)

func TestReportsSection(t *testing.T) {
	reports, _ := moderation.NewReports("")
	rep := reports.Add(moderation.Report{Space: "/plaza", Reason: "spam", TargetName: "Pat"})
	h := New(Config{Version: "test", Rooms: &fakeRooms{}, Reports: reports})

	var ans ReportsAnswer
	w := do(h, "GET", "/admin/api/reports", local, "", nil)
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &ans) != nil || !ans.On || len(ans.Reports) != 1 {
		t.Fatalf("list: %d %s", w.Code, w.Body)
	}
	var st Status
	_ = json.Unmarshal(do(h, "GET", "/admin/api/status", local, "", nil).Body.Bytes(), &st)
	if st.OpenReports != 1 {
		t.Fatalf("open reports %d", st.OpenReports)
	}
	if w := do(h, "POST", "/admin/api/reports/resolve", local, `{"id":"`+rep.ID+`","done":true}`, nil); w.Code != 403 {
		t.Fatalf("POST without the admin header: %d", w.Code)
	}
	if w := post(h, "reports/resolve", `{"id":"`+rep.ID+`","done":true}`); w.Code != 200 || reports.Open() != 0 {
		t.Fatalf("resolve: %d %s", w.Code, w.Body)
	}
	if w := post(h, "reports/resolve", `{"id":"nope","done":true}`); w.Code != 404 {
		t.Fatalf("unknown id: %d", w.Code)
	}

	off := New(Config{Version: "test", Rooms: &fakeRooms{}})
	w = do(off, "GET", "/admin/api/reports", local, "", nil)
	if json.Unmarshal(w.Body.Bytes(), &ans) != nil || ans.On || ans.Reports == nil {
		t.Fatalf("off: %s", w.Body)
	}
	if w := post(off, "reports/resolve", `{"id":"x","done":true}`); w.Code != 404 {
		t.Fatalf("resolve when off: %d", w.Code)
	}
}
