package main

import (
	"context"
	"encoding/json"
	"errors"
	"slices"
	"strings"
	"time"

	"astracue/cmd/astra-check/internal/fingerprint"
)

const luna6 = "gpt-6-luna"

type orbitSlot struct {
	ID        string `json:"id"`
	Reset     int64  `json:"reset"` // zero only for an idle window
	Estimated bool   `json:"estimated,omitempty"`
	Stale     bool   `json:"stale"`
}
type orbitSpan struct {
	Name, Lane             string
	Used                   *float64
	ResetsAt, NotReadSince time.Time
	Aside, Text            bool
}
type orbitQuota struct {
	Provider, Pin, From, Plan, Error, ReadError string
	LastServedAt, ReadAt, AsOf                  time.Time
	Windows                                     []orbitSpan
}

func (q orbitQuota) slot(a account, now time.Time) (orbitSlot, bool) {
	s := orbitSlot{ID: a.ID}
	if a.Off || !slices.Contains(a.Models, luna6) || q.Provider != "codex" || q.From != "" || q.Pin != "codex/"+a.ID || q.Error != "" || q.ReadError != "" {
		return s, false
	}
	if a.Plan == "" && q.Plan == "" {
		return s, false
	}
	for _, p := range []string{a.Plan, q.Plan} {
		if p != "" && !strings.EqualFold(strings.TrimSpace(p), "plus") && !strings.EqualFold(strings.TrimSpace(p), "chatgpt plus") {
			return s, false
		}
	}
	read := q.ReadAt
	if read.IsZero() {
		read = q.AsOf
	}
	s.Stale = !read.IsZero() && now.Sub(read) > 10*time.Minute
	found := false
	for _, w := range q.Windows {
		if w.Aside || w.Lane != "" || w.Text {
			continue
		}
		if w.Name != "5 hours" && w.Name != "7 days" {
			continue
		}
		if w.Used == nil || *w.Used < 0 {
			return s, false
		}
		if !w.NotReadSince.IsZero() {
			s.Stale = true
		}
		if w.Name == "7 days" {
			if *w.Used >= 100 {
				return s, false
			}
			continue
		}
		if found {
			return s, false
		}
		found = true
		if *w.Used > 0 && w.ResetsAt.IsZero() {
			return s, false
		}
		// Magpie's idle Codex estimates slide with the reading. A recent
		// gateway request overrides a rounded 0% until a better read arrives.
		base := read
		if base.IsZero() {
			base = now
		}
		idle := *w.Used == 0 && (w.ResetsAt.IsZero() || w.ResetsAt.Sub(base) >= 290*time.Minute)
		if !idle && w.ResetsAt.After(now) {
			s.Reset = w.ResetsAt.Unix()
		}
		if !w.ResetsAt.IsZero() && !w.ResetsAt.After(now) && *w.Used > 0 {
			s.Stale = true
		}
		// A late request in the previous window must not restart the clock.
		if s.Reset == 0 && q.LastServedAt.Add(10*time.Minute).After(now) && (w.ResetsAt.After(now) || q.LastServedAt.After(w.ResetsAt)) {
			s.Estimated = true
			s.Reset = q.LastServedAt.Add(5 * time.Hour).Unix()
		}
	}
	return s, found
}

func orbitPool(ctx context.Context, g gateway, fresh bool) ([]orbitSlot, error) {
	path := "/v1/magpie/quotas"
	if !fresh {
		path += "?kept=1&holds=0"
	}
	ctx, cancel := context.WithTimeout(ctx, 22*time.Second)
	defer cancel()
	raw, err := g.request(ctx, path, "", nil)
	if err != nil {
		return nil, err
	}
	var cards struct{ Data []orbitQuota }
	if json.Unmarshal(raw, &cards) != nil || cards.Data == nil {
		return nil, errors.New("quota")
	}
	rows, err := g.list(ctx, func(m string) bool { return m == luna6 })
	if err != nil {
		return nil, err
	}
	var result []orbitSlot
	now := time.Now()
	for _, a := range rows {
		for _, q := range cards.Data {
			if slot, ok := q.slot(a, now); ok {
				result = append(result, slot)
				break
			}
		}
	}
	return result, nil
}

func runOrbit(ctx context.Context, g gateway, bank string, cmd command, emit func(event)) error {
	if cmd.Action == "orbit" {
		pool, err := orbitPool(ctx, g, cmd.Fresh)
		if err != nil {
			return err
		}
		emit(event{Kind: "orbit", Pool: pool})
		return nil
	}
	if len(cmd.Selected) != 1 || cmd.Selected[0].Off {
		return errors.New("selection")
	}
	pick := cmd.Selected[0]
	d, err := fingerprint.Load(ctx, bank)
	if err != nil || !d.Covers(luna6) {
		return errors.New("bank")
	}
	pool, err := orbitPool(ctx, g, true)
	if err != nil {
		return err
	}
	if !slices.ContainsFunc(pool, func(s orbitSlot) bool { return s.ID == pick.ID && !s.Stale && s.Reset == 0 }) {
		return errors.New("changed")
	}
	// The full three-question check runs in one window. No wait callback:
	// a transient failure must not add another model request.
	c := checker{model: luna6, gateway: g, detector: d, emit: emit}
	result := c.check(ctx, pick)
	if result.Kind == "mismatch" && result.Prediction != fingerprint.Luna {
		result.Kind, result.Reason = "unknown", "evidence"
	}
	emit(result)
	return nil
}
