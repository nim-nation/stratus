#!/bin/sh
# Simple A/B harness: start one app, wait for the port, run ab, stop it.
#
#   ./benchmarks/run.sh
#   ONLY="stratus express" ENDPOINTS="text json" ./benchmarks/run.sh
#
# Results go to benchmarks/results.tsv (app, endpoint, req/s, mean ms).
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
bench="$root/benchmarks"
nimony=${NIMONY:-nimony}
duration=${DURATION:-5}
concurrency=${CONCURRENCY:-50}
only=${ONLY:-stratus express elysia go axum fastapi}
endpoints=${ENDPOINTS:-text json big}
out="$bench/results.tsv"
: > "$out"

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

measure() {
  app=$1
  port=$2
  for ep in $endpoints; do
    ab -k -q -c 10 -n 200 "http://127.0.0.1:$port/$ep" >/dev/null 2>&1 || true
    res=$(ab -k -q -c "$concurrency" -t "$duration" "http://127.0.0.1:$port/$ep" 2>/dev/null || true)
    rps=$(printf '%s' "$res" | awk '/Requests per second:/ {print $4; exit}')
    lat=$(printf '%s' "$res" | awk '/Time per request:/ {print $4; exit}')
    printf '%s\t%s\t%s\t%s\n' "$app" "$ep" "${rps:-NA}" "${lat:-NA}" | tee -a "$out"
  done
}

run_one() {
  app=$1
  port=$2
  shift 2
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
echo "wrote $out"
