# Composición

Esta es la guía de estilo del stack. El objetivo es que un handler se lea como
una frase: datos que fluyen, un solo terminal HTTP.

## Principio

- **Datos value-first**: `q.findOne(User, db)`, `r.toFault()`.
- **HTTP Exchange-first**: `x.resolve(k)`, `x.respondJson(result)`.
- **Un solo terminal**: el handler termina en `respond` o `respondJson`.
- **El `Result` vive hasta el borde**: no hay `must`/`unwrap` en el medio.
- **Cálculo y efecto separados**: la query produce un `let`; el `respond` es
  la línea siguiente.

El sujeto cambia una sola vez, y a propósito: el pipeline de datos termina y el
`Exchange` responde. Eso no es mezclar estilos; es separar el cálculo del efecto.

## Golden path

```nim
proc getUser(x: Exchange) {.passive.} =
  let id = Query[int](name: "id").get(x)
  let db = x.resolve(kDb)
  let u = db.query(users).where(users.id == id).findOne(User, db)
  x.respondJson(u)
```

Lease: “traé el User con query(users), where(id), findOne(User, db); después
respondé JSON”.

## Nimony 0.6.5

Nimony no soporta UFCS genérico con corchetes:

```nim
q.findOne[User](db)   # error: undeclared field: 'findOne'
```

La forma portable usa un `typedesc`:

```nim
q.findOne(User, db)
q.findAll(User, db)
```

En una **llamada**, los argumentos con nombre llevan `=`:

```nim
inertia(version = "1")   # sí
inertia(version: "1")    # no: se parsea como construcción de objeto
```

## Middleware

- Una **fábrica** de middleware es pura: `func nombre(...): Middleware`.
  No lleva `.passive`; corre en `seal()`, no por request.
- El `Handler` que devuelve sí es `{.passive, closure.}` y puede llamar
  `next` o no hacerlo (short-circuit).
- El handler conserva **un solo terminal**: `respond`/`respondJson`.
  El post-proceso muta `x.pending` o un `var Response`; nunca responde de
  nuevo.
- Por ruta: `routes().get("/x").around(mw).handle(h)`.
- Por subárbol: `group("/api").around(mw).onResponse(f)`. Es la forma
  recomendada; `mount("/api", routes()...)` sin grupo es de bajo nivel.

```nim
func withServerTag(): Middleware =
  result = proc (next: Handler): Handler {.closure.} =
    result = proc (x: Exchange) {.passive, closure.} =
      next(x)
      x.pending.setHeader("x-stratus", "demo")
```

## Grupos

Un grupo es un `Router` con prefijo. **Es la forma recomendada para
organizar una app**: un módulo no repite `/api` en cada ruta y comparte
middleware y renderer con todo el subárbol. El ejemplo compilable es
`examples/hello/main.nim`.

```nim
let api = group("/api")
  .render(problemJson())
  .around(requireApiKey())
  .get("/users", listUsers)

let app = stratus(g)
  .around(withServerTag())
  .mount(api)
```

- `group(p)` construye; `mount` adjunta. El prefijo se compone en
  `seal()`; `dispatch` sigue viendo una tabla plana.
- Middleware y renderer se heredan por subárbol. Un `.render(f)` del hijo
  pisa el del padre.
- `mount("/otro", g)` compone: `/otro` + `g.prefix`.
- Los prefijos son estáticos. Un `:param` va en la ruta, no en el grupo.
- Un grupo por prefijo. Para partir rutas del mismo prefijo, anidá subgrupos
  dentro de un grupo común.
- Preferí `group("/api")` a `mount("/api", routes()...)`: el grupo tiene
  nombre, se reutiliza y se anida. No uses `mount("/", ...)` para dar
  middleware a una ruta; usá `RouteDef` o un grupo.

## Terminales

- `x.respondJson(Result[T, DbError])`: Breeze aplica la política
  `DbError -> DbFailure -> Fault`.
- `x.respondJson(result.toFault())`: la traducción del error es visible.
- `x.respond(Result[T, Fault])`: respuesta no JSON.
- `x.respond(value)`: respuesta directa sin `Result`.
- `x.respondPage(p)`: la página lee el adapter que `inertiaMiddleware` bindeó
  en el scope de la request. `respondPage(x, ia, p)` es la forma pura para
  tests. Un fault bajo el middleware se renderiza como la página `Error` con
  el status real.
- `x.fail(f)`: el `FaultRenderer` montado recibe la request
  (`render(x, f)`); `problemJson` la ignora. Un `.render(...)` explícito de
  un subárbol no se pisa desde un middleware de fallback. Los renderers por
  defecto ocultan el `detail` de un 500.
- `x.get(Body())`: el body ya fue leído con `Config.bodyLimit`; `Body.limit`
  todavía no se aplica. Si necesitás un límite por ruta, esperá el extractor
  que devuelve `Result`.

## Dónde vive cada cosa

| Necesidad | Paquete |
|---|---|
| Tipo `Result` | `std/result` |
| `map`/`flatMap`/`mapErr`/`orElse` | `tide` |
| `respond`/`respondJson`/`get`/`fail` | `stratus` |
| `Fault`/`problemJson`/`FaultRenderer` | `stratus/http` |
| `findOne`/`findAll` | `siphon` |
| `%*`/`JsonBuilder`/`JsonWriter` | `jot` |
| `LocalKey`/`bindLocal`/`local` (contexto por request) | `vessel` |
| `page`/`respondPage`/`inertia` | `stratus/http/inertia` |
| `DbError`/`DbFailure -> Fault` | `breeze` |
| `dep` | `breeze` |
| `must`/`unwrap` | no va |

## Anti-patrones

```nim
# No: el efecto de control corta la frase.
let u = x.must(db.query(users).findOne(User, db))
x.respondJson(u)

# No: mezcla el sujeto de datos con el sujeto HTTP en el medio.
let u = db.query(users).findOne(User, db).must(x)

# No: UFCS genérico con corchetes.
db.query(users).findOne[User](db)

# No: meter la query dentro del respond.
x.respondJson(db.query(users).findOne(User, db))
```

```nim
# Sí: cálculo y efecto en dos líneas, un solo terminal.
let u = db.query(users).where(users.id == id).findOne(User, db)
x.respondJson(u)
```

## Regla para nuevas helpers

Si una helper necesita menos de dos de `vessel`, `stratus` y `siphon`, no va
en Breeze. Si es composición genérica de `Result`, va en tide. Si es HTTP
puro, va en stratus. Si es SQL, va en siphon.
