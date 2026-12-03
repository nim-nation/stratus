#!/bin/sh
# Multi-threaded load: oha, 3 runs per endpoint, median reported.
#
#   ./benchmarks/run.sh
#   ONLY="stratus axum" ENDPOINTS="text json" DURATION=3 RUNS=3 ./benchmarks/run.sh
#
# results.tsv      app, endpoint, median req/s, median mean-ms, median p99-ms
# results-runs.tsv app, endpoint, run, req/s, mean-ms, p99-ms
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
bench="$root/benchmarks"
nimony=${NIMONY:-nimony}
duration=${DURATION:-3}
concurrency=${CONCURRENCY:-50}
runs=${RUNS:-3}
only=${ONLY:-stratus express elysia go axum fastapi}
endpoints=${ENDPOINTS:-text json big users echo mw}
out="$bench/results.tsv"
runsout="$bench/results-runs.tsv"
body='{"n":1,"pad":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"}'
: > "$out"
: > "$runsout"

wait_for() {
  port=$1
  i=0
  while [ $i -lt 60 ]; do
    if curl -s -o /dev/null --max-time 1 "http://127.0.0.1:$port/text"; then
      return 0
    fi
    sleep 0.5
    i=$((i + 1))
  done
  return 1
}

run_once() {
  app=$1
  port=$2
  ep=$3
  if [ "$ep" = "echo" ]; then
    oha -z "${duration}s" -c "$concurrency" --no-tui --output-format json \
      -m POST -T text/plain -d "$body" "http://127.0.0.1:$port/$ep" 2>/dev/null || true
  else
    oha -z "${duration}s" -c "$concurrency" --no-tui --output-format json \
      "http://127.0.0.1:$port/$ep" 2>/dev/null || true
  fi
}

measure() {
  app=$1
  port=$2
  for ep in $endpoints; do
    i=1
    rpss=""
    lats=""
    p99s=""
    while [ $i -le $runs ]; do
      json=$(run_once "$app" "$port" "$ep")
      r=$(printf '%s' "$json" | jq -r '.metrics.requests_per_sec // empty' 2>/dev/null || true)
      l=$(printf '%s' "$json" | jq -r '.metrics.latency_ms.mean // empty' 2>/dev/null || true)
      p=$(printf '%s' "$json" | jq -r '.metrics.latency_ms.p99 // empty' 2>/dev/null || true)
      printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$app" "$ep" "$i" "${r:-NA}" "${l:-NA}" "${p:-NA}" >> "$runsout"
      rpss="$rpss ${r:-0}"
      lats="$lats ${l:-0}"
      p99s="$p99s ${p:-0}"
      i=$((i + 1))
    done
    rmed=$(printf '%s\n' $rpss | sort -n | sed -n '2p')
    lmed=$(printf '%s\n' $lats | sort -n | sed -n '2p')
    pmed=$(printf '%s\n' $p99s | sort -n | sed -n '2p')
    printf '%s\t%s\t%s\t%s\t%s\n' "$app" "$ep" "$rmed" "$lmed" "$pmed" | tee -a "$out"
  done
}

run_one() {
  app=$1
  port=$2
  shift 2
  if curl -s -o /dev/null --max-time 1 "http://127.0.0.1:$port/text"; then
    echo "$app: port $port already in use" >&2
    return 1
  fi
  echo "--- $app (port $port) ---"
  ( "$@" ) &
  pid=$!
  if ! wait_for "$port"; then
    echo "$app: did not start" >&2
    kill "$pid" 2>/dev/null || true
    return 1
  fi
  measure "$app" "$port"
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
}

case " $only " in
  *" stratus "*)
    cd "$root"
    "$nimony" c benchmarks/stratus/main.nim >/dev/null
    bin=$(find nimcache/c -type f -name main -perm +111 -print0 | xargs -0 ls -t | head -1)
    [ -n "$bin" ] || { echo "stratus: no binary" >&2; exit 1; }
    run_one stratus 3001 "$bin" || echo "stratus: failed"
    ;;
esac

case " $only " in
  *" express "*)
    run_one express 3002 node "$bench/express/server.js" || echo "express: failed"
    ;;
esac

case " $only " in
  *" elysia "*)
    run_one elysia 3003 bun "$bench/elysia/server.js" || echo "elysia: failed"
    ;;
esac

case " $only " in
  *" go "*)
    ( cd "$bench/go" && go build -o server . )
    run_one go 3004 "$bench/go/server" || echo "go: failed"
    ;;
esac

case " $only " in
  *" axum "*)
    ( cd "$bench/axum" && cargo build --release --quiet )
    run_one axum 3005 "$bench/axum/target/release/bench-axum" || echo "axum: failed"
    ;;
esac

case " $only " in
  *" fastapi "*)
    run_one fastapi 3006 sh -c "cd '$bench/fastapi' && .venv/bin/uvicorn app:app --port 3006 --log-level warning" || echo "fastapi: failed"
    ;;
esac

echo
echo "wrote $out and $runsout"
