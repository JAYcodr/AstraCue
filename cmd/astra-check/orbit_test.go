package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"sync/atomic"
	"testing"
	"time"

	"astracue/cmd/astra-check/internal/fingerprint"
)

func TestOrbitWindows(t *testing.T) {
	now := time.Now()
	a := account{ID: "abc", Plan: "Plus", Models: []string{luna6}}
	var used, week float64
	q := orbitQuota{Pin: "codex/abc", Provider: "codex", Windows: []orbitSpan{{Name: "5 hours", Used: &used}, {Name: "7 days", Used: &week}}}
	check := func(allowed bool, reset int64, stale bool) {
		t.Helper()
		s, ok := q.slot(a, now)
		if ok != allowed || ok && (s.Reset != reset || s.Stale != stale) {
			t.Fatal(s, ok)
		}
	}
	check(true, 0, false)
	a.Off = true
	check(false, 0, false)
	a.Off = false
	a.Plan = "free"
	check(false, 0, false)
	a.Plan = "Plus"
	week = 100
	check(false, 0, false)
	if slot, ok := q.slot(a, now); ok || slot.Skip != "week" || *slot.WeekUsed != 100 || *slot.FiveUsed != 0 {
		t.Fatal(slot)
	}
	week = 4
	used = 100
	q.Windows[0].ResetsAt = now.Add(time.Hour)
	check(true, now.Add(time.Hour).Unix(), false)
	q.Windows[0].ResetsAt = now.Add(-time.Second)
	check(true, 0, true)
	q.Windows[0].ResetsAt = now.Add(5 * time.Hour)
	used = 0
	check(true, 0, false)
	q.LastServedAt = now
	check(true, now.Add(5*time.Hour).Unix(), false)
	q.Pin = "codex/another"
	check(false, 0, false)
}
func TestOrbitThreeRequests(t *testing.T) {
	if *bank == "" {
		t.Skip("pass -quality-data")
	}
	samples, err := fingerprint.Holdout(*bank)
	if err != nil {
		t.Fatal(err)
	}
	answers := samples[fingerprint.Luna+"/group-1"]
	var calls atomic.Int32
	var fail, disable, exhausted atomic.Bool
	g := fake(t, func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/v1/magpie/accounts":
			if disable.Load() && calls.Load() > 0 {
				fmt.Fprint(w, `{"data":[{"id":"a","kind":"account","provider":"codex","pin":"codex/a","on":false,"plan":"plus","models":["codex/gpt-6-luna"]}]}`)
				return
			}
			fmt.Fprint(w, `{"data":[{"id":"a","kind":"account","provider":"codex","pin":"codex/a","on":true,"plan":"plus","models":["codex/gpt-6-luna"]}]}`)
		case "/v1/magpie/quotas":
			if exhausted.Load() {
				fmt.Fprint(w, `{"data":[{"provider":"codex","pin":"codex/a","windows":[{"name":"5 hours","used":0},{"name":"7 days","used":100}]}]}`)
				return
			}
			fmt.Fprint(w, `{"data":[{"provider":"codex","pin":"codex/a","windows":[{"name":"5 hours","used":0}]}]}`)
		case "/v1/responses":
			var body struct{ Model string }
			if json.NewDecoder(r.Body).Decode(&body) != nil || body.Model != "codex/"+luna6 || r.Header.Get("X-Magpie-Account") != "codex/a" {
				t.Error("wrong request")
			}
			i := calls.Add(1)
			if fail.Load() {
				w.WriteHeader(529)
				return
			}
			enc, _ := json.Marshal(answers[(i-1)%3].Text)
			fmt.Fprintf(w, `{"status":"completed","output":[{"role":"assistant","type":"message","content":[{"type":"output_text","text":%s}]}]}`, enc)
		default:
			t.Error("unexpected route")
		}
	})
	cmd := command{Action: "warm", Selected: []selection{{ID: "a"}}}
	exhausted.Store(true)
	if err := runOrbit(context.Background(), g, *bank, cmd, func(event) {}); err == nil || err.Error() != "changed" || calls.Load() != 0 {
		t.Fatal("excluded account reached warm", err, calls.Load())
	}
	exhausted.Store(false)
	for _, tc := range []struct {
		failure, off bool
		count        int32
		kind         string
	}{{false, false, 3, "mismatch"}, {true, false, 1, "unknown"}, {false, true, 1, "unknown"}} {
		fail.Store(tc.failure)
		disable.Store(tc.off)
		calls.Store(0)
		var e event
		if err := runOrbit(context.Background(), g, *bank, cmd, func(v event) { e = v }); err != nil {
			t.Fatal(err)
		}
		if calls.Load() != tc.count || e.Kind != tc.kind {
			t.Fatalf("calls=%d result=%s prediction=%s reason=%s", calls.Load(), e.Kind, e.Prediction, e.Reason)
		}
	}
}
