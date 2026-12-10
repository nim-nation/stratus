# Assets de Vite: manifiesto vs plugin (futuro)

Estado: **no implementado** (2026-12-09), diferido P2 en el [roadmap](roadmap.md). Deuda anotada al cerrar el serving
de assets ([docs/http-reference.md](../http-reference.md), "Assets
estáticos"): hoy el adapter recibe `ui` (el directorio del build) y `entry`
como datos, y el CSS se linkea porque el shell es el único HTML. Eso alcanza
mientras los nombres del build son estables y hay un solo entry.

## El problema

Un build de Vite puede:

- hashear los nombres (`assets/app-3f9a1c2b.js`), que es lo que hace que
  `Cache-Control: immutable` sea correcto;
- extraer el CSS a un archivo cuyo nombre no está en el JS (y, con
  code-splitting, partir el orden de carga en varios archivos: hoy el shell
  los linkea en orden alfabético);
- cambiar el entry entre dev (`/src/views/app.tsx`) y bundle;
- partir el bundle en chunks que se cargan por import dinámico.

Con nombres hasheados, el server no puede hardcodear `entry` ni adivinar el
CSS. Tampoco puede setear `Inertia.version` con algo que cambie en cada
deploy sin leer el build. El copiado `ui/dist -> ui-dist/` de
`package.sh` **no lo resuelve un plugin**: el binario necesita los archivos
al lado; lo que falta es el mapeo fuente -> archivo público.

## Opción A — manifiesto nativo de Vite (recomendada)

`vite.config.ts`: `build: { manifest: true }` escribe
`dist/.vite/manifest.json` (formato documentado de Vite): por cada entrada,
`file`, `css`, `imports`, `isEntry`.

Contrato propuesto para stratus:

```nim
# stratus/assets: lee el manifiesto una vez, al boot.
let ui = assetsManifest("ui-dist", ".vite/manifest.json",
                        sources = ["src/live.tsx"])

# stratus/http/inertia: deriva entry, styles y version del manifiesto.
let ia = inertia(version = ui.version, entry = ui.entry("/src/live.tsx"),
                 ui = ui.assets)
```

- `assetsManifest` resuelve `file` y `css` a URLs bajo el prefijo del build y
  carga los bytes con el loader actual; los archivos hasheados llevan
  `cpImmutable`, los estables `cpRevalidate`.
- `entry(source)` devuelve la URL pública de la entrada; `styles(source)` la
  lista de CSS.
- `version` es un hash del manifiesto (o del entry): cambia con el deploy y
  dispara el `409` de Inertia una vez, como corresponde.
- Un manifiesto ausente es "modo dev" (vacío), igual que `ui` hoy; uno
  presente pero inválido es error de arranque.
- El loader vive en `stratus/http/inertia` (donde `jot` ya está): el
  módulo de valor `stratus/assets` es std-only y no debe aprender JSON. Si
  se prefiere std, `std/json` en `assets` también compila con solo `src`.

Costo: un formato externo que hay que seguir (Vite lo documenta y es estable),
y decidir qué hacer con `imports`/chunks (basta con servir todo el
directorio; los chunks se resuelven por URL relativa).

## Opción B — plugin `@nimgular/vite-plugin-stratus`

Un plugin propio que emita `.stratus.json` con las claves que el server ya
entiende:

```json
{ "version": "a1b2c3", "entry": "/assets/app-a1b2c3.js",
  "styles": ["/assets/app-4d5e6f.css"] }
```

Ventajas sobre A: una sola forma (no parsear el spec de Vite), y puede
encargarse del modo dev (escribir el entry de Vite, el proxy, preloads).
Costos: un paquete JS más, versionado y mantenimiento; y el server igual
necesita el loader Nim del archivo. Solo lo justificaría si queremos
semántica propia o glue de dev; para el caso base, A alcanza.

## Qué no entra

- SSR: Solid/TSX necesita un runtime JS; el shell sigue siendo un
  `RootTemplate` ([inertia.md](../inertia.md), "El shell y el SSR").
- El proxy de dev: ya lo hace el `vite.config.ts` de cada UI
  (`STRATUS_TARGET`), no el plugin.
- HMR y el cliente: son de Vite/drift, no del serving de archivos.
- gzip precomprimido y range requests: fase 2 del módulo de assets, con o
  sin manifiesto.

## Cuándo hacerlo

Cuando el primer build real use nombres hasheados o más de un entry. Hasta
entonces, `ui = "ui-dist/assets"` + `no-cache` + ETag es correcto y más
simple; el manifiesto es una optimización de cache y de configuración, no un
requisito de producción.