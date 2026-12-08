# Benchmarks

Comparación de **stratus** contra stacks populares con `oha` (multi-thread),
3 corridas por endpoint y mediana. Incluye **CPU y RSS** del servidor: no
alcanza con mirar req/s si un stack usa más recursos.

## Endpoints

| Ruta | Qué mide |
|---|---|
| `GET /text` | respuesta chica `text/plain` (13 bytes) |
| `GET /json` | respuesta chica `application/json` (27 bytes) |
| `GET /big` | respuesta de 1 MiB `text/plain` |
| `GET /users/:id` | path param + JSON (`{"id":N}`) |
| `POST /echo` | lectura de body `text/plain` (~80 bytes) + JSON (`{"bytes":N}`) |
| `GET /mw` | cadena de 3 middlewares pre-handler + `ok` |

`/echo` mide **ingesta de body**, no parsing de JSON.

## Metodología

- `oha -z 3s -c 50 --no-tui --output-format json`, **3 corridas**, mediana.
- CPU/RSS: `ps` muestreado durante cada corrida. CPU es `ps %cpu`
  (**promedio de vida del proceso**, 100% = un core); los experimentos de pool
  usan delta de `ps -o time=` (CPU instantánea). RSS es el pico.
- Un proceso por stack, sin tuning, corridas secuenciales.
- Hardware: **Apple M4 Max, 14 cores, macOS 27.0.1**.
- Versiones: Nimony 0.6.5 · Node 26.13.1 · Bun 1.4.4 · Go 1.27.4 ·
  Rust 1.100.1 (axum 0.8.9, tokio 1.54.1) · Python 3.9.6
  (FastAPI 0.128.8, uvicorn 0.39.0) · oha 1.17.0.

## Resultados

### Requests/segundo (mediana de 3)

| Stack | `/text` | `/json` | `/big` | `/users/:id` | `POST /echo` | `/mw` |
|---|---:|---:|---:|---:|---:|---:|
| **stratus** (pool=4) | **129,812** | 118,730 | **11,378** | **127,351** | 108,498 | 113,660 |
| go (net/http) | 118,395 | 116,750 | 7,843 | 118,741 | 116,028 | 118,684 |
| axum (Rust) | 125,023 | **124,719** | 8,476 | 122,917 | **122,818** | **121,734** |
| elysia (Bun 1.4) | 90,435 | 89,978 | 5,883 | 89,700 | 79,767 | 88,152 |
| express (Node 26) | 54,332 | 53,412 | 1,920 | 57,313 | 44,970 | 52,500 |
| fastapi (Python 3.9) | 5,209 | 5,233 | 3,347 | 7,877 | 6,418 | 3,950 |

### p99 (ms, mediana de 3)

| Stack | `/text` | `/json` | `/big` | `/users/:id` | `POST /echo` | `/mw` |
|---|---:|---:|---:|---:|---:|---:|
| **stratus** (pool=4) | **0.830** | **0.778** | **5.782** | **0.846** | **0.763** | **0.744** |
| go (net/http) | 1.326 | 1.291 | 8.550 | 1.333 | 1.387 | 1.340 |
| axum (Rust) | 0.832 | 0.833 | 6.986 | 0.869 | 0.855 | 0.852 |
| elysia (Bun 1.4) | 1.164 | 1.173 | 16.699 | 1.179 | 1.290 | 1.204 |
| express (Node 26) | 1.786 | 1.809 | 51.405 | 1.695 | 2.159 | 1.848 |
| fastapi (Python 3.9) | 15.648 | 15.705 | 22.725 | 6.818 | 8.331 | 18.406 |

### Recursos (`/text` y `/big`)

| Stack | CPU text | RSS text | CPU big | RSS big |
|---|---:|---:|---:|---:|
| **stratus** (pool=4) | 277.7% | 14.4 MB | 146.6% | 14.7 MB |
| go (net/http) | 566.9% | 24.7 MB | 401.9% | 104.2 MB |
| axum (Rust) | 367.7% | **7.6 MB** | 233.9% | **8.8 MB** |
| elysia (Bun 1.4) | 92.4% | 48.6 MB | 127.3% | 54.2 MB |
| express (Node 26) | **91.4%** | 103.6 MB | 99.5% | 537.2 MB |
| fastapi (Python 3.9) | 97.1% | 43.2 MB | **93.5%** | 110.7 MB |

Raw: [results.tsv](results.tsv) y [results-runs.tsv](results-runs.tsv).

## Lectura

- **Throughput:** stratus primero en `/text` (129,812), `/big` (11,378) y
  `/users/:id` (127,351). Axum primero en `/json` (124,719), `POST /echo`
  (122,818) y `/mw` (121,734). Go queda en ~116–119k, Elysia ~80–90k,
  Express ~45–57k y FastAPI ~3.9–7.9k.
- **p99:** stratus gana las seis columnas: 0.744–0.830 ms salvo `/big`
  (5.782 ms). Axum 0.832–0.869, Elysia 1.164–1.290, Go 1.291–1.387, Express
  1.695–2.159 (big 51.4) y FastAPI 6.818–22.725.
- **Recursos:** axum sigue siendo el más eficiente en RAM (7.6–8.8 MB).
  Stratus usa 14.4–14.7 MB y 277.7% / 146.6% de CPU; Go usa 566.9% / 401.9%
  y 24.7 / 104.2 MB. Elysia y Express usan ~1 core pero 48.6 / 103.6 MB.
- **1 MiB:** stratus 11,378 > axum 8,476 > Go 7,843 > Elysia 5,883 >
  FastAPI 3,347 > Express 1,920. El body es un string ref-counted: no se
  copia 1 MiB por request.
- **Middleware:** `/mw` 113,660 contra `/users` 127,351 (~11% por tres
  pre-handlers). La corrida stratus-only de 5 runs dio 128,987 en `/mw`:
  la diferencia entra en la varianza entre corridas.

El salto grande contra la tabla anterior (stratus ~86k en `/text`) es el
coalescing head+body de 0.6.5 (#3318), no el router.

## El pool: el hallazgo grande

El default anterior era `workerCount = cores - 1 = 13`, y `std/ioring` arranca
el pool **al importarse**, con lo cual `initPool(cfg.poolSize)` era un no-op:
`Config.poolSize` no hacía nada. Con 13 workers, stratus usaba ~4 cores y
28–32 MB para el mismo throughput, y a c=200 se caía:

| pool | c=50 rps | p99 | cores | c=200 rps | p99 |
|---:|---:|---:|---:|---:|---:|
| 1 | 71,728 | 1.234 | 1.99 | — | — |
| 2 | 73,801 | 1.108 | 2.03 | — | — |
| 3 | 86,083 | 1.254 | 2.96 | — | — |
| **4** | 85,105 | 1.272 | 2.93 | **91,306** | **4.288** |
| 5 | 85,735 | 1.289 | 2.98 | — | — |
| 6 | 91,477 | 0.999 | 4.27 | 86,701 | 4.068 |
| 8 | 80,436 | 1.216 | 2.67 | — | — |
| 13 | 87,110 | 1.820 | 4.29 | 71,268 | **16.894** |

(1 corrida de 5 s por fila; el c=200 de pool=4 se confirmó con 3 corridas.
La varianza es ±5%, pero la tendencia es clara.)

Cambios aplicados:

- `defaultConfig.poolSize = max(2, min(4, cores div 2))` → **4** en 14 cores.
- `run` ahora hace `shutdownPool(); initPool(cfg.poolSize)` al arrancar si el
  tamaño difiere del que dejó `std/ioring`. Es un reinicio de startup, antes
  de aceptar conexiones; documentado como workaround del import-time init.

Resultado: mismo throughput, **p99 1.8 → 1.28 ms**, **RSS 28–32 → 14–15 MB**,
**CPU ~4 → ~3 cores**.

## Dónde se va el CPU (perfil)

`sample` durante `/text` con pool=4:

```
kevent              3705   (espera de IO, no CPU útil)
__semwait_signal    2214   (workers idle)
__sendto            1109   ← el CPU real
read                 248
parseHeaderLine       20
makeUnique            18
rawAlloc              16
rawDealloc            13
```

El parser y las allocs del framework son ruido. El costo está en `sendto`, y
stratus hace **dos writes por respuesta** (`sendHead` + `sendBody`). Bun/Go
coalescen head+body en uno. Eso —no el router— es el gap per-core que queda.
Ver [docs/enhancements/parser-serializer.md](../docs/enhancements/parser-serializer.md).

> Nota posterior: el coalescing head+body ya está en 0.6.5; el perfil de
> [one-core.md](../docs/enhancements/one-core.md) muestra el CPU real actual
> (`sendto` 49%, `read` 14%, parser 6.6%, `fstat` 3.3%, re-arm 3.1%).

## 1 core

La tabla publicada es `pool=4` (~3 cores). En una máquina de 1 vCPU el
default actual (`max(2, ...)`) crece el pool de import y muere al arrancar
(`AssertionDefect` en las lanes); ver
[docs/enhancements/one-core.md](../docs/enhancements/one-core.md).

Con `poolSize=1` y el accept loop dentro del pool (el hilo principal duerme)
el server usa exactamente **1.00 core** y hace 71–75k req/s (release), con
p99 0.80 ms. `pool=1` con el accept en el hilo principal usa 2.0 cores y
baja a ~55k por core. Contra Bun en 1 core: Elysia/Hono ~90k `/text`,
stratus 75.7k, pero stratus gana p99 (0.80 vs 1.15 ms), RSS (8.4 vs 41–60 MB),
`/big` (11.3k vs 5.8–6.2k) y tamaño de despliegue (0.6 MB vs 85 MB).
Detalle y plan en [docs/enhancements/one-core.md](../docs/enhancements/one-core.md).

Baseline versionable de esa corrida (3 stacks × 6 endpoints × 3 runs, 2 s,
c=50): [history/20261207T061927Z-3a0ca3f-onecore-baseline.tsv](history/20261207T061927Z-3a0ca3f-onecore-baseline.tsv),
con las filas en `history/index.tsv` bajo el label `onecore-baseline`.

## Optimizaciones de esta iteración

A/B de 5 runs, stratus solo, misma máquina (con 13 workers en ambos lados):

| Cambio | text | users | mw | big |
|---|---:|---:|---:|---:|
| req/s antes | 86,128 | 84,780 | 86,761 | 11,574 |
| req/s después | 86,654 | 86,255 | 87,018 | 11,206 |
| **Δ req/s** | **+0.6%** | **+1.7%** | **+0.3%** | −3.2% |
| p99 antes (ms) | 1.667 | 1.890 | 1.707 | 7.259 |
| p99 después (ms) | 1.563 | 1.678 | 1.669 | 7.288 |
| **Δ p99** | **−6.2%** | **−11.2%** | **−2.2%** | +0.4% |

Qué se cambió: `Route` a `ref object` (sin copiar `seq` por request), match sin
`splitPath`, headers preasignados, nombre de método lazy, `HttpMsg` reusado
por conexión.

También se probó **round-robin de lanes**: usa más cores (513–669%) y rinde
menos (users −4.5%, mw −9.3%, big −18.6%). Revertido; el work stealing ya
balancea mejor. Ver [docs/enhancements/scheduling.md](../docs/enhancements/scheduling.md).

## Caveats

- 3 corridas de 3 s, c=50, mediana. Sin warmup separado.
- `ps %cpu` es promedio de vida; los números de pool usan delta de CPU-time
  (instantáneo) y son los confiables para eficiencia.
- Un proceso por stack; sin tuning. FastAPI un worker de uvicorn, Node un
  thread; Go, axum y stratus usan varios cores.
- stratus sube `maxRequests` a 10M para el keep-alive.
- Go retiene RSS después de `/big` (110 MB en los endpoints siguientes); es su
  runtime, no un leak del benchmark.
- TLS no está incluido: stratus todavía no expone TLS.

## Historial

Cada corrida deja una entrada versionable en `benchmarks/history/` y una fila
en `history/index.tsv`. `results.tsv` sigue siendo el último run.

```sh
LABEL=pre-groups ONLY=stratus ENDPOINTS="text users mw big" RUNS=5 ./benchmarks/run.sh
# ... cambio ...
LABEL=post-groups ONLY=stratus ENDPOINTS="text users mw big" RUNS=5 ./benchmarks/run.sh
./benchmarks/compare.sh benchmarks/history/<pre>.tsv benchmarks/history/<post>.tsv
```

`compare.sh` marca `CHANGE` cuando req/s o p99 se mueven más de ±3%.
Commiteá el baseline y el post de un cambio de router/runtime; usá
`HISTORY=0` para corridas ad hoc. El formato y la política están en
[history/README.md](history/README.md).

## Escala del router

`benchmarks/stratus/router_scale.sh` mide `seal()` y first/last/404 para
tablas planas y agrupadas. Usa `ROUTES="120 1000"` y `GROUP_COUNT="0 12"`
(no `GROUPS`: es una variable especial del shell). Los resultados van a
`benchmarks/history/*-router-scale-*.tsv`.

```sh
ROUTES="120 1000 10000" GROUP_COUNT="0 12" RUNS=3 ./benchmarks/stratus/router_scale.sh
SEAL_ONLY=1 ROUTES=10000 GROUP_COUNT=12 ./nimcache/bench-router-scale
```

Para 120/1000 rutas el throughput no se degrada; a 10k el costo es de
`seal()` (cientos de ms), no del dispatch. Ver
[docs/enhancements/router.md](../docs/enhancements/router.md).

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

DURATION=3 RUNS=3 CONCURRENCY=50 ./benchmarks/run.sh
ONLY=stratus ENDPOINTS="text users mw big" DURATION=3 RUNS=5 ./benchmarks/run.sh
```

## Próxima iteración

1. **c=200** para todos los stacks y curvas de escalado.
2. **Fixed-rate / wrk2** para separar throughput de coordinación abierta.
3. **Headers lazy por TagId**:
   [docs/enhancements/headers.md](../docs/enhancements/headers.md).
4. **Router**: trie de dispatch, grupos y `seal()` escalable:
   [docs/enhancements/router.md](../docs/enhancements/router.md).
5. TLS y JSON parse real.

Ya hecho en 0.6.5: coalescing head+body (upstream, #3318), middleware
around/onResponse por ruta, `FaultRenderer` configurable.
