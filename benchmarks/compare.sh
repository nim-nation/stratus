#!/bin/sh
# Compare two benchmark TSV files (results.tsv or history entries).
#
#   ./benchmarks/compare.sh benchmarks/history/<pre>.tsv benchmarks/history/<post>.tsv
#   ./benchmarks/compare.sh pre.tsv post.tsv 5
#
# The third argument is the percent threshold (default 3). A row is flagged
# CHANGE when req/s or p99 moves by more than the threshold. The script only
# reports; it does not fail the shell.
set -eu

base=${1:?usage: compare.sh baseline.tsv candidate.tsv [threshold]}
cand=${2:?usage: compare.sh baseline.tsv candidate.tsv [threshold]}
threshold=${3:-3}

if [ ! -f "$base" ] || [ ! -f "$cand" ]; then
  echo "compare: missing file" >&2
  exit 1
fi

base_machine=$(sed -n 's/^# machine=//p' "$base" | head -n 1)
cand_machine=$(sed -n 's/^# machine=//p' "$cand" | head -n 1)
if [ -n "$base_machine" ] && [ -n "$cand_machine" ] && [ "$base_machine" != "$cand_machine" ]; then
  echo "warning: machine differs ($base_machine vs $cand_machine)" >&2
fi
base_commit=$(sed -n 's/^# commit=//p' "$base" | head -n 1)
cand_commit=$(sed -n 's/^# commit=//p' "$cand" | head -n 1)
if [ -n "$base_commit" ] && [ -n "$cand_commit" ]; then
  echo "baseline: $base_commit   candidate: $cand_commit"
fi
echo "threshold: +/-$threshold%"
echo

printf 'app\tendpoint\tbase_req_s\tcand_req_s\tdelta_req\tbase_p99\tcand_p99\tdelta_p99\tflag\n'
awk -F '\t' -v threshold="$threshold" '
  FNR == NR {
    if ($0 ~ /^#/ || NF < 5) next
    key = $1 FS $2
    base_r[key] = $3
    base_p[key] = $5
    next
  }
  $0 ~ /^#/ || NF < 5 { next }
  {
    key = $1 FS $2
    if (key in base_r) {
      br = base_r[key] + 0
      bp = base_p[key] + 0
      cr = $3 + 0
      cp = $5 + 0
      dr = (br != 0) ? 100 * (cr - br) / br : 0
      dp = (bp != 0) ? 100 * (cp - bp) / bp : 0
      flag = ""
      if (dr > threshold || dr < -threshold || dp > threshold || dp < -threshold) flag = "CHANGE"
      printf "%s\t%s\t%.0f\t%.0f\t%+.1f%%\t%.3f\t%.3f\t%+.1f%%\t%s\n", $1, $2, br, cr, dr, bp, cp, dp, flag
    } else {
      printf "%s\t%s\t-\t%.0f\t-\t-\t%.3f\t-\tNEW\n", $1, $2, $3, $5
    }
  }
' "$base" "$cand"
