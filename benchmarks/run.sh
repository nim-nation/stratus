#!/bin/sh
# oha, N runs per endpoint, median. Samples server CPU% and RSS per run.
#
#   ./benchmarks/run.sh
#   ONLY="stratus" ENDPOINTS="text users mw big" DURATION=3 RUNS=5 ./benchmarks/run.sh
#   LABEL=pre-groups ONLY=stratus ENDPOINTS="text users mw big" RUNS=5 ./benchmarks/run.sh
#
# results.tsv      app, endpoint, median req/s, median mean-ms, median p99-ms,
#                  median cpu%, peak rss MB
# results-runs.tsv app, endpoint, run, req/s, mean-ms, p99-ms, cpu%, rss MB
#
# Every run is also copied to benchmarks/history/<stamp>-<sha>-<label>.tsv
# and summarized in benchmarks/history/index.tsv. Set HISTORY=0 for an ad hoc
# run that should not be recorded.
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
mid=$(( (runs + 1) / 2 ))
label=$(printf '%s' "${LABEL:-adhoc}" | tr -c 'A-Za-z0-9._-' '-')
history=${HISTORY:-1}
stamp=$(date -u +%Y%m%dT%H%M%SZ)
sha=$(cd "$root" && git rev-parse --short HEAD 2>/dev/null || echo unknown)
if (cd "$root" && git status --porcelain --untracked-files=no 2>/dev/null | head -n 1 | grep -q .); then
  dirty=1
else
  dirty=0
fi
nimony_version=$("$nimony" --version 2>&1 | head -n 1 | tr '\t' ' ' || echo unknown)
machine=$(uname -srm | tr ' ' '_')
pool=${STRATUS_POOL:-default}
if command -v sysctl >/dev/null 2>&1 && sysctl -n machdep.cpu.brand_string >/dev/null 2>&1; then
  cpu=$(sysctl -n machdep.cpu.brand_string)
elif [ -r /proc/cpuinfo ]; then
  cpu=$(sed -n 's/^model name[[:space:]]*: //p' /proc/cpuinfo | head -n 1)
else
  cpu=unknown
fi
cpu=$(printf '%s' "$cpu" | tr '\t' ' ')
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

# Echo: req/s, mean-ms, p99-ms, cpu%, rss-MB for one oha run.
run_once() {
  port=$1
  ep=$2
  pid=$3
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/stratus-bench.XXXXXX")
  ( while kill -0 "$pid" 2>/dev/null; do
      ps -o %cpu=,rss= -p "$pid" >> "$tmp/ps.txt" 2>/dev/null || break
      sleep 0.25
    done ) &
  sampler=$!

  if [ "$ep" = "echo" ]; then
    oha -z "${duration}s" -c "$concurrency" --no-tui --output-format json \
      -m POST -T text/plain -d "$body" "http://127.0.0.1:$port/$ep" > "$tmp/out.json" 2>/dev/null || true
  else
    oha -z "${duration}s" -c "$concurrency" --no-tui --output-format json \
      "http://127.0.0.1:$port/$ep" > "$tmp/out.json" 2>/dev/null || true
  fi

  kill "$sampler" 2>/dev/null || true
  wait "$sampler" 2>/dev/null || true

  r=$(jq -r '.metrics.requests_per_sec // empty' "$tmp/out.json" 2>/dev/null || true)
  l=$(jq -r '.metrics.latency_ms.mean // empty' "$tmp/out.json" 2>/dev/null || true)
  p=$(jq -r '.metrics.latency_ms.p99 // empty' "$tmp/out.json" 2>/dev/null || true)
  cpu=$(awk '{s += $1; n++} END {if (n > 0) printf "%.1f", s / n; else print "NA"}' "$tmp/ps.txt" 2>/dev/null || echo NA)
  rss=$(awk '{if ($2 > m) m = $2} END {if (m > 0) printf "%.1f", m / 1024; else print "NA"}' "$tmp/ps.txt" 2>/dev/null || echo NA)

  rm -rf "$tmp"
  printf '%s\t%s\t%s\t%s\t%s\n' "${r:-NA}" "${l:-NA}" "${p:-NA}" "$cpu" "$rss"
}

measure() {
  app=$1
  port=$2
  pid=$3
  for ep in $endpoints; do
    i=1
    rpss=""
    lats=""
    p99s=""
    cpus=""
    rssmax=0
    while [ $i -le $runs ]; do
      line=$(run_once "$port" "$ep" "$pid")
      r=$(printf '%s' "$line" | cut -f1)
      l=$(printf '%s' "$line" | cut -f2)
      p=$(printf '%s' "$line" | cut -f3)
      c=$(printf '%s' "$line" | cut -f4)
      m=$(printf '%s' "$line" | cut -f5)
      printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$app" "$ep" "$i" "$r" "$l" "$p" "$c" "$m" >> "$runsout"
      rpss="$rpss ${r:-0}"
      lats="$lats ${l:-0}"
      p99s="$p99s ${p:-0}"
      cpus="$cpus ${c:-0}"
      rssmax=$(awk -v a="$rssmax" -v b="${m:-0}" 'BEGIN {print (b > a ? b : a)}')
      i=$((i + 1))
    done
    rmed=$(printf '%s\n' $rpss | sort -n | sed -n "${mid}p")
    lmed=$(printf '%s\n' $lats | sort -n | sed -n "${mid}p")
    pmed=$(printf '%s\n' $p99s | sort -n | sed -n "${mid}p")
    cmed=$(printf '%s\n' $cpus | sort -n | sed -n "${mid}p")
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
      "$app" "$ep" "$rmed" "$lmed" "$pmed" "$cmed" "$rssmax" | tee -a "$out"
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
  measure "$app" "$port" "$pid"
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
}

case " $only " in
  *" stratus "*)
    cd "$root"
    bin="$root/nimcache/bench-stratus-main"
    rm -f "$bin"
    "$nimony" c -o:"$bin" benchmarks/stratus/main.nim >/dev/null
    [ -x "$bin" ] || { echo "stratus: no binary" >&2; exit 1; }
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
    run_one fastapi 3006 "$bench/fastapi/.venv/bin/uvicorn" app:app \
      --app-dir "$bench/fastapi" --port 3006 --log-level warning || echo "fastapi: failed"
    ;;
esac

if [ "$history" = "1" ] && [ -s "$out" ]; then
  mkdir -p "$bench/history"
  hist="$bench/history/$stamp-$sha-$label.tsv"
  {
    printf '# timestamp=%s\n' "$stamp"
    printf '# commit=%s\n' "$sha"
    printf '# dirty=%s\n' "$dirty"
    printf '# label=%s\n' "$label"
    printf '# machine=%s\n' "$machine"
    printf '# cpu=%s\n' "$cpu"
    printf '# nimony=%s\n' "$nimony_version"
    printf '# pool=%s\n' "$pool"
    printf '# duration_s=%s\n' "$duration"
    printf '# concurrency=%s\n' "$concurrency"
    printf '# runs=%s\n' "$runs"
    printf '# endpoints=%s\n' "$endpoints"
    printf '# only=%s\n' "$only"
    cat "$out"
  } > "$hist"
  idx="$bench/history/index.tsv"
  if [ ! -f "$idx" ]; then
    printf 'timestamp\tcommit\tdirty\tlabel\tapp\tendpoint\treq_s\tmean_ms\tp99_ms\tcpu_pct\trss_mb\tduration_s\tconcurrency\truns\tpool\tmachine\tnimony\n' > "$idx"
  fi
  awk -F '\t' -v ts="$stamp" -v sha="$sha" -v dirty="$dirty" -v label="$label" \
      -v duration="$duration" -v concurrency="$concurrency" -v runs="$runs" \
      -v pool="$pool" -v machine="$machine" -v nimony="$nimony_version" \
      '{printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n", \
        ts, sha, dirty, label, $1, $2, $3, $4, $5, $6, $7, duration, concurrency, runs, pool, machine, nimony}' \
      "$out" >> "$idx"
  echo "history: $hist"
fi

echo
echo "wrote $out and $runsout"
