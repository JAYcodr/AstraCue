package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"testing"
	"time"

	"astracue/cmd/astra-check/internal/fingerprint"
	lm "github.com/Ikaleio/dubias/sdk/go"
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
	a, err := g.list(context.Background(), func(m string) bool { return m == defaultModel })
	if err != nil || len(a) != 3 || a[0].Off || !a[1].Off || !a[1].Supported || a[2].Supported {
		t.Fatal(a, err)
	}
	for _, p := range []selection{{"spare", false}, {"first", true}, {"absent", false}, {"missing", false}} {
		ch, _ := lm.GenerateChallenges(1)
		_, err := (checker{gateway: g, model: defaultModel, detector: &fingerprint.Detector{Models: []string{defaultModel}}}).ask(context.Background(), p, ch[0])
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
	if _, err := g.list(context.Background(), func(m string) bool { return m == defaultModel }); err == nil || count.Load() != 1 {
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
	}{{defaultModel, "match", "", 3}, {fingerprint.Luna, "mismatch", "", 3}, {"529", "unknown", "HTTP 529", 1}, {"switch", "unknown", "changed", 1}, {"partial", "unknown", "incomplete", 1}} {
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
				if json.NewDecoder(r.Body).Decode(&body) != nil || body.Model != "codex/"+defaultModel || len(body.Input) != 1 || body.Store == nil || *body.Store {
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
					truth = defaultModel
				}
				answer := samples[truth+"/group-1"][(i-1)%3].Text
				enc, _ := json.Marshal(answer)
				fmt.Fprintf(w, `data: {"type":"response.completed","response":{"status":"completed","output":[{"role":"assistant","type":"message","content":[{"type":"output_text","text":%s}]}]}}`+"\n\n", enc)
			})
			var last event
			err := run(context.Background(), g, *bank, strings.NewReader(`{"action":"check","selected":[{"id":"spare","off":true}]}`), func(e event) { last = e })
			if tt.kind != "unknown" && (last.Confidence == nil || len(last.TopCandidates) != 3 || last.ValidNumbers < 1 || last.TopCandidates[0].Model != last.Prediction) {
				t.Fatal(last)
			}
			if err != nil || last.ID != "spare" || last.Kind != tt.kind || last.Reason != tt.reason || n.Load() != tt.calls {
				t.Fatal(last, err, n.Load())
			}
		})
	}
}

func testBank(t *testing.T) string {
	t.Helper()
	dir := *bank
	if dir == "" {
		dir = "../../AstraCue.app/Contents/Resources/bank"
	}
	path, err := filepath.Abs(dir)
	if err != nil {
		t.Fatal(err)
	}
	return path
}

const second = "gpt-5.6-luna"

func inventoryForTest() string {
	return strings.ReplaceAll(strings.ReplaceAll(fixture, `"other"`, `"codex/gpt-5.6-luna","other"`), `"models":[`, `"models":["gpt-5.6-luna","codex/gpt-5.6-luna",`)
}
func TestModels(t *testing.T) {
	var posts atomic.Int32
	g := fake(t, func(w http.ResponseWriter, r *http.Request) {
		if r.Method == "POST" {
			posts.Add(1)
			w.WriteHeader(529)
			return
		}
		fmt.Fprint(w, inventoryForTest())
	})
	var e event
	send := func(v event) { e = v }
	runCmd := func(cmd string) error { return run(t.Context(), g, testBank(t), strings.NewReader(cmd), send) }
	if err := runCmd(`{"action":"list"}`); err != nil {
		t.Fatal(err)
	}
	if len(e.Accounts) != 3 || !slices.Equal(e.Accounts[0].Models, []string{second, defaultModel}) || !slices.Equal(e.Accounts[2].Models, []string{second}) {
		t.Fatal(e)
	}
	if err := runCmd(`{"action":"check","model":"gpt-6.3-astra","selected":[{"id":"absent"}]}`); err != nil || e.Reason != "changed" {
		t.Fatal(e, err)
	}
	if err := runCmd(`{"action":"check","model":"other","selected":[{"id":"first"}]}`); err == nil || posts.Load() != 0 {
		t.Fatal(err, posts.Load())
	}
	for _, cmd := range []string{
		`{"action":"check","selected":[{"id":"first"}],"concurrency":9}`,
		`{"action":"check","selected":[{"id":"first"}],"concurrency":-1}`,
		`{"action":"check","selected":[{"id":"first"},{"id":"first"}]}`,
	} {
		if err := runCmd(cmd); err == nil {
			t.Fatal(cmd)
		}
	}
}

const parallelCmd = `{"action":"check","model":"codex/gpt-5.6-luna","concurrency":2,"selected":[{"id":"first"},{"id":"spare","off":true},{"id":"absent"}]}`

func TestParallelAccounts(t *testing.T) {
	var mu sync.Mutex
	active := map[string]bool{}
	peak := 0
	ready := make(chan struct{})
	var once sync.Once
	g := fake(t, func(w http.ResponseWriter, r *http.Request) {
		if r.Method == "GET" {
			fmt.Fprint(w, inventoryForTest())
			return
		}
		var body struct{ Model string }
		if json.NewDecoder(r.Body).Decode(&body) != nil || body.Model != "codex/"+second {
			t.Error("wrong model")
		}
		id := r.Header.Get("X-Magpie-Account")
		mu.Lock()
		if active[id] {
			t.Error("overlap on", id)
		}
		active[id] = true
		peak = max(peak, len(active))
		if peak == 2 {
			once.Do(func() { close(ready) })
		}
		mu.Unlock()
		select {
		case <-ready:
		case <-time.After(3 * time.Second):
			t.Error("no overlap")
		}
		mu.Lock()
		delete(active, id)
		mu.Unlock()
		fmt.Fprint(w, `{"status":"completed","output":[{"role":"assistant","type":"message","content":[{"type":"output_text","text":"1 2 3"}]}]}`)
	})
	var buf bytes.Buffer
	enc := json.NewEncoder(&buf)
	err := run(t.Context(), g, testBank(t), strings.NewReader(parallelCmd), func(e event) {
		if err := enc.Encode(e); err != nil {
			t.Error(err)
		}
	})
	if err != nil {
		t.Fatal(err)
	}
	mu.Lock()
	defer mu.Unlock()
	if peak != 2 {
		t.Fatal(peak)
	}
	counts := map[string]int{}
	for _, line := range strings.Split(strings.TrimSpace(buf.String()), "\n") {
		var e struct {
			ID, Kind, Model string
			Question        int
		}
		if json.Unmarshal([]byte(line), &e) != nil || e.Model != second {
			t.Fatal(line)
		}
		counts[e.ID]++
		if e.Kind == "progress" {
			if e.Question != counts[e.ID] {
				t.Fatal(line)
			}
		} else if e.Kind != "unknown" || counts[e.ID] != 4 || !strings.Contains(line, `"top_candidates":[]`) || !strings.Contains(line, `"confidence":null`) || !strings.Contains(line, `"valid_numbers":0`) {
			t.Fatal(line)
		}
	}
	for _, id := range []string{"first", "spare", "absent"} {
		if counts[id] != 4 {
			t.Fatal(counts)
		}
	}
}

func TestCancelInflight(t *testing.T) {
	for _, mode := range []string{"context", "command"} {
		t.Run(mode, func(t *testing.T) {
			started, stopped := make(chan struct{}, 4), make(chan struct{}, 4)
			var posts atomic.Int32
			g := fake(t, func(w http.ResponseWriter, r *http.Request) {
				if r.Method == "GET" {
					fmt.Fprint(w, inventoryForTest())
					return
				}
				io.Copy(io.Discard, r.Body)
				posts.Add(1)
				started <- struct{}{}
				select {
				case <-r.Context().Done():
					stopped <- struct{}{}
				case <-time.After(5 * time.Second):
					t.Error("request still running")
				}
			})
			ctx, cancel := context.WithCancel(t.Context())
			defer cancel()
			in, out := io.Pipe()
			defer out.Close()
			defer in.Close()
			done := make(chan error, 1)
			dir := testBank(t)
			go func() { done <- run(ctx, g, dir, in, func(event) {}) }()
			fmt.Fprintln(out, parallelCmd)
			for range 2 {
				select {
				case <-started:
				case err := <-done:
					t.Fatal(err)
				case <-time.After(20 * time.Second):
					t.Fatal("start timeout")
				}
			}
			if mode == "context" {
				cancel()
			} else {
				fmt.Fprintln(out, `{"action":"cancel"}`)
			}
			select {
			case err := <-done:
				if !errors.Is(err, context.Canceled) {
					t.Fatal(err)
				}
			case <-time.After(2 * time.Second):
				t.Fatal("cancel timeout")
			}
			for range 2 {
				select {
				case <-stopped:
				case <-time.After(time.Second):
					t.Fatal("request not canceled")
				}
			}
			if posts.Load() != 2 {
				t.Fatal(posts.Load())
			}
		})
	}
}

// Exercise the signal handler in the actual packaged helper, without using the user's gateway.
func TestPackagedSIGTERM(t *testing.T) {
	binary := "../../AstraCue.app/Contents/MacOS/astra-check"
	if _, err := os.Stat(binary); os.IsNotExist(err) {
		t.Skip("no packaged helper")
	}
	started, closed := make(chan struct{}, 4), make(chan struct{}, 4)
	var posts atomic.Int32
	g := fake(t, func(w http.ResponseWriter, r *http.Request) {
		if r.Method == "GET" {
			fmt.Fprint(w, inventoryForTest())
			return
		}
		io.Copy(io.Discard, r.Body)
		posts.Add(1)
		started <- struct{}{}
		select {
		case <-r.Context().Done():
			closed <- struct{}{}
		case <-time.After(5 * time.Second):
			t.Error("connection not closed")
		}
	})
	home := t.TempDir()
	dir := filepath.Join(home, ".config", "magpie")
	if err := os.MkdirAll(dir, 0700); err != nil {
		t.Fatal(err)
	}
	cfg, _ := json.Marshal(map[string]string{"addr": strings.TrimPrefix(g.base, "http://")})
	if err := os.WriteFile(filepath.Join(dir, "gateway.json"), cfg, 0600); err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(t.Context(), 15*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, binary)
	cmd.Env = []string{"HOME=" + home}
	cmd.Stdin = strings.NewReader(strings.Replace(parallelCmd, `,"concurrency":2`, "", 1))
	var stdout bytes.Buffer
	cmd.Stdout = &stdout
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	done := make(chan error, 1)
	go func() { done <- cmd.Wait() }()
	for range 3 {
		select {
		case <-started:
		case err := <-done:
			t.Fatal(err, stdout.String())
		case <-ctx.Done():
			t.Fatal("default concurrency timeout")
		}
	}
	start := time.Now()
	if err := cmd.Process.Signal(syscall.SIGTERM); err != nil {
		t.Fatal(err)
	}
	select {
	case <-done:
		if cmd.ProcessState.ExitCode() != 1 || !strings.Contains(stdout.String(), `"reason":"cancel"`) || strings.Contains(stdout.String(), `"kind":"unknown"`) {
			t.Fatal(stdout.String())
		}
	case <-time.After(2 * time.Second):
		t.Fatal("SIGTERM timeout")
	}
	for range 3 {
		select {
		case <-closed:
		case <-time.After(time.Second):
			t.Fatal("request not canceled")
		}
	}
	if posts.Load() != 3 {
		t.Fatal(posts.Load())
	}
	t.Logf("SIGTERM: three HTTP requests closed in %v", time.Since(start))
}
