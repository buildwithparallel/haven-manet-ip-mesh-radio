package main

import (
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestTalkRelayEventsUsesCoordinator(t *testing.T) {
	upstream := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/events" || r.URL.Query().Get("id") != "peer-1234" {
			t.Fatalf("unexpected coordinator request: %s", r.URL.String())
		}
		w.Header().Set("Content-Type", "text/event-stream")
		_, _ = io.WriteString(w, "data: {\"type\":\"welcome\"}\n\n")
	}))
	defer upstream.Close()

	relay, err := newTalkRelay(newHub(), upstream.URL)
	if err != nil {
		t.Fatal(err)
	}
	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodGet, "/events?id=peer-1234&name=purple", nil)
	relay.events(rec, req)

	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), `"welcome"`) {
		t.Fatalf("events response = %d %q", rec.Code, rec.Body.String())
	}
}

func TestTalkRelaySignalUsesCoordinator(t *testing.T) {
	var got string
	upstream := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/signal" {
			t.Fatalf("unexpected coordinator path: %s", r.URL.Path)
		}
		body, _ := io.ReadAll(r.Body)
		got = string(body)
		w.WriteHeader(http.StatusNoContent)
	}))
	defer upstream.Close()

	relay, err := newTalkRelay(newHub(), upstream.URL)
	if err != nil {
		t.Fatal(err)
	}
	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/signal", strings.NewReader(`{"from":"peer-1234","to":"peer-5678","data":{}}`))
	relay.signal(rec, req)

	if rec.Code != http.StatusNoContent {
		t.Fatalf("signal status = %d", rec.Code)
	}
	if !strings.Contains(got, `"peer-5678"`) {
		t.Fatalf("coordinator body = %q", got)
	}
}

func TestTalkRelayCountUsesCoordinator(t *testing.T) {
	var got string
	upstream := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/count" || r.Method != http.MethodPost {
			t.Fatalf("unexpected coordinator request: %s %s", r.Method, r.URL.Path)
		}
		body, _ := io.ReadAll(r.Body)
		got = string(body)
		w.Header().Set("Content-Type", "application/json")
		_, _ = io.WriteString(w, `{"on":true,"name":"green count"}`)
	}))
	defer upstream.Close()

	relay, err := newTalkRelay(newHub(), upstream.URL)
	if err != nil {
		t.Fatal(err)
	}
	localCalled := false
	local := func(w http.ResponseWriter, r *http.Request) {
		localCalled = true
	}
	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/api/count", strings.NewReader(`{"on":true}`))
	relay.count(local)(rec, req)

	if localCalled {
		t.Fatal("local count source was used instead of coordinator")
	}
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), `"green count"`) {
		t.Fatalf("count response = %d %q", rec.Code, rec.Body.String())
	}
	if got != `{"on":true}` {
		t.Fatalf("coordinator body = %q", got)
	}
}
