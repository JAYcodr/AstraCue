package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"os"
	"path/filepath"
	"slices"
	"time"

	"astracue/cmd/astra-check/internal/fingerprint"
	lm "github.com/Ikaleio/dubias/sdk/go"
)

type event struct {
	Seconds    int64     `json:"seconds,omitempty"`
	Retried    bool      `json:"retried,omitempty"`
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
	gateway
	wait     func(event) bool
	detector *fingerprint.Detector
	emit     func(event)
}

func (c checker) ask(ctx context.Context, pick selection, ch lm.Challenge) (lm.Output, error) {
	req, err := lm.BuildRequest(lm.DetectConfig{BaseURL: c.base + "/v1", APIKey: "magpie", Model: qualified, Strict: true, Count: 3}, ch.Prompt)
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
	rows, err := c.list(ctx)
	if err != nil {
		return lm.Output{}, err
	}
	if !slices.ContainsFunc(rows, func(a account) bool { return a.ID == pick.ID && a.Off == pick.Off && a.Supported }) {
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
	fail := func(reason string) event { return event{Kind: "unknown", ID: id, Reason: reason} }
	questions, err := lm.GenerateChallenges(3)
	if err != nil || len(questions) != 3 {
		return fail("challenge")
	}
	seen := map[string]bool{}
	var outputs []lm.Output
	for i, ch := range questions {
		if seen[ch.ID] || seen[ch.Prompt] {
			return fail("challenge")
		}
		seen[ch.ID], seen[ch.Prompt] = true, true
		c.emit(event{Kind: "progress", ID: id, Question: i + 1})
		answer, err := c.ask(ctx, pick, ch)
		if delay := retryDelay(err); delay > 0 && c.wait != nil {
			if !c.wait(event{Kind: "waiting", ID: id, Question: i + 1, Seconds: delay, Reason: err.Error()}) {
				return fail("interrupted")
			}
			c.emit(event{Kind: "progress", ID: id, Question: i + 1, Retried: true})
			answer, err = c.ask(ctx, pick, ch)
			if err != nil {
				e := fail(err.Error())
				e.Retried = true
				return e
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
	// Translate the guard's verdict to display only. No guard is running.
	switch c.detector.Decide(model, s) {
	case "passed":
		return event{Kind: "match", ID: id, Prediction: s.Prediction}
	case "isolated":
		return event{Kind: "mismatch", ID: id, Prediction: s.Prediction}
	default:
		return fail("evidence")
	}
}

func run(g gateway, bank string, input io.Reader, emit func(event)) error {
	var command struct {
		Action   string
		Selected []selection
	}
	data, err := io.ReadAll(io.LimitReader(input, 1<<20))
	invalid := errors.New("selection")
	if err != nil || json.Unmarshal(data, &command) != nil {
		return invalid
	}
	ctx := context.Background()
	if command.Action == "list" {
		rows, err := g.list(ctx)
		if err != nil {
			return err
		}
		emit(event{Kind: "accounts", Accounts: rows})
		return nil
	}
	if command.Action != "check" || len(command.Selected) == 0 {
		return invalid
	}
	seen := map[string]bool{}
	for _, pick := range command.Selected {
		id := pick.ID
		if id == "" || seen[id] {
			return invalid
		}
		seen[id] = true
	}
	d, err := fingerprint.Load(ctx, bank)
	if err != nil || !d.Covers(model) {
		return errors.New("bank")
	}
	c := checker{gateway: g, detector: d, emit: emit}
	if control, ok := input.(*interactiveInput); ok {
		c.wait = func(e event) bool {
			emit(e)
			line, err := control.commands.ReadString('\n')
			return err == nil && line == "retry\n"
		}
	}
	for _, pick := range command.Selected {
		result := c.check(ctx, pick)
		emit(result)
		if result.Reason == "interrupted" {
			break
		}
	}
	return nil
}

type interactiveInput struct {
	io.Reader
	commands *bufio.Reader
}

func main() {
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
		var input io.Reader = os.Stdin
		if len(os.Args) == 2 && os.Args[1] == "--interactive" {
			reader := bufio.NewReaderSize(os.Stdin, 1<<20)
			data, readErr := reader.ReadSlice('\n')
			if readErr != nil {
				os.Exit(1)
			}
			input = &interactiveInput{bytes.NewReader(data), reader}
		}
		err = run(g, filepath.Join(filepath.Dir(exe), "..", "Resources", "bank"), input, emit)
	}
	if err != nil {
		emit(event{Kind: "error", Reason: err.Error()})
		os.Exit(1)
	}
	emit(event{Kind: "end"})
}
