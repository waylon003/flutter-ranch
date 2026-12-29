package server

import (
	"encoding/csv"
	"encoding/json"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	p "moxton-ranch/backend/internal/platform"
)

func TestM6NotesCalendarSnapshotAndReconciliation(t *testing.T) {
	h := newHarness(t)
	owner := h.login("m6-owner@example.com")
	viewer := h.login("m6-viewer@example.com")
	allViewer := h.login("m6-all-viewer@example.com")
	reader := h.login("m6-reader@example.com")
	ranch := h.ranch(owner)
	memberID := h.join(owner, viewer, ranch, "operator")
	h.join(owner, allViewer, ranch, "viewer")
	readerMember := h.join(owner, reader, ranch, "viewer")
	if _, err := h.pool.Exec(t.Context(), `UPDATE ranch_members SET module_perms=$2::jsonb WHERE id=$1`, memberID,
		`{"iot":{"level":"none"},"asset":{"level":"none"},"task":{"level":"operate","scope":"assigned_only"},"finance":{"level":"none","sensitive":false}}`); err != nil {
		t.Fatal(err)
	}
	if _, err := h.pool.Exec(t.Context(), `UPDATE ranch_members SET module_perms=$2::jsonb WHERE id=$1`, readerMember, `{"asset":{"level":"read"},"task":{"level":"none","scope":"assigned_only"}}`); err != nil {
		t.Fatal(err)
	}
	base := assetRoot(ranch)
	notePath := base + "/notes"
	created := h.call("POST", notePath, owner.token, gin.H{"note_date": "2026-07-01", "note_type": "RAINFALL", "title": "Rain", "rainfall_mm": json.Number("0.0")}, 201)
	noteID := p.S(created, "id")
	h.call("POST", notePath, owner.token, gin.H{"note_date": "2026-07-01", "note_type": "RAINFALL", "rainfall_mm": json.Number("-0.1")}, 400)
	other := h.login("m6-outsider@example.com")
	h.call("POST", notePath, owner.token, gin.H{"note_date": "2026-07-01", "note_type": "LEAVE", "related_user_id": other.id}, 404)
	h.call("PATCH", notePath+"/"+noteID, owner.token, gin.H{"content": "updated", "rainfall_mm": json.Number("3.5")}, 200)
	listed := h.array(notePath, owner.token, "FarmNote")
	if len(listed) != 1 || p.S(listed[0].(map[string]any), "content") != "updated" {
		t.Fatalf("notes CRUD returned %#v", listed)
	}
	h.call("DELETE", notePath+"/"+noteID, owner.token, nil, 204)
	if len(h.array(notePath, owner.token, "FarmNote")) != 0 {
		t.Fatal("soft-deleted note remained visible")
	}
	h.call("POST", notePath, reader.token, gin.H{"note_date": "2026-07-01", "note_type": "NOTE"}, 403)
	h.call("POST", notePath, viewer.token, gin.H{"note_date": "2026-07-01", "note_type": "NOTE"}, 201)

	calendar := base + "/calendar"
	h.call("GET", calendar+"?from=2026-07-02&to=2026-07-01", owner.token, nil, 400)
	h.call("GET", calendar+"?from=not-a-date&to=2026-07-01", owner.token, nil, 400)
	if _, err := h.pool.Exec(t.Context(), "UPDATE users SET display_name=CASE WHEN id=$1 THEN 'Alex' ELSE 'Sam' END WHERE id IN ($1,$2)", owner.id, viewer.id); err != nil {
		t.Fatal(err)
	}
	h.call("POST", notePath, viewer.token, gin.H{"note_date": "2026-07-01", "note_type": "LEAVE", "related_user_id": owner.id}, 201)
	zoneBefore := h.call("POST", root(ranch)+"/zones", owner.token, gin.H{"name": "M6 Before"}, 201)
	zoneAfter := h.call("POST", root(ranch)+"/zones", owner.token, gin.H{"name": "M6 After"}, 201)
	flockBody := flockInput("M6", 1000)
	flockBody["zone_id"] = zoneBefore["id"]
	flockBody["dse_per_head"] = json.Number("2")
	flock := h.call("POST", root(ranch)+"/flocks", owner.token, flockBody, 201)
	ownerTask := h.call("POST", taskRoot(ranch), owner.token, gin.H{"title": "Owner task", "target_type": "ZONE", "target_id": zoneBefore["id"], "assignee_user_id": owner.id, "planned_date": "2026-07-02"}, 201)
	viewerTask := h.call("POST", taskRoot(ranch), owner.token, gin.H{"title": "Viewer task", "target_type": "FLOCK", "target_id": flock["id"], "assignee_user_id": viewer.id, "planned_date": "2026-07-03"}, 201)
	allViewerTask := h.call("POST", taskRoot(ranch), owner.token, gin.H{"title": "All-scope viewer task", "assignee_user_id": allViewer.id, "planned_date": "2026-07-04"}, 201)
	flockID := p.S(flock, "id")
	movePath := assetRoot(ranch) + "/flocks/" + flockID + "/movements"
	for _, event := range []struct {
		kind  string
		delta int64
		date  string
	}{{"BIRTH", 120, "2026-07-02"}, {"PURCHASE", 80, "2026-07-03"}, {"SALE", -200, "2026-07-04"}, {"DEATH", -15, "2026-07-05"}, {"COUNT_ADJUST", -5, "2026-07-06"}} {
		h.call("POST", movePath, owner.token, gin.H{"event_type": event.kind, "headcount_delta": event.delta, "event_date": event.date}, 201)
	}
	h.call("POST", movePath, owner.token, gin.H{"event_type": "TRANSFER", "event_date": "2026-07-05", "to_zone_id": zoneAfter["id"]}, 201)
	// A post-period movement proves that the closing snapshot excludes later changes.
	h.call("POST", movePath, owner.token, gin.H{"event_type": "BIRTH", "headcount_delta": 10, "event_date": "2026-07-10"}, 201)
	calendarURL := calendar + "?from=2026-07-01&to=2026-07-10&types=NOTE,LEAVE&user_id=" + owner.id
	ownerEvents := h.array(calendarURL, owner.token, "CalendarEvent")
	if len(ownerEvents) != 1 || ownerEvents[0].(map[string]any)["type"] != "LEAVE" {
		t.Fatalf("calendar filters returned %#v", ownerEvents)
	}
	leave := ownerEvents[0].(map[string]any)["item"].(map[string]any)
	if leave["related_user_name"] != "Alex" || leave["created_by_name"] != "Sam" {
		t.Fatalf("missing leave names: %#v", leave)
	}
	ownerTaskEvents := h.array(calendar+"?from=2026-07-01&to=2026-07-10&types=TASK", owner.token, "CalendarEvent")
	ownerFilteredTaskEvents := h.array(calendar+"?from=2026-07-01&to=2026-07-10&types=TASK&user_id="+owner.id, owner.token, "CalendarEvent")
	for label, rows := range map[string][]any{"owner without user_id": ownerTaskEvents, "owner with user_id": ownerFilteredTaskEvents} {
		want := 3 // All tasks were created by the owner, so user_id still matches all three.
		foundOwnerTask := false
		for _, row := range rows {
			foundOwnerTask = foundOwnerTask || row.(map[string]any)["item"].(map[string]any)["id"] == ownerTask["id"]
		}
		if len(rows) != want || !foundOwnerTask {
			t.Fatalf("%s returned wrong tasks %#v", label, rows)
		}
	}
	for _, raw := range ownerTaskEvents {
		item := raw.(map[string]any)["item"].(map[string]any)
		switch item["id"] {
		case ownerTask["id"]:
			if item["assignee_name"] != "Alex" || item["target_name"] != zoneBefore["name"] {
				t.Fatalf("missing task zone or assignee: %#v", item)
			}
		case viewerTask["id"]:
			if item["assignee_name"] != "Sam" || item["target_name"] != flock["name"] {
				t.Fatalf("missing task flock or assignee: %#v", item)
			}
		}
	}
	viewerAllTaskEvents := h.array(calendar+"?from=2026-07-01&to=2026-07-10&types=TASK", allViewer.token, "CalendarEvent")
	viewerFilteredTaskEvents := h.array(calendar+"?from=2026-07-01&to=2026-07-10&types=TASK&user_id="+allViewer.id, allViewer.token, "CalendarEvent")
	for label, rows := range map[string][]any{"viewer without user_id": viewerAllTaskEvents, "viewer with user_id": viewerFilteredTaskEvents} {
		want := 3
		if strings.Contains(label, "with user_id") {
			want = 1
		}
		if len(rows) != want {
			t.Fatalf("%s should return %d ranch tasks, got %#v", label, want, rows)
		}
		seen := map[any]bool{}
		for _, row := range rows {
			seen[row.(map[string]any)["item"].(map[string]any)["id"]] = true
		}
		if !seen[allViewerTask["id"]] || (!strings.Contains(label, "with user_id") && (!seen[ownerTask["id"]] || !seen[viewerTask["id"]])) {
			t.Fatalf("%s returned wrong tasks %#v", label, rows)
		}
	}
	for _, bad := range []string{"UNKNOWN", "TASK,,NOTE"} {
		h.call("GET", calendar+"?from=2026-07-01&to=2026-07-10&types="+bad, owner.token, nil, 400)
	}
	viewerEvents := h.array(calendar+"?from=2026-07-01&to=2026-07-10&types=TASK,MOVEMENT,LEAVE", viewer.token, "CalendarEvent")
	seenViewer, seenOwner := false, false
	for _, raw := range viewerEvents {
		event := raw.(map[string]any)
		if event["type"] == "MOVEMENT" {
			t.Fatalf("asset:none leaked movement %#v", raw)
		}
		if event["type"] == "TASK" {
			id := event["item"].(map[string]any)["id"]
			seenViewer = seenViewer || id == viewerTask["id"]
			seenOwner = seenOwner || id == ownerTask["id"]
		}
	}
	if !seenViewer || seenOwner {
		t.Fatalf("assigned_only filtered wrong tasks %#v", viewerEvents)
	}
	userTasks := h.array(calendar+"?from=2026-07-01&to=2026-07-10&types=TASK&user_id="+viewer.id, viewer.token, "CalendarEvent")
	if len(userTasks) != 1 || userTasks[0].(map[string]any)["item"].(map[string]any)["id"] != viewerTask["id"] {
		t.Fatalf("user_id did not filter tasks %#v", userTasks)
	}
	readerEvents := h.array(calendar+"?from=2026-07-01&to=2026-07-10&types=TASK,MOVEMENT", reader.token, "CalendarEvent")
	foundTransfer := false
	for _, raw := range readerEvents {
		item := raw.(map[string]any)["item"].(map[string]any)
		if item["event_type"] == "TRANSFER" {
			foundTransfer = true
			if item["flock_name"] != flock["name"] || item["from_zone_name"] != zoneBefore["name"] || item["to_zone_name"] != zoneAfter["name"] || p.I(item, "transfer_headcount") != 985 {
				t.Fatalf("incorrect transfer: %#v", item)
			}
		}
		if raw.(map[string]any)["type"] == "TASK" {
			t.Fatalf("task:none leaked task %#v", raw)
		}
	}

	if !foundTransfer || len(readerEvents) != 7 {
		t.Fatalf("missing movements with or without zones: %#v", readerEvents)
	}

	snapshot := h.array(base+"/flocks?as_of=2026-07-04", owner.token, "Flock")
	h.call("GET", base+"/flocks?as_of=2026-02-30", owner.token, nil, 400)
	var historical map[string]any
	for _, raw := range snapshot {
		if raw.(map[string]any)["id"] == flockID {
			historical = raw.(map[string]any)
		}
	}
	if historical == nil || p.I(historical, "quantity") != 1000 || p.I(historical, "total_dse") != 2000 || historical["zone_id"] != zoneBefore["id"] {
		t.Fatalf("incorrect as_of snapshot %#v", historical)
	}
	current := h.array(base+"/flocks", owner.token, "Flock")
	for _, raw := range current {
		if raw.(map[string]any)["id"] == flockID && p.I(raw.(map[string]any), "quantity") != 990 {
			t.Fatalf("current flock quantity was not returned %#v", raw)
		}
	}
	// Event-date reversal includes the first day of the report in the opening balance.
	reportURL := base + "/reports/livestock-reconciliation?from=2026-07-02&to=2026-07-06&format=json"
	h.call("GET", base+"/reports/livestock-reconciliation?from=2026-07-06&to=2026-07-02", owner.token, nil, 400)
	h.call("GET", base+"/reports/livestock-reconciliation?from=2026-07-02&to=2026-07-06&format=xml", owner.token, nil, 400)
	report := h.array(reportURL, owner.token, "ReconciliationRow")
	var row map[string]any
	for _, raw := range report {
		if raw.(map[string]any)["id"] == flockID {
			row = raw.(map[string]any)
		}
	}
	if row == nil || p.I(row, "opening_head") != 1000 || p.I(row, "births") != 120 || p.I(row, "purchases") != 80 || p.I(row, "sales") != 200 || p.I(row, "deaths") != 15 || p.I(row, "adjustments") != -5 || p.I(row, "closing_head") != 980 || p.I(row, "check_difference") != 0 || p.I(row, "opening_head")+p.I(row, "births")+p.I(row, "purchases")+p.I(row, "transfers_in")-p.I(row, "sales")-p.I(row, "deaths")-p.I(row, "transfers_out")+p.I(row, "adjustments") != p.I(row, "closing_head") {
		t.Fatalf("incorrect reconciliation %#v", row)
	}
	csvResponse := h.request("GET", strings.Replace(reportURL, "format=json", "format=csv", 1), owner.token, nil, nil)
	if csvResponse.Code != 200 || !strings.Contains(csvResponse.Header().Get("Content-Type"), "text/csv; charset=utf-8") || !strings.Contains(csvResponse.Header().Get("Content-Disposition"), "attachment") || !strings.HasPrefix(csvResponse.Body.String(), "\xef\xbb\xbf") {
		t.Fatalf("invalid CSV response %d %v", csvResponse.Code, csvResponse.Header())
	}
	records, err := csv.NewReader(strings.NewReader(strings.TrimPrefix(csvResponse.Body.String(), "\xef\xbb\xbf"))).ReadAll()
	if err != nil || len(records) < 3 || records[len(records)-1][1] != "Total" || records[len(records)-1][2] != "1000" || records[len(records)-1][10] != "980" || records[len(records)-1][11] != "0" {
		t.Fatalf("missing CSV Total row %#v %v", records, err)
	}
}
