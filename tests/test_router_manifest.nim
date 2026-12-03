import std/[syncio, assertions]
import std/result
import stratus/dep
import stratus/http
import ./harness

{.feature: "assumeSync".}

proc h(x: Exchange) {.passive.} = x.respond(text("ok"))

var g = newGraph()
let app = stratus(g)
  .mount("/api", routes()
    .get("/users", h)
    .post("/users", h)
    .mount("/v1", routes().get("/health", h)))
  .mount("/internal", routes().get("/health", h))

let sealed =
  case app.seal()
  of Ok(s): s
  of Err(e): raiseAssert("seal failed: " & $e)

let man = sealed.manifest
eqInt(man.routes.len, 4, "manifest route count")
eqStr(man.routes[0].meth, "GET", "manifest method 0")
eqStr(man.routes[0].path, "/api/users", "manifest path 0")
eqStr(man.routes[1].meth, "POST", "manifest method 1")
eqStr(man.routes[2].path, "/api/v1/health", "manifest nested path")
eqStr(man.routes[3].path, "/internal/health", "manifest second mount")

finish()
