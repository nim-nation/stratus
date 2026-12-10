# stratus examples

Todos los ejemplos corren desde la raíz del repo (`cd stratus`), con las
dependencias ya resueltas (`nimk install`, o
`sh ci/bootstrap-nimble.sh && pnak fetch --parallel:auto` una vez;
`nimony.paths` apunta a `src/` y `deps/`). El manifiesto fuente es
`stratus.nimk` (el `.nimble` se renderiza para pnak y está gitignored).
La configuración se lee **solo del entorno del proceso**
con helpers locales `std/envvars` (`envPort`/`envInt`/`envString` en cada
`main.nim`): los valores inválidos cortan el boot con mensaje y exit 1.
No hay carga de `.env` ni dependencia de `loam` en los ejemplos.

| Ejemplo | Puerto por defecto | Variables |
|---|---:|---|
| [`hello/`](hello/main.nim) | 8080 | `STRATUS_PORT`, `STRATUS_BODY_LIMIT` |
| [`http-features/`](http-features/main.nim) | 18084 | `STRATUS_PORT`, `STRATUS_BODY_LIMIT` |
| [`inertia/hello/`](inertia/hello/main.nim) | 18080 | `STRATUS_PORT`, `STRATUS_INERTIA_ENTRY` |
| [`inertia/app/`](inertia/app/main.nim) | 8080 | `STRATUS_PORT`, `STRATUS_BODY_LIMIT`, `STRATUS_INERTIA_ENTRY` |
| [`inertia/styled/`](inertia/styled/main.nim) | 18082 | `STRATUS_PORT`, `STRATUS_INERTIA_ENTRY` |
| [`static-spa/`](static-spa/main.nim) | 18090 | `STRATUS_PORT` |

Los ejemplos que leen configuración traen un `.env.example` como referencia
de las variables; es documentación, no lo lee ningún programa (`static-spa`
sólo toma `STRATUS_PORT`):

```sh
nimony c -o:bin/stratus-hello examples/hello/main.nim
STRATUS_PORT=18090 ./bin/stratus-hello
```

Los scripts de integración hacen exactamente eso para fijar puertos y
límites sin depender de archivos locales.

## Boot

No hay módulo de boot compartido: cada `main` declara sus helpers de
entorno junto a los imports. Es política de la app, no API de la librería.
El kernel no importa `loam` ni ningún paquete de configuración; eso lo
garantiza `ci/check_kernel_independence.sh`, y no hace falta que los
ejemplos agreguen paths de hermanos (`nimony.paths` alcanza).

```nim
import std/[envvars, strutils]

proc envPort(name: string, fallback: uint16): uint16 =
  let v = getEnv(name)
  if v.len == 0: return fallback
  try:
    result = parseInt(v).uint16
  except ErrorCode:
    echo "invalid ", name, ": ", v
    quit(1)
```

## Demos full-stack fuera de este repo

Los demos `live` (necesita `pulse`) y `session` (necesita `helm` + `anchor`),
antes en `examples/inertia/`, combinan varios paquetes del stack y no se
compilan en el CI de stratus, que debe vivir standalone. Viven en el repo
`nim-nation/examples` (`apps/inertia-live`, `apps/inertia-session`), junto con
el demo `helm-app`.