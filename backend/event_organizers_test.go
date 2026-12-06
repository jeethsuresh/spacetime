package main

import (
	"encoding/json"
	"fmt"
	"strings"
	"testing"
)

func TestCoOrganizersCanEditAndShareOnlyTheirEvent(t *testing.T) {
	x := setup(t)
	for _, name := range []string{"alice", "bob", "carol", "dana"} {
		x.register(name)
	}
	body := example("event")
	body["organizers"] = []string{"@Bob", "carol", "bob", "alice"}
	created := x.req("POST", "/api/events", "alice", body, nil)
	x.expect(created, 201)
	event := readEvent(t, created)
	if strings.Join(event.Organizers, ",") != "bob,carol" {
		t.Fatalf("unexpected organizers: %v", event.Organizers)
	}
	eventPath := "/api/events/" + event.ID
	for _, user := range []string{"bob", "carol"} {
		w := x.req("GET", "/api/events", user, nil, nil)
		x.expect(w, 200)
		if !strings.Contains(w.Body.String(), event.ID) {
			t.Fatalf("missing event for %s", user)
		}
	}
	w := x.req("GET", "/api/calendars", "bob", nil, nil)
	x.expect(w, 200)
	if strings.Contains(w.Body.String(), "default-alice") {
		t.Fatal("organizer role granted calendar access")
	}
	edit := example("event")
	edit["version"] = event.Version
	edit["title"] = "Updated by Bob"
	edit["invite_visibility"] = "private"
	edit["invitees"] = []string{"dana@example.com"}
	x.expect(x.req("PUT", eventPath, "dana", edit, nil), 403)
	edit["calendar_id"] = "default-bob"
	x.expect(x.req("PUT", eventPath, "bob", edit, nil), 403)
	delete(edit, "calendar_id")
	edit["organizers"] = []string{"dana"}
	x.expect(x.req("PUT", eventPath, "bob", edit, nil), 403)
	delete(edit, "organizers")
	w = x.req("PUT", eventPath, "bob", edit, nil)
	x.expect(w, 200)
	event = readEvent(t, w)
	if event.Owner != "alice" || event.CalendarID != "default-alice" || len(event.Organizers) != 2 {
		t.Fatalf("co-organizer edit changed creator, calendar, or roles: %+v", event)
	}
	holder := x.req("GET", eventPath+"/invite-link", "carol", nil, nil)
	x.expect(holder, 200)
	var info struct{ URL string }
	if err := json.Unmarshal(holder.Body.Bytes(), &info); err != nil || !strings.Contains(info.URL, "/invite/") {
		t.Fatalf("non-creator organizer missing URL: %s", holder.Body.String())
	}
	x.expect(x.req("GET", eventPath+"/invite-link", "dana", nil, nil), 403)
	x.expect(x.req("DELETE", eventPath, "carol", nil, map[string]string{"If-Match": fmt.Sprintf("\"%d\"", event.Version)}), 403)
	edit["version"] = event.Version
	edit["organizers"] = []string{"carol"}
	w = x.req("PUT", eventPath, "alice", edit, nil)
	x.expect(w, 200)
	event = readEvent(t, w)
	x.expect(x.req("GET", eventPath+"/invite-link", "bob", nil, nil), 403)
	edit["version"] = event.Version
	delete(edit, "organizers")
	x.expect(x.req("PUT", eventPath, "bob", edit, nil), 403)
	x.expect(x.req("GET", eventPath+"/invite-link", "carol", nil, nil), 200)
	edit["invite_visibility"] = "public"
	delete(edit, "invitees")
	w = x.req("PUT", eventPath, "carol", edit, nil)
	x.expect(w, 200)
	x.expect(x.req("GET", eventPath+"/invite-link", "carol", nil, nil), 200)
}
