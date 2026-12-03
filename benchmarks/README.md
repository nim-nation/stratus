# Benchmarks

Comparación mínima entre **stratus** y stacks populares. Es una **base** para
iterar, no un veredicto: un solo proceso por stack, sin tuning y con un cliente
que se satura antes que los stacks más rápidos.

## Endpoints

| Ruta | Respuesta |
|---|---|
| `GET /text` | `Hello, World!` (13 bytes, `text/plain`) |
| `GET /json` | `{"message":"Hello, World!"}` (27 bytes, `application/json`) |
| `GET /big` | 1 MiB de `x` (`text/plain`) |

## Metodología

- `ab -k -q -c 50 -t 5` (keep-alive, 50 conexiones, 5 segundos).
- Warmup: 200 requests con `-c 10`.
- Un proceso por stack, sin tuning, corridas secuenciales.
- Se reporta **requests/segundo** (media) y **latencia media por request**.
- Hardware: **Apple M4 Max, 14 cores, macOS 27.0.1**.
- Versiones: Nimony 0.6.4 · Node 26.13.1 · Bun 1.4.4 · Go 1.27.4 ·
  Rust 1.100.1 (axum 0.8.9, tokio 1.54.1) · Python 3.9.6
  (FastAPI 0.128.8, uvicorn 0.39.0).

## Resultados

### Requests/segundo

| Stack | `/text` | `/json` | `/big` (1 MiB) |
|---|---:|---:|---:|
| **stratus** (Nimony) | 78,110 | 80,772 | 9,534 |
| axum (Rust) | **88,076** | **90,253** | **10,052** |
| go (net/http) | 71,557 | 74,032 | 5,307 |
| express (Node 26) | 52,014 | 54,349 | 2,076 |
| elysia (Bun 1.4) | 20,692 | 20,352 | 5,475 |
| fastapi (Python 3.9) | 4,336 | 4,287 | 2,571 |

### Latencia media (ms)

| Stack | `/text` | `/json` | `/big` |
|---|---:|---:|---:|
| **stratus** | 0.640 | 0.619 | 5.245 |
| axum | **0.568** | **0.554** | **4.974** |
| go | 0.699 | 0.675 | 9.422 |
| express | 0.961 | 0.920 | 24.088 |
| elysia | 2.416 | 2.457 | 9.132 |
| fastapi | 11.532 | 11.663 | 19.445 |

Raw: [results.tsv](results.tsv).

## Lectura

- **text/json:** stratus queda segundo, ~11% abajo de axum y arriba de Go y
  Express. `ab` es single-threaded y probablemente el techo (~90k req/s): las
  diferencias entre los primeros son chicas y ruidosas.
- **1 MiB:** stratus está a ~5% de axum y duplica a Go/Express. El camino de
  respuesta grande está sano.
- **FastAPI** ~20x más lento en text/json, esperable para Python.
- **Elysia/Bun ~20k: anómalo.** Un `Bun.serve` crudo en la misma máquina da
  lo mismo (~20k), así que no es Elysia: es Bun 1.4.4 en este macOS. Re-medir
  con otra versión antes de concluir nada.

## Caveats

- `ab` no es el mejor cliente para stacks >100k req/s. Para la próxima:
  `oha -z 10s -c 100` o `wrk -t4 -c100 -d10s`.
- Un solo proceso/worker por stack. Go y axum usan todos los cores; Node y
  FastAPI usan uno; stratus usa el pool por defecto.
- Sin tuning: sin `workers`, `UV_THREADPOOL_SIZE`, `SO_REUSEPORT`, ni flags
  extra de release.
- Una corrida; la varianza esperable es ±5–10%.
- stratus sube `maxRequests` a 10M en el benchmark para que `ab -t` no corte
  la conexión keep-alive a las 1000 requests.

## Cómo correr

```sh
cd stratus

# dependencias (una vez)
(cd benchmarks/express && npm install)
(cd benchmarks/elysia && bun install)
(cd benchmarks/go && go build -o server .)
(cd benchmarks/axum && cargo build --release)
python3 -m venv benchmarks/fastapi/.venv
benchmarks/fastapi/.venv/bin/pip install -r benchmarks/fastapi/requirements.txt

# todo
DURATION=5 CONCURRENCY=50 ./benchmarks/run.sh

# un subconjunto
ONLY="stratus axum" ENDPOINTS="text json" ./benchmarks/run.sh
```

## Próxima iteración

- Cliente multi-thread (`oha`/`wrk`) para no medir el cliente.
- Más rutas: POST JSON, path params, cadena de middleware, TLS.
- Repetir 3 veces y reportar mediana.
- Perfilar stratus en `/big` (copia de la respuesta, escritura, framing).
