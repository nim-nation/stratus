package main

import (
	"fmt"
	"io"
	"net/http"
	"strings"
)

var big = strings.Repeat("x", 1024*1024)

func text(w http.ResponseWriter, _ *http.Request) {
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	fmt.Fprint(w, "Hello, World!")
}

func json(w http.ResponseWriter, _ *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	fmt.Fprint(w, `{"message":"Hello, World!"}`)
}

func bigText(w http.ResponseWriter, _ *http.Request) {
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	fmt.Fprint(w, big)
}

func user(w http.ResponseWriter, r *http.Request) {
	id := strings.TrimPrefix(r.URL.Path, "/users/")
	w.Header().Set("Content-Type", "application/json")
	fmt.Fprintf(w, `{"id":%s}`, id)
}

func echo(w http.ResponseWriter, r *http.Request) {
	b, _ := io.ReadAll(r.Body)
	w.Header().Set("Content-Type", "application/json")
	fmt.Fprintf(w, `{"bytes":%d}`, len(b))
}

func mw(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		_ = r.Header.Get("X-Bench")
		next(w, r)
	}
}

func mwHandler(w http.ResponseWriter, _ *http.Request) {
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	fmt.Fprint(w, "ok")
}

func main() {
	http.HandleFunc("/text", text)
	http.HandleFunc("/json", json)
	http.HandleFunc("/big", bigText)
	http.HandleFunc("/users/", user)
	http.HandleFunc("/echo", echo)
	http.HandleFunc("/mw", mw(mw(mw(mwHandler))))
	http.ListenAndServe(":3004", nil)
}
