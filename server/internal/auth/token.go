package auth

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"strings"
	"time"
)

// Claims is what a session token says: who (Ed25519 public key) may join
// which space, until when.
type Claims struct {
	Key   string `json:"sub"` // base64url public key
	Space string `json:"spc"` // space path, "/plaza"
	Host  string `json:"aud"` // host the token was issued for
	IAT   int64  `json:"iat"`
	EXP   int64  `json:"exp"`
}

// Token errors.
var (
	ErrBadToken     = errors.New("auth: malformed or forged token")
	ErrExpiredToken = errors.New("auth: token expired")
)

// jwtHeader is the fixed header of every token; tokens with any other header
// are rejected, so "alg":"none" and algorithm swaps cannot work.
var jwtHeader = base64.RawURLEncoding.EncodeToString([]byte(`{"alg":"HS256","typ":"JWT"}`))

// signer issues and checks HS256 JWTs with one secret.
type signer struct{ secret []byte }

func (s signer) mac(msg string) []byte {
	h := hmac.New(sha256.New, s.secret)
	h.Write([]byte(msg))
	return h.Sum(nil)
}

func (s signer) issue(c Claims) (string, error) {
	body, err := json.Marshal(c)
	if err != nil {
		return "", err
	}
	msg := jwtHeader + "." + base64.RawURLEncoding.EncodeToString(body)
	return msg + "." + base64.RawURLEncoding.EncodeToString(s.mac(msg)), nil
}

func (s signer) verify(tok string, now time.Time) (Claims, error) {
	if len(tok) > 2048 {
		return Claims{}, ErrBadToken
	}
	head, rest, ok := strings.Cut(tok, ".")
	if !ok || head != jwtHeader {
		return Claims{}, ErrBadToken
	}
	body, sig, ok := strings.Cut(rest, ".")
	if !ok {
		return Claims{}, ErrBadToken
	}
	got, err := base64.RawURLEncoding.DecodeString(sig)
	if err != nil || !hmac.Equal(got, s.mac(head+"."+body)) {
		return Claims{}, ErrBadToken
	}
	raw, err := base64.RawURLEncoding.DecodeString(body)
	if err != nil {
		return Claims{}, ErrBadToken
	}
	var c Claims
	if err := json.Unmarshal(raw, &c); err != nil {
		return Claims{}, ErrBadToken
	}
	if now.Unix() >= c.EXP {
		return Claims{}, ErrExpiredToken
	}
	return c, nil
}
