package main

import (
	"bytes"
	"crypto/tls"
	"io"
	"net"
	"net/http"
	"sort"
	"time"
)

// countController starts the count source on a selected mesh node. Each node
// serves /api/count/local; this controller only proxies to known Haven nodes.
type countController struct {
	local  *countSource
	col    *collector
	client *http.Client
}

func newCountController(local *countSource, col *collector) *countController {
	return &countController{
		local: local,
		col:   col,
		client: &http.Client{
			Timeout: 8 * time.Second,
			Transport: &http.Transport{
				TLSClientConfig: &tls.Config{InsecureSkipVerify: true}, // node certificates are self-signed
			},
		},
	}
}

func (c *countController) selfIP() string {
	c.col.mu.Lock()
	defer c.col.mu.Unlock()
	return c.col.selfIP
}

func (c *countController) target(value string) *nodeReading {
	if value == "" {
		return nil
	}
	for _, n := range c.col.snapshot() {
		if n.err == "" && n.ip != "" && (n.ip == value || n.host == value) {
			return n
		}
	}
	return nil
}

func (c *countController) nodes(w http.ResponseWriter, r *http.Request) {
	c.col.fresh(10 * time.Second)
	self := c.selfIP()
	type item struct {
		N    string `json:"n"`
		IP   string `json:"ip"`
		Here bool   `json:"here,omitempty"`
	}
	out := []item{}
	for _, n := range c.col.snapshot() {
		if n.err == "" && n.ip != "" && n.host != "" {
			out = append(out, item{N: n.host, IP: n.ip, Here: n.ip == self})
		}
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].Here != out[j].Here {
			return out[i].Here
		}
		return out[i].N < out[j].N
	})
	writeJSON(w, map[string]any{"nodes": out})
}

func (c *countController) handler(w http.ResponseWriter, r *http.Request) {
	target := c.target(r.URL.Query().Get("node"))
	if target == nil {
		if r.URL.Query().Get("node") != "" {
			http.Error(w, "node not available", http.StatusNotFound)
			return
		}
		c.local.handler(w, r)
		return
	}
	if target.ip == c.selfIP() {
		c.local.handler(w, r)
		return
	}

	body, err := io.ReadAll(io.LimitReader(r.Body, 1024))
	if err != nil {
		http.Error(w, "bad body", http.StatusBadRequest)
		return
	}
	url := "https://" + net.JoinHostPort(target.ip, "8444") + "/api/count/local"
	req, err := http.NewRequestWithContext(r.Context(), r.Method, url, bytes.NewReader(body))
	if err != nil {
		http.Error(w, "bad request", http.StatusBadRequest)
		return
	}
	req.Header.Set("Content-Type", r.Header.Get("Content-Type"))
	resp, err := c.client.Do(req)
	if err != nil {
		http.Error(w, "node did not answer", http.StatusBadGateway)
		return
	}
	defer resp.Body.Close()
	w.Header().Set("Content-Type", resp.Header.Get("Content-Type"))
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(resp.StatusCode)
	_, _ = io.Copy(w, resp.Body)
}
