package main

import (
	"fmt"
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

func main() {
	http.HandleFunc("/text", text)
	http.HandleFunc("/json", json)
	http.HandleFunc("/big", bigText)
	http.ListenAndServe(":3004", nil)
}
