// Command tailnet is the Android app's own Tailscale node, for a phone without the Tailscale app (or one where
// another VPN takes Android's only VPN slot). It joins the tailnet as a node of its own, in userspace (no VPN, no
// root), and serves the mesh's dashboard to the app on 127.0.0.1: each request is passed to the machine the app
// chose, over the tailnet. Nothing else on the phone goes through it.
//
// The app (Tailnet.java) runs it from its native library folder, where Android lets an app run a program, as
//
//	libtailnet.so -dir <app files>/tailnet -hostname tokenmeter-pixel-8
//
// with TAILNET_KEY in its environment: a secret the app makes each time, which every request must carry (the
// X-Tailnet-Key header, or the tm_tailnet cookie the app gives its web view), so no other app on the phone can use
// the node. TAILNET_AUTHKEY, when set, signs it in with an auth key instead of the sign-in page.
//
// It says what it is doing as JSON lines on stdout: {"event":"listening","port":40123} once, then
// {"event":"state","state":"NeedsLogin","authURL":"https://login.tailscale.com/a/…"} and
// {"event":"state","state":"Running","name":"tokenmeter-pixel-8.tail1234.ts.net","address":"100.101.102.103"}
// as it changes. Its own routes, for the app:
//
//	GET  /__tailnet/status   the same as the last state line
//	POST /__tailnet/target   {"address": "studio.tail1234.ts.net:7733"}: where requests without X-Tailnet-Target go
//	POST /__tailnet/logout   signs the node out of the tailnet
//
// Every other request goes to X-Tailnet-Target when it is set, else to the chosen machine, with the two headers
// and the cookie taken off. It is built with ts_omit_logtail, so it sends no logs to Tailscale.
package main

import (
	"context"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/http/httputil"
	"os"
	"strings"
	"sync"
	"time"

	_ "tailscale.com/feature/androidbin"
	"tailscale.com/tsnet"
)

const cookieName = "tm_tailnet"

// state is what the node says about itself.
type state struct {
	Event   string `json:"event"`
	State   string `json:"state"`
	AuthURL string `json:"authURL,omitempty"`
	Name    string `json:"name,omitempty"`
	Address string `json:"address,omitempty"`
	Problem string `json:"problem,omitempty"`
}

type helper struct {
	srv       *tsnet.Server
	key       string
	transport *http.Transport

	mu     sync.Mutex
	target string
	now    state
	out    *json.Encoder
}

func main() {
	dir := flag.String("dir", "", "the folder the node keeps its keys in")
	hostname := flag.String("hostname", "tokenmeter-phone", "the node's name on the tailnet")
	port := flag.Int("port", 0, "the port on 127.0.0.1 (0 for any free one)")
	verbose := flag.Bool("verbose", false, "Tailscale's own log on stderr")
	direct := flag.Bool("direct", false, "for tests (Android/tests/app.sh): no tailnet, requests go out on this machine's own network")
	flag.Parse()
	key := os.Getenv("TAILNET_KEY")
	if *dir == "" || len(key) < 16 {
		fmt.Fprintln(os.Stderr, "usage: TAILNET_KEY=<secret> tailnet -dir <folder> [-hostname name] [-port n]")
		os.Exit(2)
	}
	h := newHelper(&tsnet.Server{
		Dir:      *dir,
		Hostname: *hostname,
		AuthKey:  os.Getenv("TAILNET_AUTHKEY"),
		Logf:     func(string, ...any) {},
	}, key, json.NewEncoder(os.Stdout))
	if *verbose {
		h.srv.Logf = log.Printf
	}
	h.srv.UserLogf = func(string, ...any) {} // the sign-in link comes from the status instead
	if *direct {
		h.transport.DialContext = (&net.Dialer{Timeout: 5 * time.Second}).DialContext
	} else if err := h.srv.Start(); err != nil {
		h.say(state{Event: "state", State: "Failed", Problem: err.Error()})
		os.Exit(1)
	}
	listener, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", *port))
	if err != nil {
		h.say(state{Event: "state", State: "Failed", Problem: err.Error()})
		os.Exit(1)
	}
	h.emit(map[string]any{"event": "listening", "port": listener.Addr().(*net.TCPAddr).Port})
	if *direct {
		h.say(state{Event: "state", State: "Running", Name: "direct"})
	} else {
		go h.watch()
	}
	// The app's own end of a pipe: when it goes (the app was closed), so does the node. (A test with -direct
	// runs it with no app.)
	if !*direct {
		go func() { io.Copy(io.Discard, os.Stdin); os.Exit(0) }()
	}
	log.Fatal(http.Serve(listener, h))
}

func newHelper(srv *tsnet.Server, key string, out *json.Encoder) *helper {
	h := &helper{srv: srv, key: key, out: out, now: state{Event: "state", State: "Starting"}}
	h.transport = &http.Transport{
		DialContext: func(ctx context.Context, network, address string) (net.Conn, error) {
			return h.srv.Dial(ctx, network, address)
		},
		ResponseHeaderTimeout: 30 * time.Second,
		IdleConnTimeout:       60 * time.Second,
		MaxIdleConnsPerHost:   4,
	}
	return h
}

func (h *helper) emit(v any) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.out != nil {
		h.out.Encode(v)
	}
}

// say notes the node's state and writes it out when it changed.
func (h *helper) say(s state) {
	h.mu.Lock()
	changed := s != h.now
	h.now = s
	h.mu.Unlock()
	if changed {
		h.emit(s)
	}
}

// watch reads the node's state once a second, which is local (nothing is sent).
func (h *helper) watch() {
	client, err := h.srv.LocalClient()
	if err != nil {
		h.say(state{Event: "state", State: "Failed", Problem: err.Error()})
		return
	}
	for {
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		status, err := client.StatusWithoutPeers(ctx)
		cancel()
		if err == nil {
			s := state{Event: "state", State: status.BackendState}
			if status.BackendState == "NeedsLogin" {
				s.AuthURL = status.AuthURL
			}
			if status.Self != nil && status.BackendState == "Running" {
				s.Name = strings.TrimSuffix(status.Self.DNSName, ".")
				for _, ip := range status.TailscaleIPs {
					if ip.Is4() {
						s.Address = ip.String()
						break
					}
				}
			}
			h.say(s)
		}
		time.Sleep(time.Second)
	}
}

// allowed says whether the request carries this run's key.
func (h *helper) allowed(r *http.Request) bool {
	given := r.Header.Get("X-Tailnet-Key")
	if given == "" {
		if c, err := r.Cookie(cookieName); err == nil {
			given = c.Value
		}
	}
	return subtle.ConstantTimeCompare([]byte(given), []byte(h.key)) == 1
}

// address is a machine as host:port, from "studio:7733", "http://studio:7733" or "https://studio.ts.net"; the
// scheme is "http" unless it says https.
func address(text string) (scheme, host string, err error) {
	scheme, text = "http", strings.TrimSpace(text)
	if rest, ok := strings.CutPrefix(text, "https://"); ok {
		scheme, text = "https", rest
	} else {
		text = strings.TrimPrefix(text, "http://")
	}
	text = strings.TrimRight(text, "/")
	if text == "" || strings.ContainsAny(text, "/?#@ ") {
		return "", "", errors.New("not a machine's address")
	}
	if _, _, err := net.SplitHostPort(text); err != nil {
		if scheme != "https" {
			return "", "", errors.New("a machine's address needs its port, such as studio:7733")
		}
		text += ":443"
	}
	return scheme, text, nil
}

func (h *helper) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if !h.allowed(r) {
		http.Error(w, "Only the Tokenmeter app may use this.", http.StatusForbidden)
		return
	}
	switch r.URL.Path {
	case "/__tailnet/status":
		h.mu.Lock()
		now := h.now
		h.mu.Unlock()
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(now)
		return
	case "/__tailnet/target":
		var asked struct{ Address string }
		if r.Method != http.MethodPost || json.NewDecoder(io.LimitReader(r.Body, 4096)).Decode(&asked) != nil {
			http.Error(w, `POST {"address": "machine:port"}`, http.StatusBadRequest)
			return
		}
		if _, _, err := address(asked.Address); err != nil {
			http.Error(w, err.Error(), http.StatusBadRequest)
			return
		}
		h.mu.Lock()
		h.target = asked.Address
		h.mu.Unlock()
		w.WriteHeader(http.StatusNoContent)
		return
	case "/__tailnet/logout":
		if r.Method != http.MethodPost {
			http.Error(w, "POST", http.StatusMethodNotAllowed)
			return
		}
		client, err := h.srv.LocalClient()
		if err == nil {
			err = client.Logout(r.Context())
		}
		if err != nil {
			http.Error(w, err.Error(), http.StatusBadGateway)
			return
		}
		w.WriteHeader(http.StatusNoContent)
		return
	}
	target := r.Header.Get("X-Tailnet-Target")
	if target == "" {
		h.mu.Lock()
		target = h.target
		h.mu.Unlock()
	}
	scheme, host, err := address(target)
	if err != nil {
		http.Error(w, "No machine chosen yet: "+err.Error(), http.StatusBadGateway)
		return
	}
	proxy := &httputil.ReverseProxy{
		// Rewrite, not Director: no X-Forwarded-For is added, so the service sees the phone's own tailnet address.
		Rewrite: func(p *httputil.ProxyRequest) {
			p.Out.URL.Scheme, p.Out.URL.Host, p.Out.Host = scheme, host, host
			p.Out.Header.Del("X-Tailnet-Key")
			p.Out.Header.Del("X-Tailnet-Target")
			p.Out.Header.Del("Cookie")
			for _, c := range p.In.Cookies() {
				if c.Name != cookieName {
					p.Out.AddCookie(c)
				}
			}
		},
		Transport: h.transport,
		ErrorHandler: func(w http.ResponseWriter, _ *http.Request, err error) {
			http.Error(w, "Couldn't reach "+host+" over the tailnet: "+err.Error(), http.StatusBadGateway)
		},
	}
	proxy.ServeHTTP(w, r)
}
