package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"

	lm "github.com/Ikaleio/dubias/sdk/go"
	"github.com/yetone/magpie/internal/fingerprint"
)

var bank = flag.String("quality-data", "", "local detector directory")

const fixture = `{"data":[
{"id":"first","label":"First","kind":"account","provider":"codex","on":true,"pin":"codex/first","models":["gpt-6.3-astra"]},
{"id":"spare","label":"Spare","kind":"account","provider":"codex","on":false,"pin":"codex/spare","models":["codex/gpt-6.3-astra"]},
{"id":"absent","kind":"account","provider":"codex","on":true,"pin":"codex/absent","models":["other"]}]}`

func fake(t *testing.T, h http.HandlerFunc) gateway {
	s := httptest.NewServer(h)
	t.Cleanup(s.Close)
	dir := t.TempDir()
	cfg := filepath.Join(dir, ".config", "magpie")
	if err := os.MkdirAll(cfg, 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(cfg, "gateway.json"), []byte(fmt.Sprintf(`{"addr":%q}`, s.Listener.Addr().String())), 0600); err != nil {
		t.Fatal(err)
	}
	g, err := localGateway(dir)
	if err != nil {
		t.Fatal(err)
	}
	return g
}

func TestInventoryAndSelection(t *testing.T) {
	g := fake(t, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "GET" || r.URL.RequestURI() != inventory {
			t.Error("unexpected request")
		}
		fmt.Fprint(w, fixture)
	})
	a, err := g.list(context.Background())
	if err != nil || len(a) != 3 || a[0].Off || !a[1].Off || !a[1].Supported || a[2].Supported {
		t.Fatal(a, err)
	}
	for _, p := range []selection{{"spare", false}, {"first", true}, {"absent", false}, {"missing", false}} {
		ch, _ := lm.GenerateChallenges(1)
		_, err := (checker{gateway: g}).ask(context.Background(), p, ch[0])
		if err == nil || err.Error() != "changed" {
			t.Fatal("unexpected POST", p, err)
		}
	}
}

func TestRefuseRedirect(t *testing.T) {
	var count atomic.Int32
	g := fake(t, func(w http.ResponseWriter, r *http.Request) {
		if count.Add(1) == 1 {
			http.Redirect(w, r, "/elsewhere", 307)
		}
	})
	if _, err := g.list(context.Background()); err == nil || count.Load() != 1 {
		t.Fatal(err, count.Load())
	}
}

func TestOffOnly(t *testing.T) {
	if *bank == "" {
		t.Skip("pass -quality-data")
	}
	samples, err := fingerprint.Holdout(*bank)
	if err != nil {
		t.Fatal(err)
	}
	for _, tt := range []struct {
		truth, kind, reason string
		calls               int32
	}{{model, "match", "", 3}, {fingerprint.Luna, "mismatch", "", 3}, {"529", "unknown", "HTTP 529", 1}, {"switch", "unknown", "changed", 1}, {"partial", "unknown", "incomplete", 1}} {
		t.Run(tt.truth, func(t *testing.T) {
			var n atomic.Int32
			g := fake(t, func(w http.ResponseWriter, r *http.Request) {
				if r.URL.RequestURI() == inventory && r.Method == "GET" {
					data := fixture
					if tt.truth == "switch" && n.Load() > 0 {
						data = strings.Replace(data, `"on":false`, `"on":true`, 1)
					}
					fmt.Fprint(w, data)
					return
				}
				if r.Method != "POST" || r.URL.Path != "/v1/responses" || r.Header.Get("X-Magpie-Account") != "codex/spare" {
					t.Error("incorrect pin or route")
				}
				var body struct {
					Model string
					Input []any
					Store *bool
				}
				if json.NewDecoder(r.Body).Decode(&body) != nil || body.Model != qualified || len(body.Input) != 1 || body.Store == nil || *body.Store {
					t.Error("wrong request")
				}
				i := n.Add(1)
				if tt.truth == "529" {
					w.WriteHeader(529)
					return
				}
				if tt.truth == "partial" {
					fmt.Fprint(w, "data: {}\n\n")
					return
				}
				truth := tt.truth
				if truth == "switch" {
					truth = model
				}
				answer := samples[truth+"/group-1"][(i-1)%3].Text
				enc, _ := json.Marshal(answer)
				fmt.Fprintf(w, `data: {"type":"response.completed","response":{"status":"completed","output":[{"role":"assistant","type":"message","content":[{"type":"output_text","text":%s}]}]}}`+"\n\n", enc)
			})
			var last event
			err := run(g, *bank, strings.NewReader(`{"action":"check","selected":[{"id":"spare","off":true}]}`), func(e event) { last = e })
			if err != nil || last.ID != "spare" || last.Kind != tt.kind || last.Reason != tt.reason || n.Load() != tt.calls {
				t.Fatal(last, err, n.Load())
			}
		})
	}
}
