// Package certs gives wsd its HTTPS setup: certificates from an ACME CA
// (Let's Encrypt by default, renewed automatically) or from files that
// another tool renews, plus the plain-HTTP handler that answers ACME
// HTTP-01 challenges and redirects everything else to HTTPS.
//
// ACME uses golang.org/x/crypto/acme/autocert, which tries TLS-ALPN-01 on
// the HTTPS port first and HTTP-01 on port 80 next, so either port being
// reachable is enough. Certificates and the account key live in cache_dir.
package certs

import (
	"context"
	"crypto/tls"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"net/http"
	"os"
	"sync"
	"time"

	"golang.org/x/crypto/acme"
	"golang.org/x/crypto/acme/autocert"

	"github.com/josephlee222/webspace/server/internal/config"
)

// Options are the parts of the setup that do not come from wsd.toml.
type Options struct {
	Log *slog.Logger
	// HTTPSPort is the port HTTPS listens on, for redirects ("" or "443":
	// none in the URL).
	HTTPSPort string
	// ACMEClient talks to the ACME directory. Tests use it to trust a
	// local test CA; nil uses the system roots.
	ACMEClient *http.Client
	// FileCheck is how often cert_file and key_file are checked for
	// changes (default 1 minute).
	FileCheck time.Duration
}

// Setup is what the HTTPS and HTTP listeners serve.
type Setup struct {
	TLS  *tls.Config
	HTTP http.Handler // challenges + redirect to HTTPS
}

// New builds the setup for t, which must be Enabled.
func New(t config.TLS, opt Options) (*Setup, error) {
	if opt.Log == nil {
		opt.Log = slog.New(slog.DiscardHandler)
	}
	redirect := redirectHandler(opt.HTTPSPort)
	switch {
	case t.ACME:
		if err := os.MkdirAll(t.CacheDir, 0o700); err != nil {
			return nil, fmt.Errorf("tls.cache_dir: %w", err)
		}
		m := &autocert.Manager{
			Prompt:     autocert.AcceptTOS,
			Cache:      autocert.DirCache(t.CacheDir),
			HostPolicy: autocert.HostWhitelist(t.Domains...),
			Email:      t.Email,
		}
		if t.DirectoryURL != "" || opt.ACMEClient != nil {
			m.Client = &acme.Client{DirectoryURL: t.DirectoryURL, HTTPClient: opt.ACMEClient}
		}
		cfg := m.TLSConfig() // h2, http/1.1 and acme-tls/1
		cfg.MinVersion = tls.VersionTLS12
		get := cfg.GetCertificate
		cfg.GetCertificate = func(hello *tls.ClientHelloInfo) (*tls.Certificate, error) {
			c, err := get(hello)
			if err != nil && hello.ServerName != "" {
				opt.Log.Warn("tls: no certificate", "host", hello.ServerName, "err", err)
			}
			return c, err
		}
		opt.Log.Info("tls: acme", "domains", t.Domains, "cache", t.CacheDir, "directory", directoryName(t.DirectoryURL))
		return &Setup{TLS: cfg, HTTP: stripPort(m.HTTPHandler(redirect))}, nil
	case t.CertFile != "":
		fc := &fileCert{certFile: t.CertFile, keyFile: t.KeyFile, every: opt.FileCheck, log: opt.Log}
		if fc.every <= 0 {
			fc.every = time.Minute
		}
		if err := fc.load(); err != nil {
			return nil, err
		}
		cfg := &tls.Config{
			MinVersion:     tls.VersionTLS12,
			NextProtos:     []string{"h2", "http/1.1"},
			GetCertificate: fc.get,
		}
		opt.Log.Info("tls: certificate files", "cert", t.CertFile, "key", t.KeyFile)
		return &Setup{TLS: cfg, HTTP: redirect}, nil
	}
	return nil, errors.New("tls: neither acme nor cert_file is set")
}

func directoryName(u string) string {
	if u == "" {
		return autocert.DefaultACMEDirectory
	}
	return u
}

// stripPort drops the port from Host before autocert checks it against
// the domain list: "example.com:80" is still example.com.
func stripPort(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if h, _, err := net.SplitHostPort(r.Host); err == nil {
			r = r.Clone(r.Context())
			r.Host = h
		}
		next.ServeHTTP(w, r)
	})
}

// redirectHandler sends plain-HTTP requests to the same address on HTTPS.
func redirectHandler(httpsPort string) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet && r.Method != http.MethodHead {
			http.Error(w, "use https", http.StatusBadRequest)
			return
		}
		host := r.Host
		if h, _, err := net.SplitHostPort(host); err == nil {
			host = h
		}
		if host == "" {
			http.Error(w, "missing Host", http.StatusBadRequest)
			return
		}
		if httpsPort != "" && httpsPort != "443" {
			host = net.JoinHostPort(host, httpsPort)
		} else if ip := net.ParseIP(host); ip != nil && ip.To4() == nil {
			host = "[" + host + "]"
		}
		http.Redirect(w, r, "https://"+host+r.URL.RequestURI(), http.StatusPermanentRedirect)
	})
}

// fileCert serves a certificate from files and picks up renewals (certbot,
// a cron job) without a restart: the files are checked at most once per
// `every`, on a handshake.
type fileCert struct {
	certFile, keyFile string
	every             time.Duration
	log               *slog.Logger

	mu      sync.Mutex
	cert    *tls.Certificate
	stamp   [2]time.Time // mod times of cert and key
	checked time.Time
}

func (f *fileCert) load() error {
	st, err := f.stat()
	if err != nil {
		return err
	}
	c, err := tls.LoadX509KeyPair(f.certFile, f.keyFile)
	if err != nil {
		return fmt.Errorf("tls: %w", err)
	}
	f.cert, f.stamp, f.checked = &c, st, time.Now()
	return nil
}

func (f *fileCert) stat() ([2]time.Time, error) {
	var out [2]time.Time
	for i, p := range []string{f.certFile, f.keyFile} {
		fi, err := os.Stat(p)
		if err != nil {
			return out, fmt.Errorf("tls: %w", err)
		}
		out[i] = fi.ModTime()
	}
	return out, nil
}

func (f *fileCert) get(*tls.ClientHelloInfo) (*tls.Certificate, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if time.Since(f.checked) >= f.every {
		f.checked = time.Now()
		if st, err := f.stat(); err == nil && st != f.stamp {
			// Keep the old certificate if the new pair is half-written
			// or broken; the next check tries again.
			old := f.cert
			if err := f.load(); err != nil {
				f.cert = old
				f.log.Warn("tls: cannot reload certificate", "err", err)
			} else {
				f.log.Info("tls: certificate reloaded", "cert", f.certFile)
			}
		}
	}
	return f.cert, nil
}

// Warm asks for the certificates of every domain in the background, so the
// first visitor does not wait for the CA. Errors are logged; autocert asks
// again on the next handshake.
func Warm(ctx context.Context, s *Setup, domains []string, log *slog.Logger) {
	for _, d := range domains {
		go func() {
			hello := &tls.ClientHelloInfo{ServerName: d, CipherSuites: []uint16{tls.TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256}}
			if _, err := s.TLS.GetCertificate(hello); err != nil && ctx.Err() == nil {
				log.Warn("tls: first certificate request failed", "domain", d, "err", err)
			} else if err == nil {
				log.Info("tls: certificate ready", "domain", d)
			}
		}()
	}
}
