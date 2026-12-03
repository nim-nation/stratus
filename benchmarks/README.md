# Benchmarks

Comparación de **stratus** contra stacks populares con `oha` (multi-thread),
3 corridas por endpoint y mediana. Incluye **CPU y RSS** del servidor: no
alcanza con mirar req/s si un stack usa 4x los recursos.

## Endpoints

| Ruta | Qué mide |
|---|---|
| `GET /text` | respuesta chica `text/plain` (13 bytes) |
| `GET /json` | respuesta chica `application/json` (27 bytes) |
| `GET /big` | respuesta de 1 MiB `text/plain` |
| `GET /users/:id` | path param + JSON (`{"id":N}`) |
| `POST /echo` | lectura de body `text/plain` (~80 bytes) + JSON (`{"bytes":N}`) |
| `GET /mw` | cadena de 3 middlewares pre-handler + `ok` |

`/echo` mide **ingesta de body**, no parsing de JSON. El parsing queda para
la próxima iteración.

## Metodología

- `oha -z 3s -c 50 --no-tui --output-format json`, **3 corridas**, mediana.
- CPU/RSS: `ps -o %cpu=,rss=` muestreado cada 250 ms durante cada corrida.
  CPU es semántica de `ps`: **100% = un core**. RSS es el pico en MB.
- Sin warmup separado: la primera corrida forma parte de la mediana.
- Un proceso por stack, sin tuning, corridas secuenciales.
- Hardware: **Apple M4 Max, 14 cores, macOS 27.0.1**.
- Versiones: Nimony 0.6.4 · Node 26.13.1 · Bun 1.4.4 · Go 1.27.4 ·
  Rust 1.100.1 (axum 0.8.9, tokio 1.54.1) · Python 3.9.6
  (FastAPI 0.128.8, uvicorn 0.39.0) · oha 1.17.0.

## Resultados

### Requests/segundo (mediana de 3)

| Stack | `/text` | `/json` | `/big` | `/users/:id` | `POST /echo` | `/mw` |
|---|---:|---:|---:|---:|---:|---:|
| **stratus** | 85,090 | 86,787 | **11,388** | 86,363 | 88,067 | 85,963 |
| go (net/http) | **101,644** | **102,662** | 8,004 | **100,617** | **100,134** | **99,742** |
| axum (Rust) | 93,002 | 93,084 | 8,908 | 92,289 | 93,771 | 94,053 |
| elysia (Bun 1.4) | 85,845 | 85,412 | 5,947 | 84,368 | 76,965 | 83,541 |
| express (Node 26) | 53,594 | 52,555 | 1,892 | 56,384 | 44,183 | 51,525 |
| fastapi (Python 3.9) | 5,502 | 5,522 | 3,639 | 8,038 | 6,653 | 4,164 |

### p99 (ms, mediana de 3)

| Stack | `/text` | `/json` | `/big` | `/users/:id` | `POST /echo` | `/mw` |
|---|---:|---:|---:|---:|---:|---:|
| **stratus** | 1.404 | 1.735 | 7.272 | 1.490 | 1.491 | 1.767 |
| go | 2.474 | 2.642 | 8.394 | 2.419 | 2.294 | 2.274 |
| axum | 1.292 | 1.278 | 6.788 | 1.254 | 1.285 | 1.265 |
| elysia | **1.164** | **1.179** | 16.543 | **1.188** | 1.309 | **1.202** |
| express | 1.833 | 1.851 | 52.556 | 1.739 | 2.191 | 1.874 |
| fastapi | 14.323 | 14.209 | 20.460 | 6.590 | 7.968 | 17.463 |

### Recursos (`/text` y `/big`)

| Stack | CPU text | RSS text | CPU big | RSS big |
|---|---:|---:|---:|---:|
| **stratus** | 334.9% | 27.7 MB | 157.7% | 31.8 MB |
| go | 354.7% | 25.0 MB | 410.5% | 113.5 MB |
| axum | **215.9%** | **7.0 MB** | **250.2%** | **8.3 MB** |
| elysia | **94.0%** | 49.0 MB | 128.9% | 53.7 MB |
| express | 93.7% | 104.1 MB | 101.8% | 532.3 MB |
| fastapi | 96.8% | 43.1 MB | 94.2% | 79.6 MB |

Raw: [results.tsv](results.tsv) (medianas) y
[results-runs.tsv](results-runs.tsv) (las 3 corridas, con CPU/RSS por corrida).

## Lectura

- **Throughput:** Go primero (~100–102k), axum ~93–94k, stratus ~85–88k,
  Elysia ~77–86k, Express ~44–56k, FastAPI ~4–8k.
- **p99:** Elysia y axum ~1.2–1.3 ms; stratus ~1.4–1.8 ms; **Go ~2.3–2.6 ms**
  (más throughput, peor cola); Express ~1.8–2.2 ms (big 52 ms); FastAPI
  6–17 ms. Para lo que te importa (p99), stratus está cerca de axum y mejor
  que Go.
- **Recursos:** **axum es el ganador de eficiencia**: 93k con 216–250% CPU y
  7–10 MB. Stratus usa 335–419% y 28–32 MB para 85–88k. **Elysia iguala el
  throughput de stratus con 94% CPU (un core)** y 49 MB: por core es ~4x más
  eficiente. Go usa ~350–410% y 25 MB (text) pero retiene 113 MB después de
  `/big`; Express es single-thread (~94%) pero llega a 577 MB; FastAPI ~95%
  y 43–88 MB.
- **La pregunta de los recursos:** stratus no usa 10x; usa ~3.5–4 cores
  contra 1 de Elysia, y menos RAM que Elysia/Express. Pero por core rinde
  menos que Elysia, Go y axum. A c=50 Elysia puede estar cerca de su techo
  single-thread; stratus podría escalar con más carga. Falta **c=200** para
  saberlo.
- **1 MiB:** stratus gana (11,388) sobre axum (8,908), Go (8,004), Elysia
  (5,947), FastAPI (3,639) y Express (1,892). El body es un string
  ref-counted: no se copia 1 MiB por request.
- **Middleware:** stratus 85,963 en `/mw` vs 85,090 en `/text`: dentro del
  ruido. Express 51,525 vs 53,594. La cadena pre-handler es barata.

## Optimizaciones de esta iteración

Se aplicaron y midieron (A/B de 5 runs, stratus solo, misma máquina):

| Cambio | text | users | mw | big |
|---|---:|---:|---:|---:|
| req/s antes | 86,128 | 84,780 | 86,761 | 11,574 |
| req/s después | 86,654 | 86,255 | 87,018 | 11,206 |
| **Δ req/s** | **+0.6%** | **+1.7%** | **+0.3%** | **−3.2%** |
| p99 antes (ms) | 1.667 | 1.890 | 1.707 | 7.259 |
| p99 después (ms) | 1.563 | 1.678 | 1.669 | 7.288 |
| **Δ p99** | **−6.2%** | **−11.2%** | **−2.2%** | +0.4% |
| CPU antes | 387% | 427% | 388% | 165% |
| CPU después | 371% | 390% | 393% | 160% |

Qué se cambió:

- `Route` es `ref object`: `findRoute`/`dispatch` copian un puntero, no los
  `seq` de segmentos y middleware.
- Match sin `splitPath` por request (comparación en sitio; solo un `:param`
  asigna).
- Headers preasignados en `requestOf` (una asignación en vez de crecimiento
  geométrico).
- Nombre del método lazy (`methodName()` solo en 404/logs).
- `HttpMsg` reusado por conexión (un buffer, no uno por respuesta).

También se probó **round-robin de lanes** (repartir conexiones por worker):
usa más cores (513–669%) y rinde **menos** (users −4.5%, mw −9.3%, big
−18.6%). Se revirtió; el work stealing ya balancea mejor. Ver
[docs/enhancements/scheduling.md](../docs/enhancements/scheduling.md).

La ganancia de las micro-optimizaciones es real pero chica: **+0.3–1.7%** de
throughput y **p99 −2 a −11%** en el A/B enfocado. En la matriz completa la
varianza es ±2–3%, así que no se puede atribuir cada décima. El p99 sí
mejora de forma consistente en text/users/echo.

## Caveats

- 3 corridas de 3 s, c=50, mediana. Sin warmup separado.
- CPU es `ps` (100% = un core); un proceso multi-thread puede superar 100%.
  RSS es pico, no promedio.
- Un proceso por stack; sin tuning. FastAPI un worker de uvicorn, Node un
  thread; Go, axum y stratus usan varios cores.
- stratus sube `maxRequests` a 10M para el keep-alive.
- Go retiene RSS después de `/big` (113 MB en los endpoints siguientes); es
  su runtime, no un leak del benchmark.
- TLS no está incluido: stratus todavía no expone TLS. Ver
  [docs/enhancements/parser-serializer.md](../docs/enhancements/parser-serializer.md)
  y la próxima iteración.

## Cómo correr

```sh
cd stratus

brew install oha

(cd benchmarks/express && npm install)
(cd benchmarks/elysia && bun install)
(cd benchmarks/go && go build -o server .)
(cd benchmarks/axum && cargo build --release)
python3 -m venv benchmarks/fastapi/.venv
benchmarks/fastapi/.venv/bin/pip install -r benchmarks/fastapi/requirements.txt

# matriz completa (3 runs)
DURATION=3 RUNS=3 CONCURRENCY=50 ./benchmarks/run.sh

# stratus solo, 5 runs para p99
ONLY=stratus ENDPOINTS="text users mw big" DURATION=3 RUNS=5 ./benchmarks/run.sh
```

## Próxima iteración

1. **c=200 y escalado**: ver si stratus pasa de ~87k usando más cores, y si
   Elysia satura. Medir CPU/RSS en ese régimen.
2. **Parser/serializer** (el gap real con Go):
   [docs/enhancements/parser-serializer.md](../docs/enhancements/parser-serializer.md).
3. **Scheduling**: accept loop, `SO_REUSEPORT`, tamaño del pool:
   [docs/enhancements/scheduling.md](../docs/enhancements/scheduling.md).
4. **Headers lazy por TagId**:
   [docs/enhancements/headers.md](../docs/enhancements/headers.md).
5. **Router**: trie, `onResponse`, middleware por ruta:
   [docs/enhancements/router.md](../docs/enhancements/router.md).
6. TLS y JSON parse real.
