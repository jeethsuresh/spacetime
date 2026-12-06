package main

import (
	"crypto/sha256"
	_ "embed"
	"encoding/hex"
	"errors"
	"html/template"
	"net/http"
	"net/url"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode"

	"github.com/emersion/go-ical"
	bolt "go.etcd.io/bbolt"
)

// Page credentials and feed credentials have separate capabilities. A feed
// reader can fetch event updates, but cannot read or alter the guest list.
type linkGuest struct {
	Name, Identity, Status, SessionHash, Feed, Account string
}
type eventLink struct {
	Token, EventID, Visibility, LastRaw string
	Guests                              map[string]linkGuest
}

func credentialHash(value string) string {
	h := sha256.Sum256([]byte(value))
	return hex.EncodeToString(h[:])
}
func inviteIdentity(value string) string {
	value = strings.ToLower(strings.TrimSpace(value))
	if len(value) > 254 || strings.ContainsAny(value, "\r\n") {
		return ""
	}
	if value != "" && strings.IndexFunc(value, func(r rune) bool {
		return (r < '0' || r > '9') && !strings.ContainsRune("+ -().", r)
	}) < 0 {
		var digits strings.Builder
		for _, r := range value {
			if r >= '0' && r <= '9' {
				digits.WriteRune(r)
			}
		}
		if digits.Len() < 7 || digits.Len() > 15 {
			return ""
		}
		return "phone:" + digits.String()
	}
	value = strings.TrimPrefix(value, "@")
	if value == "" || strings.IndexFunc(value, func(r rune) bool { return unicode.IsSpace(r) || unicode.IsControl(r) }) >= 0 {
		return ""
	}
	return value
}
func validRSVP(status string) bool {
	return status == "accepted" || status == "accepted_plus_one" || status == "tentative" || status == "declined"
}
func calendarRSVP(status string) bool {
	return status == "accepted" || status == "accepted_plus_one" || status == "tentative"
}
func rsvpLabel(status string) string {
	if label := map[string]string{"accepted": "Going", "accepted_plus_one": "Going with plus one", "tentative": "Maybe", "declined": "Not going", "pending": "Pending"}[status]; label != "" {
		return label
	}
	return "Pending"
}
func allAttendees(e Event) map[string]string {
	result := map[string]string{}
	for name, status := range e.Attendees {
		result[name] = status
	}
	for name, status := range e.LinkAttendees {
		result[name] = status
	}
	return result
}
func validateLink(e *Event) error {
	if e.InviteVisibility == "off" {
		e.InviteVisibility = ""
	}
	if e.InviteVisibility != "" && e.InviteVisibility != "public" && e.InviteVisibility != "private" {
		return statusError(400, "Choose public, private, or no link invitations.")
	}
	if (e.InviteVisibility != "" || len(e.Invitees) > 0) && e.Kind != "event" {
		return statusError(400, "Link invitations are only available for events.")
	}
	if e.InviteVisibility != "private" {
		e.Invitees = nil
		return nil
	}
	if len(e.Invitees) > 100 {
		return statusError(400, "Invite up to 100 contacts per event.")
	}
	unique := map[string]bool{}
	contacts := []string{}
	for _, contact := range e.Invitees {
		key := inviteIdentity(contact)
		if key == "" {
			return statusError(400, "Enter a Gravitas username, phone number with country code, or email for each invitee.")
		}
		if !unique[key] {
			contacts = append(contacts, strings.TrimSpace(contact))
			unique[key] = true
		}
	}
	e.Invitees = contacts
	if e.InviteVisibility == "private" && len(contacts) == 0 {
		return statusError(400, "Add at least one invited contact before sharing a private link.")
	}
	return nil
}

// Runs in the event transaction, including CalDAV edits and recurrence changes.
func syncEventLink(tx *bolt.Tx, e *Event) error {
	var link eventLink
	err := getJSON(tx, "event_links", e.ID, &link)
	if err != nil && err != errNotFound {
		return err
	}
	if e.Kind != "event" {
		e.InviteVisibility, e.Invitees = "", nil
	}
	if link.Token != "" && link.Visibility != e.InviteVisibility {
		if err := tx.Bucket([]byte("invite_links")).Delete([]byte(link.Token)); err != nil {
			return err
		}
		link = eventLink{}
	}
	if e.InviteVisibility == "" {
		e.LinkAttendees = nil
		if err == errNotFound {
			return nil
		}
		return tx.Bucket([]byte("event_links")).Delete([]byte(e.ID))
	}
	if link.Token == "" {
		link = eventLink{Token: randomID(), EventID: e.ID, Visibility: e.InviteVisibility, Guests: map[string]linkGuest{}}
		if err := putJSON(tx, "invite_links", link.Token, e.ID); err != nil {
			return err
		}
	}
	allowed := map[string]bool{}
	for _, contact := range e.Invitees {
		allowed[inviteIdentity(contact)] = true
	}
	e.LinkAttendees = map[string]string{}
	for key, guest := range link.Guests {
		if link.Visibility == "private" && !allowed[guest.Identity] {
			delete(link.Guests, key)
			continue
		}
		if guest.Account != "" {
			e.LinkAttendees[guest.Account] = guest.Status
		}
	}
	link.LastRaw = e.Raw
	return putJSON(tx, "event_links", e.ID, link)
}
func linkTx(tx *bolt.Tx, token string) (eventLink, error) {
	var id string
	var link eventLink
	if len(token) != 48 {
		return link, errNotFound
	}
	if err := getJSON(tx, "invite_links", token, &id); err != nil {
		return link, err
	}
	if err := getJSON(tx, "event_links", id, &link); err != nil {
		return link, err
	}
	if link.Token != token || link.Visibility == "" {
		return link, errNotFound
	}
	return link, nil
}
func guestCookieName(token string) string { return "spacetime_invite_" + token[:12] }
func guestSession(r *http.Request, token string) string {
	if c, err := r.Cookie(guestCookieName(token)); err == nil && len(c.Value) == 48 {
		return c.Value
	}
	return ""
}
func findGuest(link eventLink, session string) (string, linkGuest) {
	if session != "" {
		hash := credentialHash(session)
		for key, g := range link.Guests {
			if g.SessionHash == hash {
				return key, g
			}
		}
	}
	return "", linkGuest{}
}
func inviteHeaders(w http.ResponseWriter) {
	w.Header().Set("Cache-Control", "no-store")
	// Origin-only referrers keep invite credentials out of URLs sent by browsers
	// and allow same-origin HTML form posts to send a usable Origin header.
	w.Header().Set("Referrer-Policy", "strict-origin")
	w.Header().Set("X-Robots-Tag", "noindex, nofollow")
	w.Header().Set("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'")
}
func (a *App) inviteOrigin(r *http.Request) string {
	if a.gravitas != nil {
		return a.gravitas.origin
	}
	if configured := strings.TrimRight(env("PUBLIC_URL", ""), "/"); configured != "" {
		return configured
	}
	scheme := "http"
	if r.TLS != nil || a.secureCookie {
		scheme = "https"
	}
	return scheme + "://" + r.Host
}
func (a *App) eventLinkInfo(w http.ResponseWriter, r *http.Request) {
	var result map[string]any
	err := a.store.db.View(func(tx *bolt.Tx) error {
		e, err := eventTx(tx, r.PathValue("id"))
		if err != nil {
			return err
		}
		organizer := canMutateEvent(r.Context(), e)
		user := currentUser(r.Context())
		if !organizer && !validRSVP(e.Attendees[user]) && !validRSVP(e.LinkAttendees[user]) {
			return statusError(403, "Respond before viewing the guest list. Only the organizer can share this event.")
		}
		var link eventLink
		if err := getJSON(tx, "event_links", e.ID, &link); err != nil && err != errNotFound {
			return err
		}
		result = map[string]any{"guests": guestRoster(link, e)}
		if organizer && link.Visibility != "" {
			result["url"] = a.inviteOrigin(r) + "/invite/" + link.Token
		}
		return nil
	})
	if err != nil {
		serveError(w, err)
		return
	}
	writeJSON(w, 200, result)
}

type rosterRow struct {
	Name   string
	Status string
}

func guestRoster(link eventLink, e Event) []rosterRow {
	rows := []rosterRow{}
	for name, status := range e.Attendees {
		if e.LinkAttendees[name] == "" {
			rows = append(rows, rosterRow{name, rsvpLabel(status)})
		}
	}
	for _, g := range link.Guests {
		if g.Name != "" {
			rows = append(rows, rosterRow{g.Name, rsvpLabel(g.Status)})
		}
	}
	if link.Visibility == "private" {
		answered := map[string]bool{}
		for _, g := range link.Guests {
			if g.Name != "" {
				answered[g.Identity] = true
			}
		}
		for _, contact := range e.Invitees {
			key := inviteIdentity(contact)
			if !answered[key] {
				rows = append(rows, rosterRow{"Invited guest", "Pending"})
			}
		}
	}
	sort.Slice(rows, func(i, j int) bool { return rows[i].Name < rows[j].Name })
	return rows
}

type invitePageData struct {
	Event                                                               Event
	Token, CSRF, Name, Status, Feed, Google, Outlook, Message, Schedule string
	Webcal                                                              template.URL
	Unlocked, Responded, Linked, Repeats                                bool
	Roster                                                              []rosterRow
}

//go:embed event_invite.html
var inviteHTML string

var invitePage = template.Must(template.New("invite").Parse(inviteHTML))

func eventSchedule(e Event) string {
	const day = "2006-01-02"
	const wall = "2006-01-02T15:04:05"
	if e.AllDay {
		start, startErr := time.Parse(day, e.LocalStart)
		end, endErr := time.Parse(day, e.LocalEnd)
		if startErr == nil && endErr == nil {
			last := end.AddDate(0, 0, -1)
			if start.Equal(last) {
				return start.Format("Mon, Jan 2, 2006") + " · All day"
			}
			return start.Format("Jan 2, 2006") + " – " + last.Format("Jan 2, 2006") + " · All day"
		}
	}
	start, startErr := time.Parse(wall, e.LocalStart)
	end, endErr := time.Parse(wall, e.LocalEnd)
	zone := e.Timezone
	if zone == "floating" {
		zone = "Local time"
	}
	if startErr == nil && endErr == nil {
		endFormat := "Mon, Jan 2, 2006 at 3:04 PM"
		if start.Format(day) == end.Format(day) {
			endFormat = "3:04 PM"
		}
		return start.Format("Mon, Jan 2, 2006 at 3:04 PM") + " – " + end.Format(endFormat) + " · " + zone
	}
	return e.LocalStart + " – " + e.LocalEnd + " · " + zone
}

func (a *App) invitePage(w http.ResponseWriter, r *http.Request) {
	a.renderInvite(w, r, http.StatusOK, "")
}

func (a *App) renderInvite(w http.ResponseWriter, r *http.Request, code int, message string) {
	inviteHeaders(w)
	token := r.PathValue("token")
	var link eventLink
	var e Event
	err := a.store.db.View(func(tx *bolt.Tx) error {
		var err error
		link, err = linkTx(tx, token)
		if err != nil {
			return err
		}
		e, err = eventTx(tx, link.EventID)
		return err
	})
	if err != nil {
		serveError(w, err)
		return
	}
	session := guestSession(r, token)
	if session == "" {
		session = randomID()
		http.SetCookie(w, &http.Cookie{Name: guestCookieName(token), Value: session, Path: "/invite/" + token, MaxAge: 365 * 86400, HttpOnly: true, Secure: a.secureCookie || r.TLS != nil, SameSite: http.SameSiteLaxMode})
	}
	_, guest := findGuest(link, session)
	data := invitePageData{Event: e, Token: token, CSRF: credentialHash(session), Name: guest.Name, Status: guest.Status, Message: message, Schedule: eventSchedule(e), Repeats: e.RRule != "" || len(e.RDates) != 0, Unlocked: link.Visibility == "public" || guest.Identity != "", Responded: validRSVP(guest.Status), Linked: guest.Account != ""}
	if data.Responded {
		data.Feed = a.inviteOrigin(r) + "/invite/" + token + "/calendar/" + guest.Feed + ".ics"
		data.Webcal = template.URL("webcal" + strings.TrimPrefix(strings.TrimPrefix(data.Feed, "https"), "http"))
		data.Google = "https://calendar.google.com/calendar/u/0/r?cid=" + url.QueryEscape(string(data.Webcal))
		data.Outlook = "https://outlook.live.com/calendar/0/addfromweb?url=" + url.QueryEscape(data.Feed)
		data.Roster = guestRoster(link, e)
	}
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.WriteHeader(code)
	_ = invitePage.Execute(w, data)
}
func validGuestForm(w http.ResponseWriter, r *http.Request, token string) (string, bool) {
	session := guestSession(r, token)
	if r.ParseForm() != nil || session == "" || r.FormValue("csrf") != credentialHash(session) {
		fail(w, 403, "Open the invitation again before responding.")
		return "", false
	}
	return session, true
}
func (a *App) inviteRespond(w http.ResponseWriter, r *http.Request) {
	inviteHeaders(w)
	if !a.limiter.allow(r, 60) {
		fail(w, 429, "Too many attempts. Try again in a minute.")
		return
	}
	token := r.PathValue("token")
	if len(token) != 48 {
		fail(w, 404, "Invitation not found.")
		return
	}
	session, ok := validGuestForm(w, r, token)
	if !ok {
		return
	}
	err := a.store.db.Update(func(tx *bolt.Tx) error {
		link, err := linkTx(tx, token)
		if err != nil {
			return err
		}
		e, err := eventTx(tx, link.EventID)
		if err != nil {
			return err
		}
		key, g := findGuest(link, session)
		if r.FormValue("action") == "unlock" && link.Visibility == "private" {
			identity := inviteIdentity(r.FormValue("identity"))
			matched := false
			for _, contact := range e.Invitees {
				if identity != "" && identity == inviteIdentity(contact) {
					matched = true
					break
				}
			}
			if !matched {
				return statusError(403, "That contact does not match this invitation. Check with the organizer.")
			}
			if g.Identity != "" && g.Identity != identity {
				return statusError(409, "Open another browser session to use a different invited contact.")
			}
			key = credentialHash(identity)
			g = link.Guests[key]
			g.Identity = identity
			g.SessionHash = credentialHash(session)
		} else if r.FormValue("action") == "respond" {
			if link.Visibility == "private" && g.Identity == "" {
				return statusError(403, "Open this private invitation using your invited contact first.")
			}
			name := strings.TrimSpace(r.FormValue("name"))
			status := r.FormValue("status")
			if name == "" || len(name) > 80 || strings.ContainsAny(name, "\r\n") || !validRSVP(status) {
				return statusError(400, "Enter your name and choose an RSVP response.")
			}
			if key == "" {
				key = credentialHash(session)
			}
			g.Name, g.Status, g.SessionHash = name, status, credentialHash(session)
			if g.Feed == "" {
				g.Feed = randomID()
			}
		} else {
			return statusError(400, "Choose an invitation action.")
		}
		if _, exists := link.Guests[key]; !exists && len(link.Guests) >= 1000 {
			return statusError(409, "This event has reached its guest limit.")
		}
		link.Guests[key] = g
		return saveGuestResponse(tx, e, link, g.Account, g.Status)
	})
	if err != nil {
		var problem *apiError
		if errors.As(err, &problem) {
			a.renderInvite(w, r, problem.Code, problem.Message)
		} else {
			serveError(w, err)
		}
		return
	}
	http.Redirect(w, r, "/invite/"+token, http.StatusSeeOther)
}
func (a *App) inviteSpacetime(w http.ResponseWriter, r *http.Request) {
	inviteHeaders(w)
	token := r.PathValue("token")
	if len(token) != 48 {
		fail(w, 404, "Invitation not found.")
		return
	}
	session, ok := validGuestForm(w, r, token)
	if !ok {
		return
	}
	err := a.store.db.Update(func(tx *bolt.Tx) error {
		link, err := linkTx(tx, token)
		if err != nil {
			return err
		}
		key, g := findGuest(link, session)
		if !validRSVP(g.Status) {
			return statusError(403, "RSVP before adding this event to Spacetime.")
		}
		account := currentUser(r.Context())
		if g.Account != "" && g.Account != account {
			return statusError(409, "This response is already connected to a different Spacetime account.")
		}
		e, err := eventTx(tx, link.EventID)
		if err != nil {
			return err
		}
		if account == e.Owner || isCoOrganizer(e, account) {
			return statusError(409, "This event is already in your Spacetime calendar.")
		}
		for otherKey, other := range link.Guests {
			if otherKey != key && other.Account == account {
				return statusError(409, "This Spacetime account already has a response for this event.")
			}
		}
		g.Account = account
		link.Guests[key] = g
		return saveGuestResponse(tx, e, link, account, g.Status)
	})
	if err != nil {
		var problem *apiError
		if errors.As(err, &problem) {
			a.renderInvite(w, r, problem.Code, problem.Message)
		} else {
			serveError(w, err)
		}
		return
	}
	http.Redirect(w, r, "/invite/"+token, http.StatusSeeOther)
}

// Guest responses update access in the same transaction without changing the
// organizer's event revision or rewriting the original calendar resource.
func saveGuestResponse(tx *bolt.Tx, e Event, link eventLink, account, status string) error {
	if err := putJSON(tx, "event_links", e.ID, link); err != nil {
		return err
	}
	if account == "" || e.LinkAttendees[account] == status {
		return nil
	}
	if e.LinkAttendees == nil {
		e.LinkAttendees = map[string]string{}
	}
	e.LinkAttendees[account] = status
	return putJSON(tx, "events", e.ID, record{e, e.Resource, e.Raw})
}

func (a *App) inviteFeed(w http.ResponseWriter, r *http.Request) {
	inviteHeaders(w)
	var raw string
	err := a.store.db.View(func(tx *bolt.Tx) error {
		link, err := linkTx(tx, r.PathValue("token"))
		if err != nil {
			return err
		}
		feed := strings.TrimSuffix(r.PathValue("feed"), ".ics")
		allowed := false
		for _, g := range link.Guests {
			if g.Feed == feed && feed != "" && validRSVP(g.Status) {
				allowed = true
				break
			}
		}
		if !allowed {
			return errNotFound
		}
		e, err := eventTx(tx, link.EventID)
		deleted := err == errNotFound
		if err != nil && !deleted {
			return err
		}
		if deleted {
			e.Raw = link.LastRaw
		}
		raw, err = privateCalendar(e.Raw, "", false, deleted)
		return err
	})
	if err != nil {
		serveError(w, err)
		return
	}
	w.Header().Set("Content-Type", "text/calendar; charset=utf-8")
	if r.URL.Query().Get("download") == "1" {
		w.Header().Set("Content-Disposition", `attachment; filename="event.ics"`)
	}
	_, _ = w.Write([]byte(raw))
}

// Hide every attendee-bearing component, including detached recurrence
// exceptions and imported properties. Feed consumers never receive a roster.
func privateCalendar(raw, user string, reveal, cancelled bool) (string, error) {
	cal, err := ical.NewDecoder(strings.NewReader(raw)).Decode()
	if err != nil {
		return "", err
	}
	if user == "" {
		for key := range cal.Props {
			if key != "PRODID" && key != "VERSION" && key != "CALSCALE" {
				cal.Props.Del(key)
			}
		}
		children := cal.Children[:0]
		for _, c := range cal.Children {
			if c.Name == ical.CompEvent || c.Name == ical.CompTimezone {
				children = append(children, c)
			}
		}
		cal.Children = children
	}
	for _, c := range cal.Children {
		if c.Name != ical.CompEvent && c.Name != ical.CompToDo {
			continue
		}
		if !reveal {
			attendees := c.Props[ical.PropAttendee]
			c.Props.Del(ical.PropAttendee)
			for _, p := range attendees {
				if user != "" && (p.Value == "urn:spacetime:user:"+user || p.Value == "urn:daybook:user:"+user) {
					q := p
					c.Props.Add(&q)
				}
			}
		}
		// Guest exports never carry local alarms or arbitrary imported components.
		if user == "" {
			c.Children = nil
			for key := range c.Props {
				switch key {
				case "UID", "DTSTAMP", "DTSTART", "DTEND", "DURATION", "RRULE", "RDATE", "EXDATE", "RECURRENCE-ID", "SEQUENCE", "LAST-MODIFIED", "STATUS", "TRANSP":
				case "SUMMARY", "LOCATION", "DESCRIPTION", "URL", "GEO":
					if cancelled {
						c.Props.Del(key)
					}
				default:
					c.Props.Del(key)
				}
			}
		}
		if cancelled {
			c.Props.SetText(ical.PropStatus, "CANCELLED")
			sequence := ical.NewProp(ical.PropSequence)
			sequence.Value = strconv.Itoa(nextSequence(c, 1))
			c.Props.Set(sequence)
		}
	}
	return calendarString(cal)
}
func eventForViewer(e Event, user string) (Event, error) {
	if e.Owner == user || isCoOrganizer(e, user) {
		return e, nil
	}
	reveal := validRSVP(e.Attendees[user]) || validRSVP(e.LinkAttendees[user])
	e.Invitees = nil
	attendees := allAttendees(e)
	if !reveal {
		own := attendees[user]
		attendees = map[string]string{}
		if own != "" {
			attendees[user] = own
		}
	}
	e.Attendees = attendees
	e.LinkAttendees = nil
	var err error
	e.Raw, err = privateCalendar(e.Raw, user, reveal, false)
	return e, err
}
