package main

import (
	"encoding/json"
	"strings"
	"testing"
	"time"
)

func TestObservatory(t *testing.T) {
	input := `{"t":"2026-01-01T00:00:00Z","model":"A","status":529,"handed_on":true}
{"t":"2026-01-01T00:00:00Z","model":"A","status":200,"tries":2,"ms":2500,"ttft_ms":500,"out":80,"providerAccount":"secret","prompt":"secret"}
{"t":"2026-01-01T01:00:00Z","model":"A","status":200,"ms":1700,"ttft_ms":700,"out":20}
{"t":"2026-01-01T02:00:00Z","model":"A","status":499,"err_type":"agent_canceled"}
{"t":"2026-01-01T03:00:00Z","model":"A","status":499,"err":"secret","tries":3}
{"t":"2026-01-01T03:00:00Z","model":"B","status":200,"err":"secret"}
{"t":"2026-01-01T03:00:00Z","model":"B","status":200}
{"t":"2026-01-01T03:00:00Z","status":200,"source":"reported"}
{"t":"2026-01-01T03:00:00Z"}
{"t":"2026-01-02T00:00:00Z","status":200}
bad`
	start := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	r, err := scanUsage(strings.NewReader(input), start, start.Add(24*time.Hour))
	a := r.Total
	if err != nil || r.Skipped != 2 || a.OK != 3 || a.Failed != 2 || a.Canceled != 1 || a.Retried != 2 || len(r.Models) != 2 || r.Models[0].Model != "A" {
		t.Fatalf("%+v %v", r, err)
	}
	if a.Speed.N != 2 || *a.Speed.Median != 30 || *a.First.Median != 600 || *a.Duration.Median != 2100 || r.Models[1].Speed.Median != nil {
		t.Fatal(a)
	}
	if *a.Speed.P95 != 40 || a.First.N != 2 || r.Trend != [12]int{2, 3} || r.Failures["其他 4xx"] != 1 || r.Failures["其他错误"] != 1 {
		t.Fatal(r)
	}
	data, err := json.Marshal(r)
	if err != nil || strings.Contains(string(data), "secret") {
		t.Fatal("unexpected output")
	}
}
func TestObservatorySpeed(t *testing.T) {
	r := usageRow{Out: 100, MS: 3000, TTFT: 500, Reasoning: 40}
	if r.speed() != 0 {
		t.Fatal("unmeasured reasoning")
	}
	r.Text = 2000
	if r.speed() != 60 {
		t.Fatal("visible answer")
	}
	r.Flow = 100
	if r.speed() != 0 {
		t.Fatal("buffered burst")
	}
}
