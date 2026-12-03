#!/bin/sh
# Diagnostic: req/s plus *instantaneous* CPU cores (delta of cumulative CPU
# time), not ps %cpu (which is a lifetime average).
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
bench="$root/benchmarks"
duration=${DURATION:-5}
conc=${CONCURRENCY:-50}
endpoint=${ENDPOINT:-text}

cpu_seconds() {
  ps -o time= -p "$1" | awk -F: '{print $1 * 60 + $2}'
}

wait_for() {
  port=$1
  i=0
  while [ $i -lt 60 ]; do
    if curl -s -o /dev/null --max-time 1 "http://127.0.0.1:$port/$endpoint"; then
      return 0
    fi
    sleep 0.25
    i=$((i + 1))
  done
  return 1
}

run_case() {
  name=$1
  port=$2
  shift 2
  "$@" >/tmp/diag-app.log 2>&1 &
  pid=$!
  wait_for "$port" || { echo "$name: no start"; kill $pid 2>/dev/null; return 1; }
  curl -s -o /dev/null "http://127.0.0.1:$port/$endpoint" || true
  t0=$(cpu_seconds "$pid")
  oha -z "${duration}s" -c "$conc" --no-tui --output-format json \
    "http://127.0.0.1:$port/$endpoint" > /tmp/diag-oha.json 2>/dev/null || true
  t1=$(cpu_seconds "$pid")
  rps=$(jq -r '.metrics.requests_per_sec // 0' /tmp/diag-oha.json)
  p99=$(jq -r '.metrics.latency_ms.p99 // 0' /tmp/diag-oha.json)
  cores=$(awk -v a="$t0" -v b="$t1" -v d="$duration" 'BEGIN {printf "%.2f", (b - a) / d}')
  printf '%-22s c=%-4s rps=%-10.0f p99=%-7s cores=%s\n' "$name" "$conc" "$rps" "$p99" "$cores"
  kill $pid 2>/dev/null || true
  wait $pid 2>/dev/null || true
}

cd "$root"
nimony c benchmarks/stratus/main.nim >/dev/null
bin=$(find nimcache/c -type f -name main -perm +111 -print0 | xargs -0 ls -t | head -1)

run_case "stratus pool=1" 3001 env STRATUS_POOL=1 "$bin"
run_case "stratus pool=4" 3001 env STRATUS_POOL=4 "$bin"
run_case "stratus pool=13" 3001 env STRATUS_POOL=13 "$bin"
run_case "elysia" 3003 bun "$bench/elysia/server.js"
( cd "$bench/go" && go build -o server . )
run_case "go" 3004 "$bench/go/server"
run_case "axum" 3005 "$bench/axum/target/release/bench-axum"
