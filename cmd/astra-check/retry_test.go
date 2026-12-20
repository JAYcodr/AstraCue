package main

import (
	"errors"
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
