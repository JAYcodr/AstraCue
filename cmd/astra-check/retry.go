package main

import (
	"bytes"
	"errors"
	"strconv"
	"strings"
	"time"

	"github.com/tidwall/gjson"
	"net/http"
)

type httpFailure struct {
	error
	after int64
}

func retryAfter(value string) int64 {
	if seconds, err := strconv.ParseUint(value, 10, 32); err == nil {
		return int64(seconds)
	}
	if t, err := http.ParseTime(value); err == nil {
		return int64(time.Until(t)/time.Second) + 1
	}
	return 0
}

func retryDelay(err error) int64 {
	if err == nil {
		return 0
	}
	switch err.Error() {
	case "connection", "timeout", "overloaded", "HTTP 408", "HTTP 429", "HTTP 502", "HTTP 503", "HTTP 504", "HTTP 529", "HTTP 524":
		var response *httpFailure
		if errors.As(err, &response) {
			return max(300, response.after)
		}
		return 300
	}
	return 0
}

// Inspect structured errors only. Never interpret model output as a retry instruction.
func replyFailure(raw []byte) error {
	for _, line := range bytes.Split(raw, []byte("\n")) {
		data := bytes.TrimSpace(bytes.TrimPrefix(line, []byte("data:")))
		if !gjson.ValidBytes(data) {
			continue
		}
		for _, path := range []string{"error.code", "error.type", "response.error.code", "response.error.type", "code"} {
			switch strings.ToLower(gjson.GetBytes(data, path).String()) {
			case "overloaded", "overloaded_error", "server_overloaded", "model_overloaded", "rate_limit_exceeded":
				return errors.New("overloaded")
			case "timeout", "request_timeout", "upstream_timeout":
				return errors.New("timeout")
			}
		}
	}
	return errors.New("incomplete")
}
