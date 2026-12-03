# Benchmarks

Comparación de **stratus** contra stacks populares con un cliente
multi-thread (`oha`), 3 corridas por endpoint y mediana. Es una base para
iterar, no un veredicto: un proceso por stack, sin tuning.

## Endpoints

| Ruta | Qué mide |
|---|---|
| `GET /text` | respuesta chica `text/plain` (13 bytes) |
| `GET /json` | respuesta chica `application/json` (27 bytes) |
| `GET /big` | respuesta de 1 MiB `text/plain` |
| `GET /users/:id` | path param + JSON (`{"id":N}`) |
| `POST /echo` | lectura de body `text/plain` (~80 bytes) + JSON (`{"bytes":N}`) |
| `GET /mw` | cadena de 3 middlewares pre-handler + `ok` |

`/echo` mide **ingesta de body**, no parsing de JSON: ningún stack parsea.
El parsing queda para la próxima iteración.

## Metodología

- `oha -z 3s -c 50 --no-tui --output-format json`, **3 corridas**, mediana.
- Sin warmup separado: la primera corrida forma parte de la mediana.
- Un proceso por stack, sin tuning, corridas secuenciales.
- Se reporta **requests/segundo** y **latencia media**; p99 está en el raw.
- Hardware: **Apple M4 Max, 14 cores, macOS 27.0.1**.
- Versiones: Nimony 0.6.4 · Node 26.13.1 · Bun 1.4.4 · Go 1.27.4 ·
  Rust 1.100.1 (axum 0.8.9, tokio 1.54.1) · Python 3.9.6
  (FastAPI 0.128.8, uvicorn 0.39.0) · oha 1.17.0.

## Resultados

### Requests/segundo (mediana de 3)

| Stack | `/text` | `/json` | `/big` | `/users/:id` | `POST /echo` | `/mw` |
|---|---:|---:|---:|---:|---:|---:|
| **stratus** (Nimony) | 86,992 | 86,403 | **11,387** | 86,694 | 86,049 | 87,614 |
| go (net/http) | **100,293** | **101,293** | 7,919 | **103,786** | **102,986** | **98,568** |
| axum (Rust) | 94,491 | 95,463 | 8,830 | 94,086 | 95,267 | 96,282 |
| elysia (Bun 1.4) | 85,580 | 83,930 | 5,870 | 82,980 | 76,502 | 82,767 |
| express (Node 26) | 52,565 | 52,327 | 1,909 | 56,509 | 44,661 | 51,579 |
| fastapi (Python 3.9) | 5,518 | 5,556 | 3,672 | 7,980 | 6,567 | 4,083 |

### Latencia media (ms, mediana de 3)

| Stack | `/text` | `/json` | `/big` | `/users/:id` | `POST /echo` | `/mw` |
|---|---:|---:|---:|---:|---:|---:|
| **stratus** | 0.574 | 0.577 | 4.390 | 0.576 | 0.580 | 0.570 |
| go | **0.497** | **0.492** | 6.315 | **0.480** | **0.484** | **0.506** |
| axum | 0.528 | 0.523 | 5.663 | 0.530 | 0.523 | 0.518 |
| elysia | 0.583 | 0.595 | 8.521 | 0.601 | 0.653 | 0.603 |
| express | 0.950 | 0.954 | 26.289 | 0.884 | 1.118 | 0.968 |
| fastapi | 9.072 | 9.008 | 13.635 | 6.268 | 7.616 | 12.270 |

Raw: [results.tsv](results.tsv) (medianas) y
[results-runs.tsv](results-runs.tsv) (las 3 corridas).

## Lectura

- **text/json:** Go primero (~100k), axum ~95k, stratus ~87k, Elysia ~85k.
  Stratus queda ~13% abajo de Go y ~8% abajo de axum; arriba de Express y
  FastAPI por mucho.
- **Middleware:** stratus hace 87.6k en `/mw` contra 87.0k en `/text`: la
  cadena de 3 hooks entra en el ruido. Express 51.6k vs 52.6k, axum 96.3k vs
  94.5k.
- **Path param:** stratus 86.7k (prácticamente gratis); Go 103.8k.
- **POST body:** stratus 86.0k; Express 44.7k (parsea el body); FastAPI 6.6k.
- **1 MiB:** **stratus gana** (11,387) sobre axum (8,830), Go (7,919),
  Elysia (5,870), FastAPI (3,672) y Express (1,909). El camino de respuesta
  grande es el punto más fuerte.
- **Elysia/Bun:** con `oha` da ~85k, no los ~20k de la corrida con `ab`. La
  anomalía anterior era el cliente, no Bun. Corregido.
- **FastAPI:** 5.5k text, 8.0k users, 4.1k con 3 `Depends` en `/mw`.

## Caveats

- 3 corridas de 3 s, c=50, mediana. Sin warmup separado.
- Un proceso por stack; sin tuning. FastAPI un worker de uvicorn, Node un
  thread; Go, axum y stratus usan todos los cores por defecto.
- stratus sube `maxRequests` a 10M para que el keep-alive no corte a las 1000.
- La primera corrida completa midió FastAPI contra un proceso viejo
  (`address already in use`). Se mató, se re-midió solo FastAPI y se mergearon
  las filas. El runner ahora **falla si el puerto está ocupado** antes de
  arrancar.
- TLS no está incluido: stratus todavía no expone TLS; los demás necesitarían
  certificados. Queda para la próxima (adaptador TLS o reverse proxy).

## Cómo correr

```sh
cd stratus

# cliente
brew install oha

# dependencias (una vez)
(cd benchmarks/express && npm install)
(cd benchmarks/elysia && bun install)
(cd benchmarks/go && go build -o server .)
(cd benchmarks/axum && cargo build --release)
python3 -m venv benchmarks/fastapi/.venv
benchmarks/fastapi/.venv/bin/pip install -r benchmarks/fastapi/requirements.txt

# todo
DURATION=3 RUNS=3 CONCURRENCY=50 ./benchmarks/run.sh

# un subconjunto
ONLY="stratus axum" ENDPOINTS="text users mw" ./benchmarks/run.sh
```

## Próxima iteración

- **TLS** (certificado self-signed) y HTTP/2 donde aplique.
- **JSON parse real** en `POST /json`: parsear un campo y devolverlo.
- **Middleware de post-proceso** (envolver la respuesta). Hoy el `Chain`
  genérico está bloqueado por H1; una alternativa es un hook puro
  `onResponse: proc (Response): Response` por ruta/subárbol.
- **Perfilar stratus** en `/text` y `/big`: `dispatch` copia el `Route`
  entero por request; `requestOf` copia todos los headers; `emit` crea un
  `HttpMsg` por respuesta; `splitPath` asigna un `seq` por request.
- 5 corridas y tablas de p50/p99; repetir en una máquina idle.
