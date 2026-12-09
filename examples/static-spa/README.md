# static-spa

Una SPA servida por el kernel, sin proxy y sin que el server sepa qué
framework produjo el bundle.

```sh
nimony c -o:bin/static-spa examples/static-spa/main.nim
./bin/static-spa               # http://localhost:18090
```

Corré el binario desde la raíz del repo: el directorio del build
(`examples/static-spa/public`) es relativo al cwd, igual que el resto de
los ejemplos.

Abrí `/`, `/users/42` o cualquier ruta inventada: todas devuelven el mismo
`index.html` (la navegación es del cliente). `/assets/app.js` y
`/assets/app.css` se sirven desde memoria con su Content-Type, cache y ETag.

El fallback mira `Accept`: un browser manda `text/html` y recibe el index.
`curl` manda `Accept: */*` (que no incluye `text/html`), así que
`curl http://localhost:18090/` recibe 404 a propósito: el servidor no puede
saber que es una navegación. Para verlo con curl:
`curl -H 'Accept: text/html' http://localhost:18090/users/42`.

## Las dos piezas

```nim
let site = assetsIn("examples/static-spa/public", prefix = "/")
let app = stratus(newGraph())
  .around(spaFallback(site))          # 404 + Accept: text/html -> index
  .mount(staticRouter(site))          # una GET por archivo declarado
```

`spaFallback(site; skip = "/assets/")` es el default: un 404 bajo ese
prefijo es un archivo que falta, no una ruta del cliente. Si tu bundler
publica en otro lado, pasá su prefijo; `skip = ""` desactiva el carve-out.

- `staticRouter` no es un fallback: un archivo no declarado sigue su 404
  normal. `spaFallback` es la política de la SPA, separada y explícita.
- El fallback sólo reescribe un 404 **no matcheado** de un **GET/HEAD**
  que **acepta HTML**. Un 404 que respondió una ruta, un `fetch` con
  `Accept: application/json` o un chunk faltante bajo `/assets/` (el
  namespace del build) conservan su status; así el bundle no esconde
  errores.
- El índice es un asset más: sus bytes, su URL y su ETag son los que se
  hashearon al boot. El fallback responde `304` si el cliente ya lo tiene.
- `assetsIn(..., "/")` usa el prefijo raíz porque una SPA es dueña de `/` y
  el bundler pone los chunks bajo `/assets/`. El naming es `verbatim`
  (los nombres del build son estables), así que la cache es `no-cache` +
  ETag; si tu bundler hashea los nombres, `nmHashed` da `immutable`.

## ¿Y React?

El build de Vite/React es exactamente esta forma: `dist/index.html` +
`dist/assets/*.js|css`. El ejemplo commitea un build mínimo (sin Node) porque
lo que se prueba es el server, no el framework: cambiá `public/` por tu
`dist/` y funciona igual. El stack de UI de este repo es `drift` (Solid); no
hay un paquete React en el monorepo.

## Tests

La semántica (índice, assets, ruta de cliente, 404 en JSON, 404 en chunk y
`304`) está en `tests/test_http_assets.nim`; el ejemplo se compila en
`ci/check_examples.sh`. No hay un script `.sh` propio: la semántica se
prueba in-process, así que este ejemplo no agrega otro script de integración.