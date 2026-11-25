package main

import (
	"encoding/json"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

// A helper whose "tailnet" is this machine's own network, in front of a stand-in service that says what it got.
func setup(t *testing.T) (*helper, *httptest.Server, *httptest.Server) {
	t.Helper()
	service := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		got := map[string]any{"path": r.URL.RequestURI(), "host": r.Host, "cookie": r.Header.Get("Cookie"),
			"key": r.Header.Get("X-Tailnet-Key"), "target": r.Header.Get("X-Tailnet-Target"), "forwarded": r.Header.Get("X-Forwarded-For")}
		http.SetCookie(w, &http.Cookie{Name: "tm_viewer", Value: "v1.123.sig", Path: "/", HttpOnly: true})
		json.NewEncoder(w).Encode(got)
	}))
	t.Cleanup(service.Close)
	h := newHelper(nil, "0123456789abcdef0123", nil)
	h.transport.DialContext = (&net.Dialer{}).DialContext
	front := httptest.NewServer(h)
	t.Cleanup(front.Close)
	return h, service, front
}

func ask(t *testing.T, method, url string, header map[string]string, body string) (int, map[string]any, *http.Response) {
	t.Helper()
	request, _ := http.NewRequest(method, url, strings.NewReader(body))
	for k, v := range header {
		request.Header.Set(k, v)
	}
	answer, err := http.DefaultTransport.RoundTrip(request)
	if err != nil {
		t.Fatal(err)
	}
	defer answer.Body.Close()
	data, _ := io.ReadAll(answer.Body)
	var got map[string]any
	json.Unmarshal(data, &got)
	return answer.StatusCode, got, answer
}

func TestKeyIsNeeded(t *testing.T) {
	_, service, front := setup(t)
	target := strings.TrimPrefix(service.URL, "http://")
	if code, _, _ := ask(t, "GET", front.URL+"/status", map[string]string{"X-Tailnet-Target": target}, ""); code != 403 {
		t.Fatalf("no key: got %d, want 403", code)
	}
	if code, _, _ := ask(t, "GET", front.URL+"/status", map[string]string{"X-Tailnet-Target": target, "X-Tailnet-Key": "wrong-key-wrong-key"}, ""); code != 403 {
		t.Fatalf("wrong key: got %d, want 403", code)
	}
	if code, _, _ := ask(t, "GET", front.URL+"/__tailnet/status", map[string]string{"Cookie": "tm_tailnet=nope"}, ""); code != 403 {
		t.Fatalf("wrong cookie: got %d, want 403", code)
	}
}

func TestPassedOn(t *testing.T) {
	_, service, front := setup(t)
	target := strings.TrimPrefix(service.URL, "http://")
	code, got, answer := ask(t, "GET", front.URL+"/feed?p=%2Fmesh&wait=10", map[string]string{
		"X-Tailnet-Key": "0123456789abcdef0123", "X-Tailnet-Target": target, "Cookie": "tm_tailnet=0123456789abcdef0123; tm_viewer=abc"}, "")
	if code != 200 {
		t.Fatalf("got %d", code)
	}
	if got["path"] != "/feed?p=%2Fmesh&wait=10" || got["host"] != target {
		t.Errorf("path or host: %v", got)
	}
	if got["key"] != "" || got["target"] != "" || got["forwarded"] != "" {
		t.Errorf("the helper's headers went on, or X-Forwarded-For was added: %v", got)
	}
	if got["cookie"] != "tm_viewer=abc" {
		t.Errorf("cookies passed on: %q, want only tm_viewer", got["cookie"])
	}
	if !strings.Contains(answer.Header.Get("Set-Cookie"), "tm_viewer=v1.123.sig") {
		t.Errorf("the service's cookie didn't come back: %q", answer.Header.Get("Set-Cookie"))
	}
}

func TestChosenMachine(t *testing.T) {
	_, service, front := setup(t)
	key := map[string]string{"Cookie": "tm_tailnet=0123456789abcdef0123"}
	if code, _, _ := ask(t, "GET", front.URL+"/view/", key, ""); code != 502 {
		t.Fatalf("no machine chosen: got %d, want 502", code)
	}
	if code, _, _ := ask(t, "POST", front.URL+"/__tailnet/target", key, `{"address":"no port"}`); code != 400 {
		t.Fatalf("a wrong address was taken: %d", code)
	}
	if code, _, _ := ask(t, "POST", front.URL+"/__tailnet/target", key, `{"address":"`+service.URL+`"}`); code != 204 {
		t.Fatalf("choosing the machine: %d", code)
	}
	code, got, _ := ask(t, "GET", front.URL+"/view/app.js", key, "")
	if code != 200 || got["path"] != "/view/app.js" || got["cookie"] != "" {
		t.Fatalf("the web view's request: %d %v", code, got)
	}
	code, got, _ = ask(t, "GET", front.URL+"/__tailnet/status", key, "")
	if code != 200 || got["state"] != "Starting" {
		t.Fatalf("status: %d %v", code, got)
	}
}

func TestAddress(t *testing.T) {
	for text, want := range map[string]string{
		"studio:7733": "http studio:7733", "http://studio:7733/": "http studio:7733", "https://studio.tail1.ts.net": "https studio.tail1.ts.net:443",
		"https://studio.tail1.ts.net:8443": "https studio.tail1.ts.net:8443", "100.64.0.2:7733": "http 100.64.0.2:7733",
	} {
		scheme, host, err := address(text)
		if err != nil || scheme+" "+host != want {
			t.Errorf("%q: %s %s %v, want %s", text, scheme, host, err, want)
		}
	}
	for _, wrong := range []string{"", "studio", "http://studio", "studio:7733/x", "user@studio:7733", "studio:7733?x"} {
		if _, _, err := address(wrong); err == nil {
			t.Errorf("%q taken as an address", wrong)
		}
	}
}
