package main

import (
	"bufio"
	"encoding/json"
	"io"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"time"
)

// Keep the projection narrow. No account identifiers, prompts or replies.
type usageRow struct {
	T                  time.Time
	Model, Source, Err string
	ErrType            string `json:"err_type"`
	Handed             bool   `json:"handed_on"`
	Hidden             bool   `json:"reasoning_hidden"`
	Status, Tries      int
	MS, Out, Reasoning float64
	TTFT               float64 `json:"ttft_ms"`
	Text               float64 `json:"first_text_ms"`
	Think              float64 `json:"first_reasoning_ms"`
	Flow               float64 `json:"flow_ms"`
}

// Adapted from Magpie usage.Record.Decode / DecodeOf (MIT, © 2026 yetone).
// Exclude buffered bursts and hidden reasoning without a timed answer.
func (r usageRow) speed() float64 {
	if r.TTFT <= 0 || r.Hidden && r.Text <= 0 && r.Think <= 0 || r.Reasoning < 0 || r.Reasoning > r.Out {
		return 0
	}
	start, from, n := r.TTFT, r.TTFT, r.Out
	if r.Reasoning > 0 && r.Text > 0 {
		from = r.Text
	}
	if r.Reasoning > 0 && r.Think <= 0 {
		start, n = r.Text, r.Out-r.Reasoning
	} else if r.Think > 0 {
		start = min(start, r.Think)
	}
	w, tail := r.MS-start, r.MS-from
	if start <= 0 || w < 100 || n <= 0 || n > 10*w || r.Flow > 0 && 4*r.Flow < tail || w < 1000 && start > 4*w {
		return 0
	}
	if r.Reasoning > 0 && r.Text > 0 && (r.Out-r.Reasoning)*(r.Text-r.TTFT) > 20*r.Reasoning*tail {
		return 0
	}
	return n * 1000 / w
}

type metric struct {
	N           int
	Median, P95 *float64
}

func summarize(v []float64) metric {
	n := len(v)
	if n == 0 {
		return metric{}
	}
	slices.Sort(v)
	m := v[(n-1)/2]/2 + v[n/2]/2
	// P95 uses nearest rank. Keep the existing midpoint median for P50.
	p95 := v[n-1-n/20]
	return metric{n, &m, &p95}
}

type summary struct {
	Model                         string
	OK, Failed, Canceled, Retried int
	First, Duration, Speed        metric
}
type bucket struct {
	summary
	first, duration, speed []float64
}

func (b *bucket) add(r usageRow) {
	if r.Status == 499 && (r.ErrType == "agent_canceled" || r.Err == "the agent canceled the request") {
		b.Canceled++
		return
	}
	if r.Tries > 1 {
		b.Retried++
	}
	if r.Status >= 400 || r.Err != "" {
		b.Failed++
		return
	}
	b.OK++
	if r.MS > 0 {
		b.duration = append(b.duration, r.MS)
	}
	if r.TTFT > 0 && (r.MS <= 0 || r.TTFT <= r.MS) {
		b.first = append(b.first, r.TTFT)
		if s := r.speed(); s > 0 {
			b.speed = append(b.speed, s)
		}
	}
}
func (b *bucket) result() summary {
	b.First, b.Duration, b.Speed = summarize(b.first), summarize(b.duration), summarize(b.speed)
	return b.summary
}

type observation struct {
	Trend    [12]int
	Failures map[string]int
	Total    summary
	Models   []summary
	Skipped  int
}

func scanUsage(input io.Reader, start, end time.Time) (observation, error) {
	var total bucket
	groups := map[string]*bucket{}
	report := observation{Models: []summary{}, Failures: make(map[string]int)}
	scanner := bufio.NewScanner(input)
	scanner.Buffer(make([]byte, 65536), 16<<20)
	for scanner.Scan() {
		var r usageRow
		if json.Unmarshal(scanner.Bytes(), &r) != nil || r.T.IsZero() {
			report.Skipped++
			continue
		}
		if r.T.Before(start) || !r.T.Before(end) || r.Handed || r.Source != "" {
			continue
		}
		if r.Status < 100 || r.Status > 599 {
			report.Skipped++
			continue
		}
		name := strings.TrimSpace(r.Model)
		if name == "" {
			name = "未知模型"
		}
		if groups[name] == nil {
			groups[name] = &bucket{summary: summary{Model: name}}
		}
		groups[name].add(r)
		failed, canceled := total.Failed, total.Canceled
		total.add(r)
		if total.Canceled == canceled {
			index := int(float64(r.T.Sub(start)) / float64(end.Sub(start)) * float64(len(report.Trend)))
			report.Trend[min(index, len(report.Trend)-1)]++
		}
		if total.Failed > failed {
			category := "其他错误"
			switch {
			case r.Status == 429:
				category = "限流"
			case r.Status == 529:
				category = "过载"
			case r.Status == 408 || r.Status == 504 || r.Status == 524:
				category = "超时"
			case r.Status >= 500:
				category = "其他 5xx"
			case r.Status >= 400:
				category = "其他 4xx"
			}
			report.Failures[category]++
		}
	}
	if err := scanner.Err(); err != nil {
		return observation{}, err
	}
	report.Total = total.result()
	for _, b := range groups {
		report.Models = append(report.Models, b.result())
	}
	slices.SortFunc(report.Models, func(a, b summary) int {
		if d := b.OK + b.Failed - a.OK - a.Failed; d != 0 {
			return d
		}
		return strings.Compare(a.Model, b.Model)
	})
	return report, nil
}

func observe(args []string) int {
	if len(args) != 2 {
		return 1
	}
	a, e1 := strconv.ParseInt(args[0], 10, 64)
	b, e2 := strconv.ParseInt(args[1], 10, 64)
	home, e3 := os.UserHomeDir()
	if e1 != nil || e2 != nil || e3 != nil || a >= b {
		return 1
	}
	path := filepath.Join(home, ".config", "magpie", "usage.jsonl")
	info, err := os.Stat(path)
	if os.IsNotExist(err) {
		return 2
	}
	if err != nil || !info.Mode().IsRegular() {
		return 1
	}
	f, err := os.Open(path)
	if err != nil {
		return 1
	}
	defer f.Close()
	report, err := scanUsage(io.LimitReader(f, info.Size()), time.UnixMilli(a), time.UnixMilli(b))
	if err != nil || json.NewEncoder(os.Stdout).Encode(report) != nil {
		return 1
	}
	return 0
}
