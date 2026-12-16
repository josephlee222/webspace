package certs

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/pem"
	"math/big"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/josephlee222/webspace/server/internal/config"
)

// selfSigned writes a certificate for names (valid from notBefore) and
// returns its files and the parsed certificate.
func selfSigned(t *testing.T, dir, prefix string, notBefore time.Time, names ...string) (certFile, keyFile string, cert *x509.Certificate) {
	t.Helper()
	key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	tpl := &x509.Certificate{
		SerialNumber:          big.NewInt(time.Now().UnixNano()),
		Subject:               pkix.Name{CommonName: names[0]},
		NotBefore:             notBefore,
		NotAfter:              notBefore.Add(24 * time.Hour),
		KeyUsage:              x509.KeyUsageDigitalSignature | x509.KeyUsageCertSign,
		ExtKeyUsage:           []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		BasicConstraintsValid: true,
		IsCA:                  true,
	}
	for _, n := range names {
		if ip := net.ParseIP(n); ip != nil {
			tpl.IPAddresses = append(tpl.IPAddresses, ip)
		} else {
			tpl.DNSNames = append(tpl.DNSNames, n)
		}
	}
	der, err := x509.CreateCertificate(rand.Reader, tpl, tpl, &key.PublicKey, key)
	if err != nil {
		t.Fatal(err)
	}
	cert, _ = x509.ParseCertificate(der)
	kder, _ := x509.MarshalECPrivateKey(key)
	certFile = filepath.Join(dir, prefix+"cert.pem")
	keyFile = filepath.Join(dir, prefix+"key.pem")
	os.WriteFile(certFile, pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der}), 0o600)
	os.WriteFile(keyFile, pem.EncodeToMemory(&pem.Block{Type: "EC PRIVATE KEY", Bytes: kder}), 0o600)
	return certFile, keyFile, cert
}

// serveTLS serves setup on a random local port and returns its address.
func serveTLS(t *testing.T, s *Setup) string {
	t.Helper()
	srv := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Write([]byte("hello over " + r.Proto))
	}))
	srv.TLS = s.TLS
	srv.StartTLS()
	t.Cleanup(srv.Close)
	return srv.Listener.Addr().String()
}

func handshake(t *testing.T, addr, name string, roots *x509.CertPool) (*x509.Certificate, error) {
	t.Helper()
	c, err := tls.Dial("tcp", addr, &tls.Config{ServerName: name, RootCAs: roots})
	if err != nil {
		return nil, err
	}
	defer c.Close()
	return c.ConnectionState().PeerCertificates[0], nil
}

func TestCertFilesAndReload(t *testing.T) {
	dir := t.TempDir()
	certFile, keyFile, first := selfSigned(t, dir, "", time.Now().Add(-time.Hour), "localhost")
	s, err := New(config.TLS{CertFile: certFile, KeyFile: keyFile}, Options{FileCheck: time.Nanosecond})
	if err != nil {
		t.Fatal(err)
	}
	addr := serveTLS(t, s)
	roots := x509.NewCertPool()
	roots.AddCert(first)
	got, err := handshake(t, addr, "localhost", roots)
	if err != nil || !got.Equal(first) {
		t.Fatalf("first cert: %v", err)
	}
	if s.TLS.MinVersion != tls.VersionTLS12 {
		t.Fatal("TLS below 1.2 allowed")
	}

	// A renewal on disk is picked up without a restart.
	_, _, second := selfSigned(t, dir, "", time.Now().Add(-time.Minute), "localhost")
	future := time.Now().Add(time.Minute)
	os.Chtimes(certFile, future, future)
	roots.AddCert(second)
	got, err = handshake(t, addr, "localhost", roots)
	if err != nil || !got.Equal(second) {
		t.Fatalf("renewed cert not served: %v", err)
	}

	// A broken file keeps the last good certificate.
	os.WriteFile(certFile, []byte("half written"), 0o600)
	later := future.Add(time.Minute)
	os.Chtimes(certFile, later, later)
	got, err = handshake(t, addr, "localhost", roots)
	if err != nil || !got.Equal(second) {
		t.Fatalf("broken renewal: %v", err)
	}

	if _, err := New(config.TLS{CertFile: filepath.Join(dir, "missing.pem"), KeyFile: keyFile}, Options{}); err == nil {
		t.Fatal("missing cert file accepted")
	}
}

func TestRedirectToHTTPS(t *testing.T) {
	cases := []struct{ port, host, target, want string }{
		{"443", "spaces.example.com", "/plaza?x=1", "https://spaces.example.com/plaza?x=1"},
		{"", "spaces.example.com:80", "/", "https://spaces.example.com/"},
		{"8443", "spaces.example.com", "/plaza", "https://spaces.example.com:8443/plaza"},
		{"443", "[::1]:80", "/a", "https://[::1]/a"},
	}
	for _, c := range cases {
		r := httptest.NewRequest("GET", c.target, nil)
		r.Host = c.host
		w := httptest.NewRecorder()
		redirectHandler(c.port).ServeHTTP(w, r)
		if w.Code != http.StatusPermanentRedirect || w.Header().Get("Location") != c.want {
			t.Errorf("%+v: %d %q", c, w.Code, w.Header().Get("Location"))
		}
	}
	r := httptest.NewRequest("POST", "/api/session", nil)
	w := httptest.NewRecorder()
	redirectHandler("443").ServeHTTP(w, r)
	if w.Code != http.StatusBadRequest {
		t.Errorf("POST over http: %d", w.Code)
	}
}
