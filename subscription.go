package main

import (
	"crypto/tls"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/url"
	"os"
	"time"
)

func main() {
	var in struct {
		URL string
		ECH []byte
	}
	if json.NewDecoder(os.Stdin).Decode(&in) != nil {
		os.Exit(2)
	}
	u, e := url.Parse(in.URL)
	if e != nil || u.Scheme != "https" || u.Host != "123.xiaofubaobao.ccwu.cc" || u.User != nil || len(in.ECH) == 0 {
		os.Exit(2)
	}
	conf := &tls.Config{MinVersion: tls.VersionTLS13, EncryptedClientHelloConfigList: in.ECH}
	c := &http.Client{Timeout: 16 * time.Second, CheckRedirect: func(r *http.Request, v []*http.Request) error { return http.ErrUseLastResponse }, Transport: &http.Transport{TLSClientConfig: conf, ForceAttemptHTTP2: true}}
	req, e := http.NewRequest("GET", u.String(), nil)
	if e != nil {
		os.Exit(2)
	}
	req.Header.Set("User-Agent", "v2rayN/7.0")
	r, e := c.Do(req)
	if e != nil {
		var reject *tls.ECHRejectionError
		if errors.As(e, &reject) {
			os.Exit(4)
		}
		var cert *tls.CertificateVerificationError
		if errors.As(e, &cert) {
			os.Exit(5)
		}
		os.Exit(3)
	}
	defer r.Body.Close()
	if r.TLS == nil || !r.TLS.ECHAccepted {
		os.Exit(4)
	}
	b, e := io.ReadAll(io.LimitReader(r.Body, 2000001))
	if e != nil || len(b) > 2000000 {
		os.Exit(6)
	}
	json.NewEncoder(os.Stdout).Encode(map[string]any{"status": r.StatusCode, "body": b, "usage": r.Header.Get("Subscription-Userinfo"), "location": r.Header.Get("Location")})
}
