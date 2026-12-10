# One-core performance

Status: analysis and measurements only. No runtime change in this iteration.
Date: 2026-12-07 · Nimony 0.6.5 · Apple M4 Max (14 cores) · macOS 27.0.1 ·
oha 1.17.0.

**Code note (docs pass):** `src/stratus/serve.nim` does not clamp `poolSize` to the import-time lanes. At startup, `run` restarts the pool when the requested size differs from the import-time `workerCount` (`shutdownPool(); initPool(cfg.poolSize)`, before accepting the first connection), and the accept loop stays on the main thread; each connection is dispatched with `submit(delay(serveConn(...)), -1)` (lane `-1`, work stealing). That restart is the applied workaround for import-time pool init so `cfg.poolSize` takes effect (the many-core / shrink case); it is not the verified 1-vCPU fix: the 1-core section of `benchmarks/README.md` and this document record the default growing past the import-time lanes and asserting on a 1-vCPU host. The measured target — accept loop inside the pool, `poolSize=1`, main thread parked — is not implemented yet; roadmap P0/P1 track it. See also [scheduling.md](scheduling.md).

This document collects everything measured while answering one question:
**what does stratus need to run well on a single-core machine?** The current
defaults were tuned on a 14-core host and the published table uses
`pool=4` (~3 cores). On a 1-vCPU deployment the picture is different, and
one of the differences is a startup crash.

The short version:

- On a 1-vCPU host the **current default does not start**. `poolSize` is
  `max(2, min(4, cores div 2)) = 2`, while `std/ioring` sized its lanes
  for the import-time pool (`cores - 1 = 1`). Growing the pool indexes past
  the lane arrays.
- `poolSize = 1` is **not one thread**. The accept loop runs on the main
  thread and its `passiveWait` hook steals work from the only worker. At
  c=50 that is 2.0 cores for ~109k req/s, i.e. ~55k req/s per core.
- Running the accept loop **inside the pool** and parking the main thread
  gives exactly **1.00 core** and 71.5–75.7k req/s (+30–37% per core), with
  p99 equal or better. At pool=4 it is neutral to slightly better.
- The **framework is not the bottleneck**: a socket-free microbenchmark
  measures 195 ns/request for `/text` and 262 ns for `/users`, about
  1.5–2% of the ~14 µs a request costs end to end.
- ~63% of per-request CPU is `sendto` + `read`. The avoidable runtime
  costs are a `fstat` per I/O op (3.3%) and a `kevent`/`epoll_ctl`
  re-arm per op (3.1%), plus pool task hops.
- `-d:release` is worth **+4–7%** for free; the benchmark harness builds
  with `-O1`.
- On one core, Elysia and Hono on Bun are ~19% faster on small responses
  (90.5k vs 75.7k req/s), but stratus wins on p99 (0.80 vs 1.15 ms), RSS
  (8.4 vs 41–60 MB), large bodies (11.3k vs 5.8–6.2k) and binary size
  (0.6 MB vs 85 MB). The gap is the runtime syscalls listed above, not the
  router, allocations or the fault path.

## Method

- Server binary: `benchmarks/stratus/main.nim`. The single-lane variant is
  the same app with a prototype `run` that submits the accept loop to the
  pool and parks the main thread (see "Single-lane prototype").
- Load: `oha -z 5s -c 50` (and `-c 200` where noted), 5 runs, median.
- CPU: delta of `ps -o time=` over the load window (instantaneous, 100% =
  one core), not `ps %cpu` (a lifetime average).
- RSS: `ps -o rss=` sampled every 100 ms, peak.
- Caveat: macOS has no CPU affinity. "1 core" below means **the process
  consumed exactly 1.00 core**, verified with the delta, not that it was
  pinned. Absolute numbers are loopback-specific; the structural findings
  apply to epoll and kqueue, but the target (1-vCPU Linux) must be measured
  again before publishing absolute claims.

## Results

### Defaults: four workers, and one worker is two threads

| Config | Threads | Cores | `/text` req/s | req/s/core | p99 ms |
|---|---:|---:|---:|---:|---:|
| stock, `pool=4` (default) | 4 + main | 2.84 | 127,143 | 44.9k | 0.832 |
| stock, `pool=1` | 1 + main | 1.99 | 109,147 | 54.8k | 0.86 |
| single-lane, `pool=1` | 1 | 1.00 | 71,450 | 71.5k | 0.84 |
| single-lane, `pool=4` | 4 | ~2.9 | 130,951 | 45.1k | 0.754 |
| single-lane, `pool=1`, `-d:release` | 1 | 1.00 | 74,875 | 74.9k | 0.80 |

The last two rows are the important ones:

- Per core, a single worker goes from 54.8k to 71.5k when the main thread
  stops competing (**+30%**). With `-d:release` it reaches 74.9k
  (**+37%** over the current 1-worker behaviour).
- At pool=4 the change is not a regression: +3.0% req/s and −9% p99 at
  c=50, and neutral req/s with better p99 at c=200.

Why `pool=1` was two threads: `std/threadpool` installs a passive-wait
hook, and every thread waiting for a parked `.passive` call runs a worker
cycle. The main thread parks inside `accept()`, so it polls its own lane
and drains the single worker's task stripe. At c=10 it rarely finds work
(1.02 cores); at c=50 it owns roughly half the connections (1.99 cores).

### c=200

| Config | Cores | req/s | req/s/core | p99 ms |
|---|---:|---:|---:|---:|
| stock, `pool=4` | 4.30 | 138,580 | 32.2k | 2.49 |
| single-lane, `pool=1` | 1.00 | 76,221 | 76.2k | 2.88 |

At c=200 the four-worker configuration spends 4.3 cores for 138k; one lane
spends one core for 76k. Per core, the single lane is **2.4×** more
efficient. These rows are a single 5 s run each (the c=200 profile is
noisier than c=50).

### Release and danger

| Build | `/text` req/s | `/users` req/s | p99 `/text` | p99 `/users` |
|---|---:|---:|---:|---:|
| `-O1` (harness default) | 70,945 | 68,994 | 0.855 | 0.892 |
| `-d:release` (`-O3`) | 74,672 | 74,000 | 0.797 | 0.821 |
| `-d:danger` | 76,776 | 73,484 | 0.792 | 0.816 |

`-d:release` is +5.0% / +7.3% and keeps runtime checks. `-d:danger` adds
little on top and turns the lane bug below into memory corruption instead
of a clean assertion. The published cross-stack table was measured at
`-O1`; the stratus row is therefore pessimistic (the other stacks are
release builds).

### Endpoints at 1.00 core

Single-lane, `pool=1`, c=50, `-d:release` where marked. Unmarked rows are
single 5 s runs from the first exploratory session:

| Endpoint | req/s | p99 ms |
|---|---:|---:|
| `/text` | 74,875 (release) | 0.80 |
| `/json` | 75,373 | 0.79 |
| `/users/:id` | 74,000 (release) | 0.82 |
| `/mw` (3 pre-handlers) | 76,384 | 0.79 |
| `POST /echo` | 72,235 | 0.84 |
| `/big` (1 MiB) | 11,535 | 7.0 |

### Large bodies

`/big` is I/O bound and does not need more cores at c=50: 11.5k req/s on
one core, against 10.9k at pool=4. At c=200 all configurations collapse
(stock pool=4: 4.7k req/s, p99 392 ms; single: 4.4k, p99 425 ms); that is a
concurrency/fairness limit of the benchmark, not a one-core regression. At
c=100 the single lane is actually better (10.5k, p99 13 ms) than stock
pool=4 (6.4k, p99 32 ms).

## Where the CPU goes

`sample` over a 1-thread server (`/text`, c=50), inclusive shares of the
3870 samples of the busy worker. The main thread is asleep.

| Frame | Share of 1 core |
|---|---:|
| `__sendto` | 48.6% |
| `read` | 13.7% |
| HTTP parser (`readHead`/`parseHead`) | 6.6% |
| response serialization (`sendResponse`/`writeHead`/`prepareInto`) | ~5% |
| `fstat` inside `submitForPoll` | 3.3% |
| `kevent` re-arm | 3.1% |
| `requestOf` + `emit` + dispatch | ~3% |
| pool tasks / allocations / timers | remainder |

Socket-free microbenchmark (same app, synthetic `Request`, no socket):

| Operation | ns/request |
|---|---:|
| `newExchange` only | 52 |
| `newExchange + dispatch + respond`, `/text` | 195 |
| `newExchange + dispatch + respond`, `/users/42` | 262 |

The exchange, router, handler and response construction are **1.5–2%** of
the end-to-end cost. The parser and writer (stdlib) are another ~10%, and
the kernel I/O is ~63%. Optimizing framework allocations cannot move a
one-core number by more than low single digits.

## P0: the lane-growth crash

`std/ioring` starts the pool **at import time** and sizes its per-lane
state from it:

- `threadpool.initPool()` creates `cores - 1` workers (minimum 1).
- `ioring.setupRing()` then allocates `gOpQueues` and `gSlots` with
  `ioLanes() = workerCount + 1` (one lane per worker plus a trailing lane
  for non-worker threads) and opens one poller per lane.
- `initIoRing()` is idempotent; the ring cannot be re-created.

`stratus/serve.run` honours `cfg.poolSize` with
`shutdownPool(); initPool(cfg.poolSize)` when the size differs. Shrinking is
safe: the arrays are larger than needed. **Growing is not**: the new workers
index lanes the ring never allocated.

Reproduction on the 14-core host (import pool 13, request 14):

```sh
STRATUS_POOL=14 ./nimcache/bench-stratus-main
# seqimpl.nim(243, 41): i < s.len [AssertionDefect]
```

The process dies before serving the first request. On a 1-core host the
default itself trips this: import `workerCount = 1`, default `poolSize =
2`. With `-d:danger` the bounds check is gone and the result is memory
corruption. `examples/http-features/main.nim` hardcodes `poolSize = 2`,
so the same failure applies on a 1- or 2-core CI machine.

Fixes, in order of preference:

1. **Default to a pool the ring already has.** `max(1, min(4, cores div 2))`
   gives 1 on 1–3 cores, 2 on 4–5, 3 on 6–7, 4 on 8+. It never exceeds
   `max(1, cores - 1)`, so the default path never grows.
2. **Clamp explicit overrides.** `run` should capture the import-time
   `workerCount` and, when `cfg.poolSize` is larger, keep the import pool
   and print a warning. This covers `STRATUS_POOL=N` and the example.
3. **Make lanes resizable upstream** (the proper fix): size
   `gOpQueues`/`gSlots` and the backend pollers for a stable maximum, or
   re-create them on an `initPool` resize. Only this allows more workers
   than `cores - 1` on small hosts, and only upstream can do it safely.

## P1: accept loop and main thread

The 30% per-core loss comes from the shape of `run`:

```nim
var s = listenHttp(cfg.port, sealed.tags)
while true:
  let c = s.accept()                       # parks the main thread
  submit(delay(serveConn(sealed, c, cfg)), -1)
```

While the main thread is parked in `accept()`, `passiveWait` runs
`workCycle(0)`: it drains a batch of the single worker's tasks and, if it
stole a connection, that connection's next I/O lands on the main thread's
trailing lane and is polled only while the main thread is parked. The
result is two threads on one core, cache bouncing and cross-lane task
handoffs.

The prototype that measured 1.00 core:

```nim
type Listener = ref object
  server: HttpServer
  sealed: Sealed
  cfg: Config

proc acceptLoop(lp: Listener) {.passive.} =
  while true:
    let c = lp.server.accept()
    if c.isClosed: break
    submit(delay(serveConn(lp.sealed, c, lp.cfg)), -1)
  lp.server.close()

proc run*(sealed: Sealed; cfg: Config) {.passive, raises.} =
  # ... initIoRing, clamp/init the pool, build the HttpServer ...
  let lp = Listener(server: s, sealed: sealed, cfg: cfg)
  submit(delay(acceptLoop(lp)), -1)
  while true:
    sleep(1000)                            # park the main thread
```

The seam (`call`) still works with one worker: `runStep` is staged on the
worker's own ring and the worker drains it after the caller parks. Verified
with two sequential requests.

The change is unconditional in the measurements: at pool=4 it is +3.7%
req/s and −9% p99 at c=50, neutral at c=200. Keeping it conditional on
`pool=1` would leave the pool=4 path with an avoidable helper thread, but
is the conservative option if a future change makes the accept-in-pool path
risky.

## P2: runtime costs worth attacking

1. **`fstat` per op.** `backends/poll.nim:submitForPoll` calls
   `transferIfRegularFile`, which calls `isRegularFileFd(fd)` (`fstat`)
   for every read and write. A socket is never a regular file. Cache the
   answer per fd (set at `accept`/`socket` creation) or skip the check for
   descriptors known to be sockets. 3.3% of one core, two syscalls per
   request.
2. **Re-arm per op.** `kqueueReArm` registers `EVFILT_READ` and
   `EVFILT_WRITE` with `EV_ONESHOT`, so every read and every write costs
   one `kevent`. epoll has the same shape with `EPOLL_CTL_ADD/MOD`.
   For keep-alive HTTP, read interest could stay registered while the
   connection is open (level-triggered or `EV_CLEAR`), with a pending-read
   state machine; write interest is only needed per response. 3.1% of one
   core.
3. **Task hop per completion.** `backend.complete` → `deliver` always
   calls `submit(cont)`, which stages the continuation on the lane's
   private ring for the next `drainOnce`. With one worker (or when the
   lane queue is empty) the continuation could run inline on the polling
   thread, with a depth guard. Part of the ~15% pool/task overhead.
4. **`sendto` vs `send`.** The HTTP writer uses `opSendTo` with
   `sockAddrLen == 0`. The backend still calls `sendto(2)`. A microbench
   of `send`/`write` on a connected socket is worth doing before touching
   it; `sendto` is 48.6% of the profile, so even 5% there is 2.4% overall.
5. **Parser.** 6.6% in the NIF head parser. A flat request-line + header
   array would help, but it is an HTTP framing rewrite and is not worth it
   before 1–4.

## Plan

### Phase 0 — safe startup (P0)

- `src/stratus/serve.nim`: default `max(1, min(4, countProcessors() div 2))`;
  clamp `cfg.poolSize` to the import-time `workerCount` and warn instead
  of growing.
- `tests/test_config.nim`: new policy and the upper bound.
- `examples/http-features/main.nim`: the explicit `poolSize = 2` is safe
  once clamped; keep it as a clamp exercise or drop it.
- Docs: `docs/http-reference.md` (`poolSize` row), `AGENTS.md` (lane
  invariant).

Acceptance: `STRATUS_POOL=14` on 14 cores and `poolSize=2` on 1–2 cores
serve or warn, never panic.

### Phase 1 — one lane

- `src/stratus/serve.nim`: `Listener` + `acceptLoop` + parked main.
- Tests: `tests/integration.sh` and `tests/http_features_integration.sh`
  with `STRATUS_POOL=1`; a `call()` route in the one-worker runtime.

Acceptance: 1.00–1.05 cores at c=50 and c=200; `/text` ≥70k (O1) / ≥74k
(release); `/users` ≥68k / ≥73k; p99 ≤0.90 ms at c=50; RSS ≤16 MB;
pool=4 within ±3% req/s and no worse p99.

### Phase 2 — measurement

- `benchmarks/run.sh`: accept `NIMONY_FLAGS` and record it in the history
  header.
- New `benchmarks/stratus/one_core.sh`: release build, `STRATUS_POOL=1`,
  c=50 and c=200, `text users mw echo json big`, 5 runs, instantaneous
  cores, `rps`, `rps/core`, `p99`, RSS, written to
  `benchmarks/history/`.
- `benchmarks/README.md`: "1 core" section.
- Follow the pre/post history policy in `benchmarks/history/README.md`.

### Phase 3 — framework micro-optimizations (low ROI)

Gate on the socket-free microbenchmark (target 195→~150 ns `/text`,
262→~200 ns `/users`); expect +1–2% end to end at most.

- Precompute `:param` names at `seal()` (today `matchPath` allocates the
  name per request).
- Share the default `problemJson()` renderer instead of allocating one per
  `newExchange`.
- `newSeqOfCap[Header](2)` in `text()`/`json()`.
- Map known response header names to `TagId` in `emit` (see
  `headers.md`).

Do not bother with `Exchange` reuse per connection (52 ns) or a router
rewrite: the trie is not in the profile.

## Forking `std/ioring`

A specialized ioring is the right place for the 10–15% that remains, but a
**stratus-local fork of `ioring.nim` alone is not possible**: the consumer
chain is `std/httpserver` → `std/http/httpconn` → `std/socket` →
`std/ioring`, plus `std/streamio` for the writer. Redirecting stratus to a
vendored ring would mean vendoring the HTTP layer too, or patching the
toolchain. The realistic boundaries are:

1. **Patch the toolchain (recommended).** The repo already depends on a
   `nimony-src` checkout for `std/json` (`AGENTS.md`). Land the patches
   below upstream and pin them. No fork, no vendored HTTP.
2. **Vendor the runtime chain into stratus** (`runtime/ioring`,
   `runtime/httpserver`, ...) and point `serve.nim` at it. That makes
   stratus own HTTP framing, which is a different project, and conflicts
   with the "kernel vs adapter" split.
3. **Write a small single-thread HTTP runtime on raw kqueue/epoll** and use
   `std/ioring` only for the pool-sized path. Highest risk, duplicates
   `std/httpserver`'s correctness work (HEAD, 204/304, keep-alive, chunked,
   deadlines).

Patch set for option 1, measured impact on one core:

| Patch | Where | Gain (one core) |
|---|---|---:|
| Resizable lanes / stable lane count | `ioring/core/backend.nim`, `setupRing` | correctness; unlocks pool > cores-1 on small hosts |
| Cache fd kind, skip `fstat` for sockets | `backends/poll.nim` | ~3.3% |
| Keep read interest; one write arm per response | `backends/kqueue.nim`, `backends/epoll.nim` | ~3.1% |
| Inline delivery on the polling lane, depth-guarded | `core/backend.nim` `deliver`, `threadpool.nim` | ~4–8% |
| `send`/`write` for connected sockets | `backends/poll.nim` | to be measured (up to ~2%) |
| Batch SQEs per `io_uring_enter` on Linux | `backends/iouring.nim` | depends on concurrency |

Expected: +10–15% per core, which would put a single lane at ~80–86k
req/s, near Elysia/Hono on Bun (~89–92k). The order matters: fstat and
re-arm are small, independent and low risk; inline delivery is the largest
but touches scheduling and needs the stack-depth guard.

If a fork is unavoidable, keep it **as a patch series against
`nimony-src`, not files inside stratus**, and record the pin and the
reason in `AGENTS.md`. A hard fork of the whole HTTP chain is not worth
it for a 10–15% gain that can be had upstream.

Recommendation: land the patches in the order fstat → re-arm → inline
delivery in `nimony-src`, measure after each one, and only fork if upstream
refuses. The first two are small, independent and low risk; inline delivery
is the one that needs a design review (stack depth, deadlines, cancellation).

## Footprint

### Binary

| Binary | Size |
|---|---:|
| stratus `-O1` | 452 KB |
| stratus `-d:release` | 619 KB |
| stratus `-d:release`, stripped | 618 KB |
| Bun 1.4.4 | 85 MB |
| Node 26 | 141 MB |

`otool -L` shows only `/usr/lib/libSystem.B.dylib`. The release
`__TEXT` segment is 442 KB (`__text` 401 KB); release is larger than
`-O1` because of inlining/unrolling, not debug info (`strip -x` changes
~1 KB). A stratus deployment ships one ~0.6 MB file; a Bun deployment ships
an 85 MB runtime plus `node_modules`.

### Memory

RSS (`ps -o rss=`, peak over the load window; idle after startup):

| Stack | Idle | `/text` peak | `/big` peak |
|---|---:|---:|---:|
| stratus single-lane, release | 7.4 MB | 8.4 MB | 8.4 MB |
| elysia on Bun | 36.5 MB | 48.4 MB | 59.6 MB |
| hono on Bun | 24.0 MB | 41.0 MB | 55.5 MB |

The published table's 14.4–14.7 MB for stratus is `pool=4`; every worker
lane carries its own stacks and arenas, so one lane is ~8 MB. That is in
axum's range (7.6–8.8 MB) and 5–7× below Bun.

## Comparison with Bun stacks

Same session, same host, `oha -z 2s -c 50`, 3 runs, median; CPU by
`ps -o time=` delta; `-d:release` for stratus. Bun 1.4.4, Elysia and Hono
on `Bun.serve`.

| Stack | Cores | `/text` | `/json` | `/users/:id` | `/mw` | `POST /echo` | `/big` | p99 text |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| stratus single-lane | 1.00 | 75,735 | 76,086 | 74,579 | 75,486 | 72,412 | **11,282** | **0.80 ms** |
| elysia | 1.01 | **90,452** | **90,294** | **89,607** | **88,022** | **81,338** | 5,775 | 1.15 ms |
| hono | 1.01 | 90,455 | 86,569 | 85,298 | 82,240 | 79,549 | 6,209 | 1.19 ms |

The stratus row is the same release build as the 74,875 row above; the 1.1%
difference is run-to-run noise (different session, 2 s runs).

Recorded baseline: `benchmarks/history/20261207T061927Z-3a0ca3f-onecore-baseline.tsv`
(18 rows in `history/index.tsv`, label `onecore-baseline`). The TSV carries
the exact medians (req/s, mean, p99), instantaneous CPU and peak RSS for the
three stacks.

Reading:

- On one core, Elysia and Hono are **~19% faster** on `/text` (90.5k vs
  75.7k) and 5–15% faster on the other small endpoints. On a 1-vCPU box the
  Bun frameworks currently beat stratus on small-response throughput.
- Stratus wins **p99** (0.80 vs 1.15–1.19 ms, ~30% lower), **memory**
  (8.4 vs 41–60 MB), **large bodies** (~1.8×: 11.3k vs 5.8–6.2k), and
  **deployment size** (0.6 MB vs 85 MB plus dependencies).
- The throughput gap is the runtime, not the framework: `fstat` + re-arm
  alone are ~6.4% of one core, plus pool hops and the parser/writer. The
  identified ioring patch set (+10–15%) would put stratus at ~83–87k,
  within a few percent of Elysia/Hono.
- Fairness caveat: Bun has a JIT and a mature HTTP server (uSockets/
  uWebSockets); stratus uses the toolchain's C-backend HTTP layer. The
  comparison is "one process, one core, same box", not "same implementation
  effort".

### Answers to the one-core questions

1. **Binary size:** 452 KB at `-O1`, 619 KB at `-d:release`, 618 KB
   stripped; only `libSystem`. Bun is 85 MB and Node 141 MB.
2. **Memory:** 7.4 MB idle, 8.4 MB peak at c=50 including 1 MiB bodies, with
   one lane. `pool=4` was 14.4–14.7 MB. Elysia 36.5→59.6 MB, Hono
   24.0→55.5 MB.
3. **Slower than Elysia/Hono on Bun?** On small responses, yes: ~19% on
   `/text` (75.7k vs 90.5k) at 1.00 core. Elysia and Hono are tied on
   `/text`; Elysia is 5–10% ahead on `/json`, `/users` and `/mw`.
   Stratus wins p99, memory, `/big` and footprint. Closing the throughput
   gap is the ioring fork/patch decision above.

## Reproduction

```sh
# baseline (current default)
DURATION=3 RUNS=3 CONCURRENCY=50 ./benchmarks/run.sh

# one worker, instantaneous CPU (cores), not ps %cpu
STRATUS_POOL=1 DURATION=5 CONCURRENCY=50 ./benchmarks/diag.sh

# the crash
nimony c -o:/tmp/bench-stratus benchmarks/stratus/main.nim
STRATUS_POOL=14 /tmp/bench-stratus      # 14-core host; import pool is 13

# socket-free framework cost (not committed): a 2M-iteration loop of
# newExchange + answer with a synthetic Request, timed with monoNow()
# deltas. The numbers are in "Where the CPU goes" (195 / 262 ns).

# Bun comparison (Bun 1.4.4). Elysia: benchmarks/elysia/server.js.
# Hono: same six routes on Bun.serve, in a scratch directory:
#
#   import { Hono } from 'hono';
#   const big = 'x'.repeat(1024 * 1024);
#   const app = new Hono();
#   const mw = async (c, next) => { c.req.header('x-bench'); await next(); };
#   app.get('/text', (c) => c.text('Hello, World!'));
#   app.get('/json', (c) => c.json({ message: 'Hello, World!' }));
#   app.get('/big', (c) => c.text(big));
#   app.get('/users/:id', (c) => c.json({ id: Number(c.req.param('id')) }));
#   app.post('/echo', async (c) => c.json({ bytes: (await c.req.text()).length }));
#   app.use('/mw', mw); app.use('/mw', mw); app.use('/mw', mw);
#   app.get('/mw', (c) => c.text('ok'));
#   Bun.serve({ port: 3007, fetch: app.fetch });
#
#   bun server.js &
#   oha -z 2s -c 50 --no-tui --output-format json http://127.0.0.1:3007/text
#   ps -o time= -p <pid>     # CPU delta across the load window
#   ps -o rss= -p <pid>      # RSS, sampled

# binary
ls -l <binary>; size -m <binary>; otool -L <binary>
```

## Open questions

- Is the accept-in-pool change unconditional or only with `poolSize == 1`?
  The measurements favour unconditional; the conservative option is
  conditional.
- Does the benchmark suite move to `-d:release` and re-run every stack, or
  does it grow a separate "1 core" table first?
- Does the ioring patch set land upstream in `nimony-src` before the next
  round of stratus work, or is it tracked only as this document?
