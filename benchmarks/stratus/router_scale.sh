#!/bin/sh
# Router scale probe: seal time and first/last/404 throughput for flat and
# grouped route tables. Builds benchmarks/stratus/router_scale.nim.
#
#   ./benchmarks/stratus/router_scale.sh
#   ROUTES="120 1000" GROUP_COUNT="0 12" ./benchmarks/stratus/router_scale.sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
nimony=${NIMONY:-nimony}
duration=${DURATION:-3}
concurrency=${CONCURRENCY:-50}
runs=${RUNS:-3}
sizes=${ROUTES:-"120 1000"}
groups_list=${GROUP_COUNT:-"0 12"}
bin="$root/nimcache/bench-router-scale"
mid=$(( (runs + 1) / 2 ))
pid=""

cleanup() {
  if [ -n "$pid" ]; then
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  fi
}
trap cleanup EXIT INT TERM

cd "$root"
"$nimony" c -o:"$bin" benchmarks/stratus/router_scale.nim

wait_for() {
  port=$1
  path=$2
  i=0
  while [ $i -lt 60 ]; do
    if curl -s -o /dev/null --max-time 1 "http://127.0.0.1:$port$path"; then
      return 0
    fi
    sleep 0.25
    i=$((i + 1))
  done
  return 1
}

one() {
  port=$1
  path=$2
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/stratus-scale.XXXXXX")
  oha -z "${duration}s" -c "$concurrency" --no-tui --output-format json \
    "http://127.0.0.1:$port$path" > "$tmp/out.json" 2>/dev/null || true
  r=$(jq -r '.metrics.requests_per_sec // empty' "$tmp/out.json" 2>/dev/null || true)
  p=$(jq -r '.metrics.latency_ms.p99 // empty' "$tmp/out.json" 2>/dev/null || true)
  rm -rf "$tmp"
  printf '%s\t%s' "${r:-0}" "${p:-0}"
}

measure() {
  routes=$1
  ngroups=$2
  port=$3
  if [ "$ngroups" -eq 0 ]; then
    first="/r0/1"
    last="/r$((routes - 1))/1"
  else
    per=$((routes / ngroups))
    first="/g0/r0/1"
    last="/g$((ngroups - 1))/r$((per - 1))/1"
  fi

  echo "== routes=$routes groups=$ngroups" >&2
  seal_line=$(ROUTES=$routes GROUP_COUNT=$ngroups SEAL_ONLY=1 "$bin")
  echo "   $seal_line" >&2
  printf '# %s\n' "$seal_line"
  ROUTES=$routes GROUP_COUNT=$ngroups PORT=$port "$bin" \
    > "${TMPDIR:-/tmp}/stratus-scale-$port.log" 2>&1 &
  pid=$!
  if ! wait_for "$port" "$first"; then
    echo "router-scale: server did not start on $port" >&2
    return 1
  fi

  for target in "$first" "$last" "/nope"; do
    i=1
    rs=""
    ps=""
    while [ $i -le "$runs" ]; do
      line=$(one "$port" "$target")
      rs="$rs $(printf '%s' "$line" | cut -f1)"
      ps="$ps $(printf '%s' "$line" | cut -f2)"
      i=$((i + 1))
    done
    rm=$(printf '%s\n' $rs | sort -n | sed -n "${mid}p")
    pm=$(printf '%s\n' $ps | sort -n | sed -n "${mid}p")
    if [ "$ngroups" -eq 0 ]; then
      label=flat
    else
      label=grouped
    fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
      "$label" "$routes" "$ngroups" "$target" "$rm" "$pm"
  done

  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  pid=""
}

printf 'config\troutes\tgroups\ttarget\treq_s\tp99_ms\n'
port=3017
for routes in $sizes; do
  for ngroups in $groups_list; do
    measure "$routes" "$ngroups" "$port"
    port=$((port + 1))
  done
done
