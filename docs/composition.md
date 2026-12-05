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

## Middleware

- Una **fábrica** de middleware es pura: `func nombre(...): Middleware`.
  No lleva `.passive`; corre en `seal()`, no por request.
- El `Handler` que devuelve sí es `{.passive, closure.}` y puede llamar
  `next` o no hacerlo (short-circuit).
- El handler conserva **un solo terminal**: `respond`/`respondJson`.
  El post-proceso muta `x.pending` o un `var Response`; nunca responde de
  nuevo.
- Por ruta: `routes().get("/x").around(mw).handle(h)`.
- Por subárbol: `routes().around(mw).onResponse(f)`.

```nim
func withServerTag(): Middleware =
  result = proc (next: Handler): Handler {.closure.} =
    result = proc (x: Exchange) {.passive, closure.} =
      next(x)
      x.pending.setHeader("x-stratus", "demo")
```

## Terminales

- `x.respondJson(Result[T, DbError])`: Breeze aplica la política
  `DbError -> DbFailure -> Fault`.
- `x.respondJson(result.toFault())`: la traducción del error es visible.
- `x.respond(Result[T, Fault])`: respuesta no JSON.
- `x.respond(value)`: respuesta directa sin `Result`.

## Dónde vive cada cosa

| Necesidad | Paquete |
|---|---|
| Tipo `Result` | `std/result` |
| `map`/`flatMap`/`mapErr`/`orElse` | `tide` |
| `respond`/`respondJson`/`get` | `stratus` |
| `findOne`/`findAll` | `siphon` |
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
