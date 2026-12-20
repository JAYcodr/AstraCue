// AstraCue speaks only to the user's local magpie gateway. No provider
// credentials or writable guard state are needed.
package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"time"
)

const (
	defaultModel = "gpt-6.3-astra"
	inventory    = "/v1/magpie/accounts?provider=codex&models=1"
)

type account struct {
	ID        string   `json:"id"`
	Label     string   `json:"label"`
	Plan      string   `json:"plan"`
	Off       bool     `json:"off"`
	Models    []string `json:"models"`
	Supported bool     `json:"supported"`
}

type gateway struct {
	base   string
	client *http.Client
}

func localGateway(home string) (gateway, error) {
	addr := "127.0.0.1:3425"
	b, err := os.ReadFile(filepath.Join(home, ".config", "magpie", "gateway.json"))
	if !errors.Is(err, os.ErrNotExist) {
		var state struct{ Addr string }
		if err != nil || json.Unmarshal(b, &state) != nil {
			return gateway{}, errors.New("address")
		}
		addr = state.Addr
	}
	host, port, err := net.SplitHostPort(addr)
	n, e := strconv.ParseUint(port, 10, 16)
	if err != nil || e != nil || n == 0 || !slices.Contains([]string{"127.0.0.1", "localhost", "0.0.0.0", "::", "::1", ""}, host) {
		return gateway{}, errors.New("address")
	}
	if host == "::1" {
		host = "[::1]"
	} else {
		host = "127.0.0.1"
	}
	return gateway{"http://" + host + ":" + port, &http.Client{
		Transport:     &http.Transport{Proxy: nil},
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}}, nil
}

func (g gateway) request(ctx context.Context, path, id string, body []byte) ([]byte, error) {
	method := http.MethodGet
	if id != "" {
		method = http.MethodPost
	}
	req, err := http.NewRequestWithContext(ctx, method, g.base+path, bytes.NewReader(body))
	if err != nil {
		return nil, errors.New("address")
	}
	req.Header.Set("Authorization", "Bearer magpie")
	req.Header.Set("User-Agent", "AstraCue/1.0")
	if id != "" {
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("X-Magpie-Account", "codex/"+id)
	}
	res, err := g.client.Do(req)
	if err != nil {
		if ctx.Err() != nil {
			return nil, errors.New("timeout")
		}
		return nil, errors.New("connection")
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		return nil, &httpFailure{fmt.Errorf("HTTP %d", res.StatusCode), retryAfter(res.Header.Get("Retry-After"))}
	}
	const limit = 4 << 20
	raw, err := io.ReadAll(io.LimitReader(res.Body, limit+1))
	if ctx.Err() != nil {
		return nil, errors.New("timeout")
	}
	if err != nil {
		return nil, errors.New("connection")
	}
	if len(raw) > limit {
		return nil, errors.New("incomplete")
	}
	return raw, nil
}

func (g gateway) list(ctx context.Context, covers func(string) bool) ([]account, error) {
	ctx, cancel := context.WithTimeout(ctx, 8*time.Second)
	defer cancel()
	raw, err := g.request(ctx, inventory, "", nil)
	if err != nil {
		return nil, err
	}
	var items struct {
		Data []struct {
			Provider, Kind, ID, Pin, Label, User, Plan string
			On                                         *bool
			Models                                     []string
		}
	}
	invalid := errors.New("inventory")
	if json.Unmarshal(raw, &items) != nil || items.Data == nil {
		return nil, invalid
	}
	out := []account{}
	seen := map[string]bool{}
	for _, row := range items.Data {
		if row.Provider != "codex" || row.Kind != "account" {
			continue
		}
		id := row.ID
		key := strings.ToLower(id)
		if id == "" || seen[key] || row.Pin != "codex/"+id || row.On == nil || strings.ContainsAny(id, "/%") ||
			strings.IndexFunc(id, func(r rune) bool { return r < 33 || r > 126 }) >= 0 {
			return nil, invalid
		}
		seen[key] = true
		models := []string{}
		for _, name := range row.Models {
			name = strings.TrimPrefix(name, "codex/")
			if covers(name) {
				models = append(models, name)
			}
		}
		slices.Sort(models)
		models = slices.Compact(models)
		label := strings.TrimSpace(row.Label)
		if label == "" {
			label = row.User
		}
		if label == "" {
			label = id
		}
		out = append(out, account{id, label, row.Plan, !*row.On, models, slices.Contains(models, defaultModel)})
	}
	return out, nil
}
