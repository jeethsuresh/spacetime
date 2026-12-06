package main

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"regexp"
	"strings"
	"testing"

	"github.com/emersion/go-ical"
	bolt "go.etcd.io/bbolt"
)

type guestBrowser struct {
	x      *testApp
	path   string
	cookie *http.Cookie
	csrf   string
}

func makeLink(t *testing.T, x *testApp, privacy string, contacts []string) (Event, string) {
	t.Helper()
	body := example("event")
	body["invite_visibility"] = privacy
	body["invitees"] = contacts
	body["attendees"] = map[string]string{"bob": "pending", "carol": "pending"}
	w := x.req("POST", "/api/events", "alice", body, nil)
	x.expect(w, 201)
	e := readEvent(t, w)
	w = x.req("GET", "/api/events/"+e.ID+"/invite-link", "alice", nil, nil)
	x.expect(w, 200)
	var info struct{ URL string }
	if err := json.Unmarshal(w.Body.Bytes(), &info); err != nil {
		t.Fatal(err)
	}
	u, _ := url.Parse(info.URL)
	return e, u.Path
}
func newGuest(t *testing.T, x *testApp, path string) *guestBrowser {
	t.Helper()
	g := &guestBrowser{x: x, path: path}
	w := g.get()
	x.expect(w, 200)
	if len(w.Result().Cookies()) != 1 {
		t.Fatal("missing guest credential")
	}
	g.cookie = w.Result().Cookies()[0]
	matches := regexp.MustCompile(`name="csrf" value="([a-f0-9]+)"`).FindStringSubmatch(w.Body.String())
	if len(matches) != 2 {
		t.Fatal(w.Body.String())
	}
	g.csrf = matches[1]
	return g
}
func (g *guestBrowser) get() *httptest.ResponseRecorder {
	h := map[string]string{}
	if g.cookie != nil {
		h["Cookie"] = g.cookie.String()
	}
	return g.x.req("GET", g.path, "", nil, h)
}
func (g *guestBrowser) post(action, name, status, identity, user, suffix string) *httptest.ResponseRecorder {
	return g.x.req("POST", g.path+suffix, user, url.Values{"action": {action}, "csrf": {g.csrf}, "name": {name}, "status": {status}, "identity": {identity}}.Encode(), map[string]string{"Content-Type": "application/x-www-form-urlencoded", "Cookie": g.cookie.String()})
}
func (g *guestBrowser) feed(t *testing.T) string {
	t.Helper()
	w := g.get()
	g.x.expect(w, 200)
	m := regexp.MustCompile(`aria-label="Calendar subscription address" readonly value="([^"]+)"`).FindStringSubmatch(w.Body.String())
	if len(m) != 2 {
		t.Fatal(w.Body.String())
	}
	u, _ := url.Parse(m[1])
	return u.Path
}
func TestPublicEventLinkRSVPAndCalendarLifecycle(t *testing.T) {
	x := setup(t)
	for _, name := range []string{"alice", "bob", "carol"} {
		x.register(name)
	}
	e, path := makeLink(t, x, "public", nil)
	g := newGuest(t, x, path)
	before := g.get().Body.String()
	if strings.Contains(before, "bob") || strings.Contains(before, "Guest list</h2>") {
		t.Fatal("roster exposed before RSVP")
	}
	x.expect(g.post("respond", "External guest", "accepted_plus_one", "", "", ""), 303)
	after := g.get().Body.String()
	for _, s := range []string{"Guest list</h2>", "External guest", "Going with plus one", "bob", "webcal:", "Google Calendar subscription", "Outlook Calendar"} {
		if !strings.Contains(after, s) {
			t.Fatalf("missing %q: %s", s, after)
		}
	}
	if strings.Contains(after, "ZgotmplZ") {
		t.Fatal("subscription URL rejected by template")
	}
	feed := g.feed(t)
	w := x.req("GET", feed, "", nil, nil)
	x.expect(w, 200)
	if strings.Contains(w.Body.String(), "ATTENDEE") || strings.Contains(w.Body.String(), "External guest") {
		t.Fatal("feed exposes roster")
	}
	cal, err := ical.NewDecoder(strings.NewReader(w.Body.String())).Decode()
	if err != nil {
		t.Fatal(err)
	}
	if text(masterComponent(cal), ical.PropUID) != e.UID {
		t.Fatal("feed lost UID")
	}
	x.expect(x.req("GET", path+"/calendar/invalid.ics", "", nil, nil), 404)
	x.expect(x.req("POST", path, "", url.Values{"status": {"accepted"}, "name": {"Forged"}}.Encode(), map[string]string{"Content-Type": "application/x-www-form-urlencoded"}), 403)
	x.expect(g.post("respond", "External guest", "tentative", "", "", ""), 303)
	x.expect(g.post("respond", "External guest", "declined", "", "", ""), 303)
	// Returning guests can edit their response without generating duplicate rows.
	x.expect(g.post("respond", "External guest", "accepted", "", "", ""), 303)
	x.expect(g.post("", "", "", "", "bob", "/spacetime"), 303)
	w = x.req("GET", "/api/events", "bob", nil, nil)
	x.expect(w, 200)
	if !strings.Contains(w.Body.String(), e.ID) {
		t.Fatal("Spacetime join not visible")
	}
	oldClientEdit := example("event")
	oldClientEdit["title"] = "Changed plan"
	oldClientEdit["version"] = e.Version
	oldClientEdit["attendees"] = e.Attendees
	w = x.req("PUT", "/api/events/"+e.ID, "alice", oldClientEdit, nil)
	x.expect(w, 200)
	w = x.req("GET", feed, "", nil, nil)
	x.expect(w, 200)
	if !strings.Contains(w.Body.String(), "Changed plan") {
		t.Fatal("feed did not update")
	}
	latest := storedLinkEvent(t, x, e.ID)
	x.expect(x.req("DELETE", "/api/events/"+e.ID, "alice", nil, map[string]string{"If-Match": fmt.Sprintf(`"%d"`, latest.Version)}), 204)
	w = x.req("GET", feed, "", nil, nil)
	x.expect(w, 200)
	if strings.Contains(w.Body.String(), "Changed plan") {
		t.Fatal("cancelled feed retained deleted details")
	}
	if !strings.Contains(w.Body.String(), "STATUS:CANCELLED") || !strings.Contains(w.Body.String(), e.UID) {
		t.Fatal("deletion did not cancel stable UID")
	}
	x.expect(g.get(), 404)
}
func storedLinkEvent(t *testing.T, x *testApp, id string) Event {
	t.Helper()
	var e Event
	if err := x.app.store.db.View(func(tx *bolt.Tx) error { var err error; e, err = eventTx(tx, id); return err }); err != nil {
		t.Fatal(err)
	}
	return e
}
func TestPrivateEventLinkMatchingRevocationAndPrivacy(t *testing.T) {
	x := setup(t)
	for _, name := range []string{"alice", "bob", "carol"} {
		x.register(name)
	}
	e, path := makeLink(t, x, "private", []string{"@Jamie", "+1 (416) 555-0100", "Sam@Example.com"})
	g := newGuest(t, x, path)
	page := g.get().Body.String()
	for _, secret := range []string{e.Title, "Jamie", "555", "Sam@", "bob"} {
		if strings.Contains(page, secret) {
			t.Fatalf("private link disclosed %q", secret)
		}
	}
	x.expect(g.post("respond", "Guest", "accepted", "", "", ""), 403)
	x.expect(g.post("unlock", "", "", "stranger@example.com", "", ""), 403)
	x.expect(g.post("unlock", "", "", "sam@example.COM", "", ""), 303)
	if p := g.get().Body.String(); !strings.Contains(p, e.Title) || strings.Contains(p, "Guest list</h2>") {
		t.Fatal("unlock must reveal event but not roster")
	}
	x.expect(g.post("respond", "Sam", "tentative", "", "", ""), 303)
	feed := g.feed(t)
	phone := newGuest(t, x, path)
	x.expect(phone.post("unlock", "", "", "14165550100", "", ""), 303)
	x.expect(phone.post("respond", "Phone guest", "declined", "", "", ""), 303)
	username := newGuest(t, x, path)
	x.expect(username.post("unlock", "", "", "jamie", "", ""), 303)
	x.expect(username.post("respond", "Jamie", "accepted", "", "", ""), 303)
	x.expect(x.req("GET", "/api/events/"+e.ID+"/invite-link", "carol", nil, nil), 403)
	w := x.req("GET", "/api/invitations", "bob", nil, nil)
	x.expect(w, 200)
	if strings.Contains(w.Body.String(), "carol") || strings.Contains(w.Body.String(), "invitees") || strings.Contains(w.Body.String(), "Sam@") {
		t.Fatal("pending invitation leaks roster or contacts: " + w.Body.String())
	}
	x.expect(x.req("POST", "/api/events/"+e.ID+"/respond", "bob", map[string]string{"status": "tentative"}, nil), 204)
	w = x.req("GET", "/api/events", "bob", nil, nil)
	x.expect(w, 200)
	if !strings.Contains(w.Body.String(), "carol") || strings.Contains(w.Body.String(), "Sam@") {
		t.Fatal("answered account roster projection incorrect")
	}
	latest := storedLinkEvent(t, x, e.ID)
	latest.Invitees = []string{"@Jamie"}
	x.expect(x.req("PUT", "/api/events/"+e.ID, "alice", latest, nil), 200)
	x.expect(x.req("GET", feed, "", nil, nil), 404)
	if strings.Contains(g.get().Body.String(), e.Title) {
		t.Fatal("removed contact retained private access")
	}
	latest = storedLinkEvent(t, x, e.ID)
	latest.InviteVisibility = "public"
	x.expect(x.req("PUT", "/api/events/"+e.ID, "alice", latest, nil), 200)
	x.expect(g.get(), 404)
}
func TestLinkValidationAndSharedCalendarJoin(t *testing.T) {
	x := setup(t)
	for _, name := range []string{"alice", "bob", "carol"} {
		x.register(name)
	}
	for _, kind := range []string{"todo", "occasion"} {
		body := example(kind)
		body["invite_visibility"] = "public"
		x.expect(x.req("POST", "/api/events", "alice", body, nil), 400)
	}
	body := example("event")
	body["invite_visibility"] = "private"
	x.expect(x.req("POST", "/api/events", "alice", body, nil), 400)
	e, path := makeLink(t, x, "public", nil)
	// A capability RSVP can add an individual event from a shared calendar,
	// without granting membership or exposing any other event in that calendar.
	if err := x.app.store.db.Update(func(tx *bolt.Tx) error {
		c := Calendar{ID: "shared-link", Owner: "alice", Kind: "shared", Name: "Team"}
		if err := putJSON(tx, "calendars", c.ID, c); err != nil {
			return err
		}
		e = storedEventInTx(t, tx, e.ID)
		e.CalendarID = c.ID
		return saveEvent(tx, e)
	}); err != nil {
		t.Fatal(err)
	}
	g := newGuest(t, x, path)
	x.expect(g.post("respond", "Outside member", "accepted_plus_one", "", "", ""), 303)
	x.expect(g.post("", "", "", "", "bob", "/spacetime"), 303)
	w := x.req("GET", "/api/events", "bob", nil, nil)
	x.expect(w, 200)
	if !strings.Contains(w.Body.String(), e.ID) {
		t.Fatal("shared event missing for linked outsider")
	}
	x.expect(x.req("GET", "/dav/bob/calendars/default/invited-"+e.ID+".ics", "bob", nil, nil), 200)
	w = x.req("GET", "/api/calendars", "bob", nil, nil)
	if strings.Contains(w.Body.String(), "shared-link") {
		t.Fatal("event link granted calendar membership")
	}
	x.expect(g.post("respond", "Outside member", "declined", "", "", ""), 303)
	w = x.req("GET", "/api/events", "bob", nil, nil)
	if strings.Contains(w.Body.String(), e.ID) {
		t.Fatal("declined RSVP remains in calendar")
	}
}
func storedEventInTx(t *testing.T, tx *bolt.Tx, id string) Event {
	t.Helper()
	e, err := eventTx(tx, id)
	if err != nil {
		t.Fatal(err)
	}
	return e
}
func TestRosterHiddenInOccurrencesAndDAVUntilRSVP(t *testing.T) {
	x := setup(t)
	for _, name := range []string{"alice", "bob", "carol"} {
		x.register(name)
	}
	e, _ := makeLink(t, x, "public", nil)
	// Shared members can see the event before responding, but not its roster.
	if err := x.app.store.db.Update(func(tx *bolt.Tx) error {
		e = storedEventInTx(t, tx, e.ID)
		e.CalendarID = defaultCalendarID("bob")
		return saveEvent(tx, e)
	}); err != nil {
		t.Fatal(err)
	}
	for _, path := range []string{"/api/events", "/api/occurrences?from=2026-10-19T00:00:00Z&to=2026-10-21T00:00:00Z", "/dav/bob/calendars/default/" + e.Resource} {
		w := x.req("GET", path, "bob", nil, nil)
		x.expect(w, 200)
		if strings.Contains(w.Body.String(), "carol") {
			t.Fatalf("roster leaked via %s: %s", path, w.Body.String())
		}
	}
}
