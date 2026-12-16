package certs

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"fmt"
	"io"
	stdlog "log"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"golang.org/x/net/dns/dnsmessage"

	"github.com/josephlee222/webspace/server/internal/config"
)

// testDomain is the name the certificate is for. autocert wants a dotted
// name, so the test answers Pebble's DNS queries itself (127.0.0.1).
const testDomain = "wsd.test"

// serveDNS answers every A query with 127.0.0.1 and everything else (AAAA,
// CAA) with no records, which is what Pebble's validation needs.
func serveDNS(t *testing.T) string {
	t.Helper()
	pc, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { pc.Close() })
	go func() {
		buf := make([]byte, 1500)
		for {
			n, from, err := pc.ReadFrom(buf)
			if err != nil {
				return
			}
			var p dnsmessage.Parser
			h, err := p.Start(buf[:n])
			if err != nil {
				continue
			}
			q, err := p.Question()
			if err != nil {
				continue
			}
			b := dnsmessage.NewBuilder(nil, dnsmessage.Header{ID: h.ID, Response: true, Authoritative: true})
			b.EnableCompression()
			b.StartQuestions()
			b.Question(q)
			b.StartAnswers()
			if q.Type == dnsmessage.TypeA {
				b.AResource(dnsmessage.ResourceHeader{Name: q.Name, Class: dnsmessage.ClassINET, TTL: 60},
					dnsmessage.AResource{A: [4]byte{127, 0, 0, 1}})
			}
			if out, err := b.Finish(); err == nil {
				pc.WriteTo(out, from)
			}
		}
	}()
	return pc.LocalAddr().String()
}

// freePort returns a TCP port that was free a moment ago.
func freePort(t *testing.T) int {
	t.Helper()
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	return l.Addr().(*net.TCPAddr).Port
}

// TestACMEWithPebble gets real certificates from Pebble, Let's Encrypt's
// test CA, which validates each challenge type against wsd's listeners. It
// runs when PEBBLE names the pebble binary (`build.py test go` installs it).
func TestACMEWithPebble(t *testing.T) {
	bin := os.Getenv("PEBBLE")
	if bin == "" {
		t.Skip("PEBBLE is not set; run through tools/build.py test go")
	}
	// Pebble checks TLS-ALPN-01 on its tlsPort and HTTP-01 on its httpPort.
	// Pointing the other one at a closed port forces each challenge type.
	t.Run("tls-alpn-01", func(t *testing.T) { acmeRun(t, bin, false) })
	t.Run("http-01", func(t *testing.T) { acmeRun(t, bin, true) })
}

func acmeRun(t *testing.T, bin string, http01 bool) {
	dir := t.TempDir()
	tlsL, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	httpL, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	httpPort, tlsPort := httpL.Addr().(*net.TCPAddr).Port, tlsL.Addr().(*net.TCPAddr).Port
	if http01 {
		tlsPort = freePort(t)
	} else {
		httpPort = freePort(t)
	}

	// Pebble's own HTTPS endpoint needs a certificate the ACME client trusts.
	pCert, pKey, pCA := selfSigned(t, dir, "pebble-", time.Now().Add(-time.Hour), "localhost", "127.0.0.1")
	apiPort, mgmtPort := freePort(t), freePort(t)
	cfg := map[string]any{"pebble": map[string]any{
		"listenAddress":                  fmt.Sprintf("127.0.0.1:%d", apiPort),
		"managementListenAddress":        fmt.Sprintf("127.0.0.1:%d", mgmtPort),
		"certificate":                    pCert,
		"privateKey":                     pKey,
		"httpPort":                       httpPort,
		"tlsPort":                        tlsPort,
		"ocspResponderURL":               "",
		"externalAccountBindingRequired": false,
		"profiles": map[string]any{"default": map[string]any{
			"description": "test", "validityPeriod": 7776000,
		}},
	}}
	raw, _ := json.Marshal(cfg)
	cfgFile := filepath.Join(dir, "pebble.json")
	os.WriteFile(cfgFile, raw, 0o600)

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	cmd := exec.CommandContext(ctx, bin, "-config", cfgFile, "-dnsserver", serveDNS(t))
	// No random nonce rejections, validation sleeps or authz reuse: the test
	// is about wsd, not about the client's retry loop.
	cmd.Env = append(os.Environ(), "PEBBLE_WFE_NONCEREJECT=0", "PEBBLE_VA_NOSLEEP=1", "PEBBLE_AUTHZREUSE=0")
	var log syncBuffer
	cmd.Stdout, cmd.Stderr = &log, &log
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		cancel()
		cmd.Wait()
		if t.Failed() {
			t.Logf("pebble log:\n%s", log.String())
		}
	})

	roots := x509.NewCertPool()
	roots.AddCert(pCA)
	client := &http.Client{Timeout: 10 * time.Second, Transport: &http.Transport{TLSClientConfig: &tls.Config{RootCAs: roots}}}
	dirURL := fmt.Sprintf("https://127.0.0.1:%d/dir", apiPort)
	waitUp(t, client, dirURL)

	tc := config.TLS{ACME: true, Domains: []string{testDomain}, CacheDir: filepath.Join(dir, "certs"), DirectoryURL: dirURL}
	s, err := New(tc, Options{ACMEClient: client})
	if err != nil {
		t.Fatal(err)
	}
	quiet := slogDiscard()
	httpSrv := &http.Server{Handler: s.HTTP, ErrorLog: quiet}
	go httpSrv.Serve(httpL)
	defer httpSrv.Close()
	tlsSrv := &http.Server{Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { io.WriteString(w, "hello") }), TLSConfig: s.TLS, ErrorLog: quiet}
	go tlsSrv.ServeTLS(tlsL, "", "")
	defer tlsSrv.Close()

	// The CA's root for the certificates it issues.
	resp, err := client.Get(fmt.Sprintf("https://127.0.0.1:%d/roots/0", mgmtPort))
	if err != nil {
		t.Fatal(err)
	}
	issuer := x509.NewCertPool()
	pemRoot, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if !issuer.AppendCertsFromPEM(pemRoot) {
		t.Fatalf("bad pebble root: %s", pemRoot)
	}

	// A client asking for testDomain gets a certificate signed by the CA
	// (autocert orders it on this first handshake).
	start := time.Now()
	hc := &http.Client{Timeout: 60 * time.Second, Transport: &http.Transport{TLSClientConfig: &tls.Config{RootCAs: issuer, ServerName: testDomain}}}
	r2, err := hc.Get("https://" + tlsL.Addr().String() + "/")
	if err != nil {
		t.Fatalf("https with issued certificate: %v", err)
	}
	body, _ := io.ReadAll(r2.Body)
	r2.Body.Close()
	if string(body) != "hello" || r2.TLS.PeerCertificates[0].DNSNames[0] != testDomain {
		t.Fatalf("body %q names %v", body, r2.TLS.PeerCertificates[0].DNSNames)
	}
	if usedHTTP := strings.Contains(log.String(), "validate w/ HTTP"); usedHTTP != http01 {
		t.Fatalf("pebble validated over HTTP: %v, want %v", usedHTTP, http01)
	}
	t.Logf("certificate issued in %v", time.Since(start).Round(time.Millisecond))

	// Cached: the account key and certificate are on disk for restarts.
	ents, _ := os.ReadDir(tc.CacheDir)
	if len(ents) < 2 {
		t.Fatalf("cache has %d files", len(ents))
	}

	// Names that are not configured get no certificate (and no CA order).
	if _, err := handshake(t, tlsL.Addr().String(), "evil.example", issuer); err == nil {
		t.Fatal("handshake for an unlisted host succeeded")
	}

	// Plain HTTP redirects to HTTPS.
	noFollow := &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	r3, err := noFollow.Get("http://" + httpL.Addr().String() + "/plaza")
	if err != nil {
		t.Fatal(err)
	}
	r3.Body.Close()
	if r3.StatusCode != http.StatusPermanentRedirect || r3.Header.Get("Location") != "https://127.0.0.1/plaza" {
		t.Fatalf("redirect %d %q", r3.StatusCode, r3.Header.Get("Location"))
	}
}

// syncBuffer collects Pebble's output, written from os/exec's goroutines.
type syncBuffer struct {
	mu sync.Mutex
	b  strings.Builder
}

func (s *syncBuffer) Write(p []byte) (int, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.b.Write(p)
}

func (s *syncBuffer) String() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.b.String()
}

func slogDiscard() *stdlog.Logger { return stdlog.New(io.Discard, "", 0) }

func waitUp(t *testing.T, c *http.Client, u string) {
	t.Helper()
	deadline := time.Now().Add(15 * time.Second)
	for {
		resp, err := c.Get(u)
		if err == nil {
			resp.Body.Close()
			return
		}
		if time.Now().After(deadline) {
			t.Fatalf("pebble did not start: %v", err)
		}
		time.Sleep(100 * time.Millisecond)
	}
}
