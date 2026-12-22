package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestRadio(t *testing.T) {
	const start = `{"t":"2026-12-21T00:00:00Z","status":`
	for input, want := range map[string]byte{
		start + "200}": 1, start + `200,"ttft_ms":100,"ms":1100,"out":100}`: 2,
		start + "429}": 3, start + "529}": 3, start + "499}": 0, start + `200,"handed_on":true}`: 0,
		start + `529,"source":"test"}`: 0, "bad": 0,
	} {
		if got := radioCue([]byte(input)); got != want {
			t.Errorf("%s = %d", input, got)
		}
	}
	path := filepath.Join(t.TempDir(), "usage.jsonl")
	var tail radioTail
	check := func(s string, want byte) {
		t.Helper()
		if err := os.WriteFile(path, []byte(s), 0600); err != nil {
			t.Fatal(err)
		}
		if got := tail.poll(path); got != want {
			t.Fatalf("got %d want %d", got, want)
		}
	}
	check(start, 0)
	check(start+"529}\n"+start+"200}\n", 3)
	if tail.poll(path) != 0 {
		t.Fatal("replayed")
	}
	check(start+"200}\n", 1)
	if err := os.Rename(path, path+".old"); err != nil {
		t.Fatal(err)
	}
	check(start+"429}\n", 3)
}
