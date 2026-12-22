// Package httpjson reads and answers the small JSON requests of wsd's APIs.
package httpjson

import (
	"encoding/json"
	"errors"
	"io"
	"net/http"
)

// Write answers with v as JSON. Nothing keeps a copy of an API's answer.
func Write(w http.ResponseWriter, status int, v any) {
	h := w.Header()
	h.Set("Content-Type", "application/json")
	h.Set("Cache-Control", "no-store")
	h.Set("X-Content-Type-Options", "nosniff")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

// Fail answers with an error: a code for the app and a message for people.
func Fail(w http.ResponseWriter, status int, code, msg string) {
	Write(w, status, map[string]string{"error": code, "message": msg})
}

// Read decodes a request's JSON body of at most limit bytes into v.
func Read(w http.ResponseWriter, r *http.Request, limit int64, v any) error {
	return json.NewDecoder(http.MaxBytesReader(w, r.Body, limit)).Decode(v)
}

// ReadStrict is Read, refusing fields v does not have.
func ReadStrict(w http.ResponseWriter, r *http.Request, limit int64, v any) error {
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, limit))
	dec.DisallowUnknownFields()
	return dec.Decode(v)
}

// ReadAll returns a request's body of at most limit bytes.
func ReadAll(w http.ResponseWriter, r *http.Request, limit int64) ([]byte, error) {
	return io.ReadAll(http.MaxBytesReader(w, r.Body, limit))
}

// TooBig reports whether reading a body failed because it is over its limit.
func TooBig(err error) bool {
	var e *http.MaxBytesError
	return errors.As(err, &e)
}

// Status is the HTTP status for a body that could not be read.
func Status(err error) int {
	if TooBig(err) {
		return http.StatusRequestEntityTooLarge
	}
	return http.StatusBadRequest
}
