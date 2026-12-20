package main

import (
	"astracue/cmd/astra-check/internal/fingerprint"
	"bufio"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"sync"
	"testing"
)

func TestRetryDelay(t *testing.T) {
	for _, code := range []string{"timeout", "connection", "HTTP 408", "HTTP 429", "HTTP 502", "HTTP 503", "HTTP 504", "HTTP 529", "HTTP 524"} {
		if retryDelay(errors.New(code)) != 300 {
			t.Fatal(code)
		}
	}
	for _, code := range []string{"changed", "HTTP 401", "HTTP 403", "incomplete", "score"} {
		if retryDelay(errors.New(code)) != 0 {
			t.Fatal(code)
		}
	}
	if retryDelay(&httpFailure{errors.New("HTTP 429"), retryAfter("420")}) != 420 {
		t.Fatal("Retry-After")
	}
	if retryDelay(replyFailure([]byte(`data: {"type":"response.failed","response":{"error":{"code":"server_overloaded"}}}`))) != 300 {
		t.Fatal("stream overload")
	}
}

func TestRetryFlow(t *testing.T) {
	if *bank == "" {
		t.Skip("pass -quality-data")
	}
	samples, err := fingerprint.Holdout(*bank)
	if err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct {
		name, reason string
		posts        int
	}{
		{"recover", "", 4}, {"persistent", "HTTP 529", 3}, {"changed", "changed", 2}, {"stop", "interrupted", 2},
	} {
		t.Run(tc.name, func(t *testing.T) {
			var mu sync.Mutex
			var bodies []string
			g := fake(t, func(w http.ResponseWriter, r *http.Request) {
				mu.Lock()
				defer mu.Unlock()
				if r.Method == "GET" {
					rows := fixture
					if len(bodies) == 2 && tc.name == "changed" {
						rows = strings.Replace(rows, `"on":true`, `"on":false`, 1)
					}
					fmt.Fprint(w, rows)
					return
				}
				raw, _ := io.ReadAll(r.Body)
				bodies = append(bodies, string(raw))
				n := len(bodies)
				if n == 2 || tc.name == "persistent" && n == 3 {
					w.WriteHeader(529)
					return
				}
				if n > 2 {
					n--
				}
				text, _ := json.Marshal(samples[model+"/group-1"][(n-1)%3].Text)
				fmt.Fprintf(w, `{"choices":[{"finish_reason":"stop","message":{"role":"assistant","content":%s}}]}`, text)
			})
			wake := "retry\n"
			if tc.name == "stop" {
				wake = ""
			}
			input := &interactiveInput{strings.NewReader(`{"action":"check","selected":[{"id":"first"}]}`), bufio.NewReader(strings.NewReader(wake))}
			var last event
			waits := 0
			err := run(g, *bank, input, func(e event) {
				if e.Kind == "waiting" {
					waits++
					if e.Question != 2 || e.Seconds != 300 || e.Reason != "HTTP 529" {
						t.Fatal(e)
					}
				}
				last = e
			})
			mu.Lock()
			defer mu.Unlock()
			if err != nil || waits != 1 || len(bodies) != tc.posts || last.Reason != tc.reason || tc.name == "recover" && last.Kind != "match" {
				t.Fatal(err, last, waits, len(bodies))
			}
			if len(bodies) >= 3 && bodies[1] != bodies[2] {
				t.Fatal("challenge changed")
			}
		})
	}
}
