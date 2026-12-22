package main

import (
	"bytes"
	"encoding/json"
	"io"
	"os"
	"path/filepath"
	"time"
)

// Only emit one anonymous sound cue per poll. Errors take precedence over bursts.
func radioCue(line []byte) byte {
	var r usageRow
	if json.Unmarshal(line, &r) != nil || r.T.IsZero() || r.Handed || r.Source != "" || r.Status < 100 || r.Status > 599 || r.Status == 499 {
		return 0
	}
	if r.Status == 429 || r.Status == 529 {
		return 3
	}
	if r.Status < 400 && r.Err == "" && r.speed() >= 100 {
		return 2
	}
	return 1
}

type radioTail struct {
	info    os.FileInfo
	offset  int64
	partial []byte
	discard bool
}

func (t *radioTail) poll(path string) byte {
	info, err := os.Stat(path)
	if err != nil || !info.Mode().IsRegular() {
		return 0
	}
	if t.info == nil || !os.SameFile(t.info, info) || info.Size() < t.offset {
		*t = radioTail{info: info}
	}
	if info.Size() == t.offset {
		return 0
	}
	f, err := os.Open(path)
	if err != nil {
		return 0
	}
	defer f.Close()
	b := make([]byte, min(256<<10, info.Size()-t.offset))
	n, _ := f.ReadAt(b, t.offset)
	t.offset += int64(n)
	buf := append(t.partial, b[:n]...)
	var cue byte
	for {
		line, rest, ok := bytes.Cut(buf, []byte{'\n'})
		if !ok {
			break
		}
		if !t.discard {
			cue = max(cue, radioCue(line))
		}
		t.discard = false
		buf = rest
	}
	if len(buf) > 1<<20 {
		t.discard = true
		buf = nil
	}
	t.partial = buf
	return cue
}

func runRadio() {
	home, err := os.UserHomeDir()
	if err != nil {
		return
	}
	path := filepath.Join(home, ".config", "magpie", "usage.jsonl")
	var tail radioTail
	if info, err := os.Stat(path); err == nil {
		tail.info = info
		tail.offset = info.Size()
	}
	// The parent owns the write end. Exit even if it crashes while idle.
	go func() { io.Copy(io.Discard, os.Stdin); os.Exit(0) }()
	for range time.Tick(300 * time.Millisecond) {
		if cue := tail.poll(path); cue != 0 {
			if _, err := os.Stdout.Write([]byte{cue}); err != nil {
				return
			}
		}
	}
}
