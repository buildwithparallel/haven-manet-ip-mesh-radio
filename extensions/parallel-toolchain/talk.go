package main

// Talk: the meeting point where browsers find each other for WebRTC calls.
// Audio never passes through here; it goes phone to phone over the mesh.

import (
	"bufio"
	"bytes"
	"context"
	"crypto/tls"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/url"
	"regexp"
	"strings"
	"sync"
	"time"
)

var validID = regexp.MustCompile(`^[A-Za-z0-9-]{4,64}$`)

type talker struct {
	id, name string
	ch       chan []byte
}

type hub struct {
	mu    sync.Mutex
	peers map[string]*talker
}

func newHub() *hub { return &hub{peers: map[string]*talker{}} }

type talkRelay struct {
	local    *hub
	upstream *url.URL
	client   *http.Client
}

func newTalkRelay(local *hub, upstream string) (*talkRelay, error) {
	r := &talkRelay{local: local}
	if strings.TrimSpace(upstream) == "" {
		return r, nil
	}
	u, err := url.Parse(strings.TrimRight(upstream, "/"))
	if err != nil {
		return nil, err
	}
	r.upstream = u
	r.client = &http.Client{Transport: &http.Transport{
		TLSClientConfig:       &tls.Config{InsecureSkipVerify: true}, // node certificates are self-signed
		ResponseHeaderTimeout: 5 * time.Second,
	}}
	return r, nil
}

func (r *talkRelay) target(path, rawQuery string) string {
	u := *r.upstream
	u.Path = path
	u.RawQuery = rawQuery
	return u.String()
}

type flushWriter struct {
	w http.ResponseWriter
	f http.Flusher
}

func (w flushWriter) Write(p []byte) (int, error) {
	n, err := w.w.Write(p)
	w.f.Flush()
	return n, err
}

// events keeps the page on this node while joining the mesh-wide Talk room.
// If the coordinator is absent, Talk still works between clients on this node.
func (r *talkRelay) events(w http.ResponseWriter, req *http.Request) {
	if r.upstream == nil {
		r.local.events(w, req)
		return
	}
	up, err := http.NewRequestWithContext(req.Context(), http.MethodGet, r.target("/events", req.URL.RawQuery), nil)
	if err != nil {
		r.local.events(w, req)
		return
	}
	resp, err := r.client.Do(up)
	if err != nil {
		log.Printf("talk: coordinator unavailable, using local room: %v", err)
		r.local.events(w, req)
		return
	}
	defer resp.Body.Close()
	if resp.StatusCode >= 500 {
		r.local.events(w, req)
		return
	}
	w.Header().Set("Content-Type", resp.Header.Get("Content-Type"))
	w.Header().Set("Cache-Control", "no-cache")
	w.WriteHeader(resp.StatusCode)
	flusher, ok := w.(http.Flusher)
	if !ok {
		return
	}
	_, _ = io.Copy(flushWriter{w: w, f: flusher}, resp.Body)
}

func (r *talkRelay) signal(w http.ResponseWriter, req *http.Request) {
	if r.upstream == nil {
		r.local.signal(w, req)
		return
	}
	body, err := io.ReadAll(io.LimitReader(req.Body, 64<<10))
	if err != nil {
		http.Error(w, "bad body", http.StatusBadRequest)
		return
	}
	up, err := http.NewRequestWithContext(req.Context(), http.MethodPost, r.target("/signal", ""), bytes.NewReader(body))
	if err == nil {
		up.Header.Set("Content-Type", "application/json")
		var resp *http.Response
		resp, err = r.client.Do(up)
		if err == nil {
			defer resp.Body.Close()
			w.WriteHeader(resp.StatusCode)
			_, _ = io.Copy(w, resp.Body)
			return
		}
	}
	log.Printf("talk: coordinator unavailable, using local room: %v", err)
	req.Body = io.NopCloser(bytes.NewReader(body))
	r.local.signal(w, req)
}

// count keeps the count source in the same room as Talk. Point nodes proxy
// this control to the coordinator; otherwise they would start an isolated
// local count source while their browsers listen to the coordinator's room.
func (r *talkRelay) count(local http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, req *http.Request) {
		if r.upstream == nil {
			local(w, req)
			return
		}
		body, err := io.ReadAll(io.LimitReader(req.Body, 1024))
		if err != nil {
			http.Error(w, "bad body", http.StatusBadRequest)
			return
		}
		up, err := http.NewRequestWithContext(
			req.Context(), req.Method, r.target("/api/count", req.URL.RawQuery), bytes.NewReader(body),
		)
		if err == nil {
			up.Header.Set("Content-Type", req.Header.Get("Content-Type"))
			var resp *http.Response
			resp, err = r.client.Do(up)
			if err == nil {
				defer resp.Body.Close()
				w.Header().Set("Content-Type", resp.Header.Get("Content-Type"))
				w.Header().Set("Cache-Control", "no-store")
				w.WriteHeader(resp.StatusCode)
				_, _ = io.Copy(w, resp.Body)
				return
			}
		}
		log.Printf("count: coordinator unavailable, using local source: %v", err)
		req.Body = io.NopCloser(bytes.NewReader(body))
		local(w, req)
	}
}

func readSSEData(rd *bufio.Reader) ([]byte, error) {
	for {
		line, err := rd.ReadString('\n')
		if err != nil {
			return nil, err
		}
		if strings.HasPrefix(line, "data:") {
			return []byte(strings.TrimSpace(strings.TrimPrefix(line, "data:"))), nil
		}
	}
}

// joinCount lets a count source running on any node join the coordinator's
// room as a real peer. Its WebRTC audio therefore originates on that node.
func (r *talkRelay) joinCount(p *talker) ([]map[string]string, func(), error) {
	if r.upstream == nil {
		others, _ := r.local.join(p)
		return others, func() { r.local.leave(p) }, nil
	}
	ctx, cancel := context.WithCancel(context.Background())
	q := url.Values{"id": {p.id}, "name": {p.name}}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, r.target("/events", q.Encode()), nil)
	if err != nil {
		cancel()
		return nil, nil, err
	}
	resp, err := r.client.Do(req)
	if err != nil {
		cancel()
		return nil, nil, err
	}
	if resp.StatusCode != http.StatusOK {
		resp.Body.Close()
		cancel()
		return nil, nil, fmt.Errorf("coordinator returned %s", resp.Status)
	}
	rd := bufio.NewReader(resp.Body)
	first, err := readSSEData(rd)
	if err != nil {
		resp.Body.Close()
		cancel()
		return nil, nil, err
	}
	var welcome struct {
		Type  string              `json:"type"`
		Peers []map[string]string `json:"peers"`
	}
	if err := json.Unmarshal(first, &welcome); err != nil || welcome.Type != "welcome" {
		resp.Body.Close()
		cancel()
		return nil, nil, fmt.Errorf("invalid coordinator welcome")
	}
	go func() {
		defer resp.Body.Close()
		for {
			b, err := readSSEData(rd)
			if err != nil {
				return
			}
			select {
			case p.ch <- b:
			case <-ctx.Done():
				return
			}
		}
	}()
	return welcome.Peers, func() {
		cancel()
		resp.Body.Close()
	}, nil
}

func (r *talkRelay) signalCount(from, to string, data json.RawMessage) bool {
	if r.upstream == nil {
		return r.local.send(to, map[string]any{"type": "signal", "from": from, "data": data})
	}
	body := encode(map[string]any{"from": from, "to": to, "data": data})
	req, err := http.NewRequest(http.MethodPost, r.target("/signal", ""), bytes.NewReader(body))
	if err != nil {
		return false
	}
	req.Header.Set("Content-Type", "application/json")
	resp, err := r.client.Do(req)
	if err != nil {
		return false
	}
	defer resp.Body.Close()
	return resp.StatusCode == http.StatusNoContent
}

func encode(msg any) []byte {
	b, _ := json.Marshal(msg)
	return b
}

// sendLocked queues a message without blocking. Caller holds h.mu.
func (h *hub) sendLocked(p *talker, b []byte) {
	select {
	case p.ch <- b:
	default:
		log.Printf("talk: dropping message for slow peer %s", p.name)
	}
}

func (h *hub) send(id string, msg any) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	p, ok := h.peers[id]
	if ok {
		h.sendLocked(p, encode(msg))
	}
	return ok
}

func (h *hub) broadcastLocked(except string, msg any) {
	b := encode(msg)
	for id, p := range h.peers {
		if id != except {
			h.sendLocked(p, b)
		}
	}
}

// join registers a peer and returns the others already on the channel. If the
// id is already registered (a browser reconnecting), the old stream is closed.
func (h *hub) join(p *talker) (others []map[string]string, rejoin bool) {
	h.mu.Lock()
	defer h.mu.Unlock()
	old := h.peers[p.id]
	h.peers[p.id] = p
	for id, q := range h.peers {
		if id != p.id {
			others = append(others, map[string]string{"id": id, "name": q.name})
		}
	}
	if old != nil {
		close(old.ch)
		return others, true
	}
	h.broadcastLocked(p.id, map[string]string{"type": "join", "id": p.id, "name": p.name})
	return others, false
}

func (h *hub) leave(p *talker) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.peers[p.id] == p {
		delete(h.peers, p.id)
		h.broadcastLocked(p.id, map[string]string{"type": "leave", "id": p.id})
	}
}

func (h *hub) events(w http.ResponseWriter, r *http.Request) {
	id := r.URL.Query().Get("id")
	name := strings.TrimSpace(r.URL.Query().Get("name"))
	if !validID.MatchString(id) {
		http.Error(w, "bad id", http.StatusBadRequest)
		return
	}
	if name == "" {
		name = "guest"
	}
	if len(name) > 32 {
		name = name[:32]
	}
	flusher, ok := w.(http.Flusher)
	if !ok {
		http.Error(w, "streaming unsupported", http.StatusInternalServerError)
		return
	}
	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache")

	p := &talker{id: id, name: name, ch: make(chan []byte, 256)}
	others, rejoin := h.join(p)
	if !rejoin {
		log.Printf("talk: %s joined from %s", name, r.RemoteAddr)
	}
	w.Write([]byte("data: " + string(encode(map[string]any{"type": "welcome", "id": id, "peers": others})) + "\n\n"))
	flusher.Flush()

	ping := time.NewTicker(15 * time.Second)
	defer ping.Stop()
	for {
		select {
		case b, ok := <-p.ch:
			if !ok {
				return // replaced by a newer stream from the same browser
			}
			if _, err := w.Write([]byte("data: " + string(b) + "\n\n")); err != nil {
				h.leave(p)
				return
			}
			flusher.Flush()
		case <-ping.C:
			if _, err := w.Write([]byte(": ping\n\n")); err != nil {
				h.leave(p)
				return
			}
			flusher.Flush()
		case <-r.Context().Done():
			h.leave(p)
			log.Printf("talk: %s left", name)
			return
		}
	}
}

func (h *hub) signal(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "POST only", http.StatusMethodNotAllowed)
		return
	}
	var m struct {
		From string          `json:"from"`
		To   string          `json:"to"`
		Data json.RawMessage `json:"data"`
	}
	if err := json.NewDecoder(io.LimitReader(r.Body, 64<<10)).Decode(&m); err != nil {
		http.Error(w, "bad json", http.StatusBadRequest)
		return
	}
	if !validID.MatchString(m.From) || !validID.MatchString(m.To) {
		http.Error(w, "bad id", http.StatusBadRequest)
		return
	}
	if !h.send(m.To, map[string]any{"type": "signal", "from": m.From, "data": m.Data}) {
		http.Error(w, "peer not found", http.StatusNotFound)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}
