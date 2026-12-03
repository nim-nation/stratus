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
- Versiones: Nimony 0.6.4 · Node 26.13.1 · Bun 1.4.4 · Go 1.27.4 ·
  Rust 1.100.1 (axum 0.8.9, tokio 1.54.1) · Python 3.9.6
  (FastAPI 0.128.8, uvicorn 0.39.0) · oha 1.17.0.

## Resultados

### Requests/segundo (mediana de 3)

| Stack | `/text` | `/json` | `/big` | `/users/:id` | `POST /echo` | `/mw` |
|---|---:|---:|---:|---:|---:|---:|
| **stratus** (pool=4) | 86,858 | 86,300 | **11,949** | 85,083 | 84,965 | 88,692 |
| go (net/http) | **101,586** | **102,042** | 7,837 | **101,441** | **100,478** | **99,732** |
| axum (Rust) | 92,731 | 92,989 | 8,945 | 92,552 | 93,142 | 91,672 |
| elysia (Bun 1.4) | 87,828 | 88,081 | 6,047 | 84,169 | 75,842 | 82,611 |
| express (Node 26) | 54,394 | 53,641 | 2,002 | 56,615 | 45,189 | 52,581 |
| fastapi (Python 3.9) | 5,565 | 5,551 | 3,739 | 8,090 | 6,715 | 4,160 |

### p99 (ms, mediana de 3)

| Stack | `/text` | `/json` | `/big` | `/users/:id` | `POST /echo` | `/mw` |
|---|---:|---:|---:|---:|---:|---:|
| **stratus** | 1.282 | 1.282 | 7.245 | 1.292 | 1.307 | 1.325 |
| go | 2.533 | 2.448 | 8.401 | 2.675 | 2.310 | 2.300 |
| axum | 1.286 | 1.261 | 6.791 | 1.264 | 1.317 | 1.273 |
| elysia | **1.164** | **1.170** | 16.231 | **1.191** | 1.315 | **1.210** |
| express | 1.807 | 1.827 | 49.116 | 1.712 | 2.151 | 1.842 |
| fastapi | 14.084 | 14.117 | 20.277 | 6.472 | 7.903 | 17.329 |

### Recursos (`/text` y `/big`)

| Stack | CPU text | RSS text | CPU big | RSS big |
|---|---:|---:|---:|---:|
| **stratus** | 311.5% | 14.3 MB | 157.1% | 14.4 MB |
| go | 331.3% | 24.6 MB | 400.4% | 110.0 MB |
| axum | **215.7%** | **6.8 MB** | **249.0%** | **8.2 MB** |
| elysia | **94.9%** | 49.2 MB | 131.3% | 54.4 MB |
| express | 93.6% | 105.0 MB | 101.7% | 529.3 MB |
| fastapi | 95.5% | 42.8 MB | 94.7% | 92.7 MB |

Raw: [results.tsv](results.tsv) y [results-runs.tsv](results-runs.tsv).

## Lectura

- **Throughput:** Go primero (~100–102k), axum ~92–93k, stratus ~85–89k,
  Elysia ~76–88k, Express ~45–57k, FastAPI ~4–8k.
- **p99:** Elysia ~1.16–1.32 ms, axum ~1.26–1.32, **stratus ~1.28–1.33**,
  Go ~2.3–2.7 (más throughput, peor cola), Express ~1.7–2.2 (big 49 ms),
  FastAPI 6–17. Para p99, stratus está en el pelotón de arriba y mejor que Go.
- **Recursos:** axum sigue siendo el más eficiente (93k con 216–249% y 7–8 MB).
  Stratus con pool=4 usa **~3 cores y 14 MB**; Elysia iguala el throughput con
  **1 core** pero **49 MB**. Por core Elysia sigue siendo más eficiente; por
  RAM, stratus gana.
- **1 MiB:** stratus gana (11,949) sobre axum (8,945), Go (7,837), Elysia
  (6,047), FastAPI (3,739) y Express (2,002). El body es un string
  ref-counted: no se copia 1 MiB por request.
- **Middleware:** stratus 88,692 en `/mw` vs 86,858 en `/text`: dentro del
  ruido.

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

1. **Coalescing head+body** en un solo `write` (el perfil lo marca como el
   costo real). Requiere un fast path en `std/httpserver` o write crudo.
2. **c=200** para todos los stacks y curvas de escalado.
3. **Parser/serializer**:
   [docs/enhancements/parser-serializer.md](../docs/enhancements/parser-serializer.md).
4. **Headers lazy por TagId**:
   [docs/enhancements/headers.md](../docs/enhancements/headers.md).
5. **Router**: trie, `onResponse`, middleware por ruta:
   [docs/enhancements/router.md](../docs/enhancements/router.md).
6. TLS y JSON parse real.
