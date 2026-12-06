## Sessions, flash and validation errors with helm. The demo is a form that
## redirects back with flash on success and with named errors on failure.
##
##   nimony c -o:bin/inertia-session examples/inertia/session/main.nim
##   ./bin/inertia-session
##
## Then, in examples/inertia/ui:
##   PORT=5177 STRATUS_TARGET=http://localhost:18085 pnpm dev -- --bypass-lock

import std/[syncio, envvars, strutils, json, logging]
import stratus
import jot
import helm

proc portFromEnv(): uint16 =
  let s = getEnv("STRATUS_PORT")
  if s.len == 0:
    result = 18086'u16
  else:
    try:
      result = uint16(parseInt(s))
    except:
      result = 18086'u16

proc entryFromEnv(): string =
  let s = getEnv("STRATUS_INERTIA_ENTRY")
  if s.len == 0:
    result = "/src/views/session.tsx"
  else:
    result = s

var logger: Logger
addHandler(newConsoleLogger())

let sessionStore = newMemoryStore()
let sessionCfg = developmentSessionConfig()

proc subscribePage(x: Exchange) {.passive.} =
  x.respondPage(page("Session")
    .put("plans", @["Free", "Pro"])
    .withTitle("Subscribe"))

proc subscribe(x: Exchange) {.passive.} =
  var name = ""
  var email = ""
  try:
    var doc = parseJson(x.get(Body()))
    name = doc{"name"}.getStr().strip()
    email = doc{"email"}.getStr().strip()
  except:
    discard

  let s = sessionOf(x)
  var errors: seq[ErrorEntry] = @[]
  if name.len == 0:
    errors.add ErrorEntry(bag: "", field: "name", message: "Tell us your name.")
  if not email.contains("@"):
    errors.add ErrorEntry(bag: "", field: "email",
                          message: "Enter a valid email address.")

  if errors.len > 0:
    s.putErrors(errors)
    x.respond(redirect("/subscribe"))
    return

  s.flash("success", "Welcome, " & name & ".")
  x.respond(redirect("/subscribe"))

proc fragment(x: Exchange) {.passive.} =
  let s = sessionOf(x)
  s.markPreserveFragment()
  x.respond(redirect("/subscribe#plans"))

# The adapter carries the session providers; the rest is the usual Inertia
# composition. withSessions is outermost so the providers see the session.
let adapter = withInertiaSessions(inertia(
  version = "1",
  title = "Nimony × drift — session",
  entry = entryFromEnv()))

let app = stratus(newGraph())
  .around(withSessions(sessionStore, sessionCfg))
  .around(inertiaMiddleware(adapter))
  .mount("/", routes()
    .get("/subscribe", subscribePage)
    .post("/subscribe", subscribe)
    .get("/fragment", fragment))

proc main() {.passive, raises.} =
  info("inertia session on ", portFromEnv())
  info("entry ", entryFromEnv())
  run(app, defaultConfig(portFromEnv()))

try:
  main()
except:
  echo "server failed"