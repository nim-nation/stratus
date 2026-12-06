# stratus examples

Todos los ejemplos corren desde la raíz del repo (`cd stratus`). Cada uno
puede leer su propio `.env` opcional con `loam`; el kernel no importa `loam`
ni lo requiere `stratus.nimble`.

| Ejemplo | Puerto por defecto | `.env` |
|---|---:|---|
| [`hello/`](hello/main.nim) | 8080 | `examples/hello/.env` |
| [`http-features/`](http-features/main.nim) | 18084 | `examples/http-features/.env` |
| [`inertia/hello/`](inertia/hello/main.nim) | 18080 | `examples/inertia/hello/.env` |
| [`inertia/app/`](inertia/app/main.nim) | 8080 | `examples/inertia/app/.env` |
| [`inertia/styled/`](inertia/styled/main.nim) | 18082 | `examples/inertia/styled/.env` |

Para probar el soporte de `.env`:

```sh
cp examples/hello/.env.example examples/hello/.env
# editá STRATUS_PORT / STRATUS_BODY_LIMIT si querés
nimony c -o:bin/stratus-hello examples/hello/main.nim
./bin/stratus-hello
```

`STRATUS_PORT` y `STRATUS_BODY_LIMIT` se leen con getters tipados. Los
ejemplos de Inertia además usan `STRATUS_INERTIA_ENTRY`.

## Precedencia

El entorno real gana:

```sh
STRATUS_PORT=18090 ./bin/stratus-hello   # usa 18090, no el .env
```

Los scripts de integración hacen exactamente eso para fijar puertos y límites
sin depender de un archivo local.

## Helper compartido

`examples/common/env.nim` tiene `loadOrExit` y `valueOrExit`. Es política de
la app, no API de la librería: imprime `EnvError` seguro y corta el boot. El
código de una app real puede tener sus propios helpers o usar `case`.

```nim
let configEnv = loadOrExit(@["examples/hello/.env"])
let port = configEnv.getPort("STRATUS_PORT", 8080'u16).valueOrExit()
```

No leas `.env` por request ni desde un worker; `loadEnv` corre al arrancar,
antes del pool.