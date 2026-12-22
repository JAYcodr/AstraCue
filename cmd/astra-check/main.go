package main

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"os"
	"os/signal"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"syscall"
	"time"

	"astracue/cmd/astra-check/internal/fingerprint"
	lm "github.com/Ikaleio/dubias/sdk/go"
)

type details struct {
	Confidence    *float64            `json:"confidence"`
	TopCandidates []lm.AnalysisResult `json:"top_candidates"`
	ValidNumbers  int                 `json:"valid_numbers"`
}
type event struct {
	Pool    []orbitSlot `json:"pool,omitempty"`
	Seconds int64       `json:"seconds,omitempty"`
	Retried bool        `json:"retried,omitempty"`
	*details
	Model      string    `json:"model,omitempty"`
	Kind       string    `json:"kind"`
	Accounts   []account `json:"accounts,omitempty"`
	ID         string    `json:"id,omitempty"`
	Question   int       `json:"question,omitempty"`
	Reason     string    `json:"reason,omitempty"`
	Prediction string    `json:"prediction,omitempty"`
}

type selection struct {
	ID  string
	Off bool
}

type checker struct {
	wait  func(event) bool
	model string
	gateway
	detector *fingerprint.Detector
	emit     func(event)
}

func (c checker) ask(ctx context.Context, pick selection, ch lm.Challenge) (lm.Output, error) {
	req, err := lm.BuildRequest(lm.DetectConfig{BaseURL: c.base + "/v1", APIKey: "magpie", Model: "codex/" + c.model, Strict: true, Count: 3}, ch.Prompt)
	if err != nil {
		return lm.Output{}, errors.New("challenge")
	}
	req.Body["instructions"] = ""
	req.Body["store"] = false
	body, err := json.Marshal(req.Body)
	if err != nil {
		return lm.Output{}, errors.New("challenge")
	}
	// magpie supports explicit pins even for off accounts. Recheck before
	// each POST, including when the user changes a switch mid-batch.
	rows, err := c.list(ctx, c.detector.Covers)
	if err != nil {
		return lm.Output{}, err
	}
	if !slices.ContainsFunc(rows, func(a account) bool {
		return a.ID == pick.ID && a.Off == pick.Off && slices.Contains(a.Models, c.model)
	}) {
		return lm.Output{}, errors.New("changed")
	}
	ctx, cancel := context.WithTimeout(ctx, 90*time.Second)
	defer cancel()
	raw, err := c.request(ctx, "/v1/responses", pick.ID, body)
	if err != nil {
		return lm.Output{}, err
	}
	answer, err := fingerprint.Text(raw)
	if err != nil {
		return lm.Output{}, replyFailure(raw)
	}
	return lm.Output{Text: answer, ExpectedCount: ch.ExpectedCount}, nil
}

func (c checker) check(ctx context.Context, pick selection) event {
	id := pick.ID
	result := event{Kind: "unknown", ID: id, Model: c.model, details: &details{TopCandidates: []lm.AnalysisResult{}}}
	fail := func(reason string) event { result.Reason = reason; return result }
	questions, err := lm.GenerateChallenges(3)
	if err != nil || len(questions) != 3 {
		return fail("challenge")
	}
	seen := map[string]bool{}
	var outputs []lm.Output
	for i, ch := range questions {
		if ctx.Err() != nil {
			return fail("cancel")
		}
		if seen[ch.ID] || seen[ch.Prompt] {
			return fail("challenge")
		}
		seen[ch.ID], seen[ch.Prompt] = true, true
		c.emit(event{Kind: "progress", Model: c.model, ID: id, Question: i + 1})
		answer, err := c.ask(ctx, pick, ch)
		if delay := retryDelay(err); delay > 0 && c.wait != nil {
			if !c.wait(event{Kind: "waiting", Model: c.model, ID: id, Question: i + 1, Seconds: delay, Reason: err.Error()}) {
				return fail("cancel")
			}
			c.emit(event{Kind: "progress", Model: c.model, ID: id, Question: i + 1, Retried: true})
			answer, err = c.ask(ctx, pick, ch)
			if err != nil {
				result.Retried = true
			}
		}
		if err != nil {
			return fail(err.Error())
		}
		outputs = append(outputs, answer)
	}
	s, err := c.detector.Analyze(outputs)
	if err != nil {
		return fail("score")
	}
	result.Prediction = s.Prediction
	result.Confidence = s.Probability
	result.TopCandidates = append(result.TopCandidates, s.Results[:min(3, len(s.Results))]...)
	for i, d := range s.Diagnostics {
		if d.Accepted {
			result.ValidNumbers += min(d.ParsedNumbers, outputs[i].ExpectedCount)
		}
	}
	switch c.detector.Decide(c.model, s) {
	case "passed":
		result.Kind = "match"
	case "isolated":
		result.Kind = "mismatch"
	default:
		result.Reason = "evidence"
	}
	return result
}

type retryKey struct {
	id       string
	question int
}
type command struct {
	Fresh         bool
	Retry         bool
	Action, Model string
	Concurrency   int
	Selected      []selection
}

func run(ctx context.Context, g gateway, bank string, input io.Reader, emit func(event)) error {
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	dec := json.NewDecoder(io.LimitReader(input, 1<<20))
	var cmd command
	invalid := errors.New("selection")
	if dec.Decode(&cmd) != nil {
		return invalid
	}
	if cmd.Action == "orbit" || cmd.Action == "warm" {
		return runOrbit(ctx, g, bank, cmd, emit)
	}
	if cmd.Action == "list" {
		rows, err := g.list(ctx, func(string) bool { return true })
		if err != nil {
			return err
		}
		index, err := fingerprint.Index(bank)
		if err != nil {
			return errors.New("bank")
		}
		for i := range rows {
			rows[i].Models = slices.DeleteFunc(rows[i].Models, func(m string) bool { return !index.Covers(m) })
			rows[i].Supported = slices.Contains(rows[i].Models, defaultModel)
		}
		emit(event{Kind: "accounts", Accounts: rows})
		return nil
	}
	if cmd.Action != "check" || len(cmd.Selected) == 0 || cmd.Concurrency < 0 || cmd.Concurrency > 8 {
		return invalid
	}
	if cmd.Concurrency == 0 {
		cmd.Concurrency = 3
	}
	if cmd.Model == "" {
		cmd.Model = defaultModel
	}
	cmd.Model = strings.TrimPrefix(cmd.Model, "codex/")
	seen := map[string]bool{}
	for _, pick := range cmd.Selected {
		if pick.ID == "" || seen[pick.ID] {
			return invalid
		}
		seen[pick.ID] = true
	}
	var waiting sync.Map
	go func() {
		for {
			var next struct {
				Action, ID string
				Question   int
			}
			if dec.Decode(&next) != nil {
				return
			}
			if next.Action == "cancel" {
				cancel()
				return
			}
			if next.Action == "retry" {
				if ch, ok := waiting.LoadAndDelete(retryKey{next.ID, next.Question}); ok {
					close(ch.(chan struct{}))
				}
			}
		}
	}()
	d, err := fingerprint.Load(ctx, bank)
	if ctx.Err() != nil {
		return ctx.Err()
	}
	if err != nil {
		return errors.New("bank")
	}
	if !d.Covers(cmd.Model) {
		return errors.New("model")
	}
	var mu sync.Mutex
	send := func(e event) {
		mu.Lock()
		defer mu.Unlock()
		if ctx.Err() == nil {
			emit(e)
		}
	}
	c := checker{model: cmd.Model, gateway: g, detector: d, emit: send}
	if cmd.Retry {
		c.wait = func(e event) bool {
			key := retryKey{e.ID, e.Question}
			wake := make(chan struct{})
			waiting.Store(key, wake)
			defer waiting.Delete(key)
			send(e)
			select {
			case <-ctx.Done():
				return false
			case <-wake:
			case <-time.After(time.Duration(e.Seconds) * time.Second):
			}
			return ctx.Err() == nil
		}
	}
	jobs := make(chan selection)
	var workers sync.WaitGroup
	for range min(cmd.Concurrency, len(cmd.Selected)) {
		workers.Go(func() {
			for pick := range jobs {
				if ctx.Err() != nil {
					return
				}
				send(c.check(ctx, pick))
			}
		})
	}
dispatch:
	for _, pick := range cmd.Selected {
		select {
		case <-ctx.Done():
			break dispatch
		case jobs <- pick:
		}
	}
	close(jobs)
	workers.Wait()
	return ctx.Err()
}

func main() {
	if len(os.Args) == 2 && os.Args[1] == "radio" {
		runRadio()
		return
	}
	if len(os.Args) > 1 && os.Args[1] == "observatory" {
		os.Exit(observe(os.Args[2:]))
	}
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, os.Interrupt)
	defer stop()
	enc := json.NewEncoder(os.Stdout)
	emit := func(e event) {
		if enc.Encode(e) != nil {
			os.Exit(1)
		}
	}
	home, herr := os.UserHomeDir()
	exe, xerr := os.Executable()
	g, err := localGateway(home)
	if herr != nil || xerr != nil {
		err = errors.New("address")
	}
	if err == nil {
		err = run(ctx, g, filepath.Join(filepath.Dir(exe), "..", "Resources", "bank"), os.Stdin, emit)
	}
	if err != nil {
		if errors.Is(err, context.Canceled) {
			err = errors.New("cancel")
		}
		emit(event{Kind: "error", Reason: err.Error()})
		os.Exit(1)
	}
	emit(event{Kind: "end"})
}
