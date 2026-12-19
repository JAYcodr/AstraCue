// Package fingerprint uses only a pinned local Dubias detector.
package fingerprint

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"sort"
	"sync"

	lm "github.com/Ikaleio/dubias/sdk/go"
)

const (
	Engine    = "Dubias Go v0.3.0"
	Built     = "2026-12-17T10:18:43.421Z"
	Luna      = "gpt-5.6-luna"
	Threshold = 0.95
)

var files = map[string]string{
	"unified_bank.json":   "866ae73584299f1a443399d70ca410a9c3590057a14ee642aa1625f0ae15ed89",
	"shared_detector.bin": "a209ffa4f8b88620c884bbb3ae4494308b2a81d95996672f034413cb759ebf0f",
}

type Detector struct {
	mu     sync.Mutex
	d      *lm.Detector
	Models []string
}

func Index(dir string) (*Detector, error) {
	if !filepath.IsAbs(dir) {
		return nil, errors.New("absolute detector directory required")
	}
	var bank struct {
		Models []struct {
			ID    string
			Count int `json:"response_count"`
		}
	}
	for name, hash := range files {
		b, err := os.ReadFile(filepath.Join(dir, name))
		if err != nil || fmt.Sprintf("%x", sha256.Sum256(b)) != hash {
			return nil, errors.New("invalid detector data")
		}
		if name == "unified_bank.json" {
			if err := json.Unmarshal(b, &bank); err != nil {
				return nil, err
			}
		}
	}
	result := &Detector{}
	for _, m := range bank.Models {
		if m.Count > 0 {
			result.Models = append(result.Models, m.ID)
		}
	}
	sort.Strings(result.Models)
	return result, nil
}

func Load(ctx context.Context, dir string) (*Detector, error) {
	result, err := Index(dir)
	if err != nil {
		return nil, err
	}
	d, err := lm.Load(ctx, lm.LoadOptions{Sources: []string{dir}})
	if err != nil || d.BuiltAt() != Built {
		return nil, errors.New("incompatible detector")
	}
	result.d = d
	return result, nil
}

// Coverage indicates available reference data, not pairwise validation.
func (d *Detector) Covers(expected string) bool {
	if d == nil {
		return false
	}
	_, ok := slices.BinarySearch(d.Models, expected)
	return ok
}

func (d *Detector) Analyze(outputs []lm.Output) (*lm.Analysis, error) {
	// The shared WASM ranker has mutable working memory.
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.d.Analyze(outputs, true)
}

func (d *Detector) Decide(expected string, s *lm.Analysis) string {
	if !d.Covers(expected) || s.UsedOutputs != 3 || s.Decision != "scored" || s.ProbabilityStatus != "reference_calibrated" ||
		s.Probability == nil || !(*s.Probability >= Threshold && *s.Probability <= 1) || !slices.Contains(d.Models, s.Prediction) {
		return "paused"
	}
	if s.Prediction == expected {
		return "passed"
	}
	return "isolated"
}
