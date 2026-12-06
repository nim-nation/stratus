## Shared data, handlers and routes for the full Inertia demo.
##
## `app` and `styled` mount this same surface; they only differ in the HTML
## shell. `hello` deliberately does not: it is the smallest example and uses
## its own entry (ui/src/views/hello.tsx) with no navigation.

import std/[strutils, uri, json]
import stratus
import jot

type
  User* = object
    id*: int
    name*: string
    role*: string

  Post* = object
    id*: int
    title*: string
    author*: string

let users* = @[
  User(id: 1, name: "Ada Lovelace", role: "mathematician"),
  User(id: 2, name: "Grace Hopper", role: "compiler pioneer"),
  User(id: 3, name: "Edsger Dijkstra", role: "algorithmist"),
  User(id: 4, name: "Barbara Liskov", role: "type theorist")
]

let countries* = @["AR", "BR", "CL", "UY"]

let demoShared* = @[
  shared("auth", proc (x: Exchange; b: JsonBuilder) {.closure.} =
    b.put(%*{"user": "Ada", "role": "admin"})),
  sharedValue("app", "Nimony × drift")
]

proc feedPage*(page: int): seq[Post] =
  ## A page of the feed, used with mergeProps so "load more" appends.
  let start = (if page < 1: 0 else: (page - 1) * 3) + 1
  result = @[]
  var i = 0
  while i < 3:
    let id = start + i
    result.add Post(id: id, title: "Dispatch #" & $id,
                    author: users[id mod users.len].name)
    inc i

proc statsWriter*(b: JsonBuilder) =
  ## Deferred: this body only runs when the client asks for "stats".
  b.put(%*{"users": users.len, "countries": countries.len, "uptime": "3h 12m"})

proc demoHome*(x: Exchange; message, title: string) =
  ## The shared home page. Each example passes its own message and title so
  ## the shell stays the visible difference.
  let pageNo = x.get(Query[int](name: "page"))
  let welcome = x.get(Query[string](name: "welcome"))
  var p = page("Home")
    .put("message", message)
    .merge("feed", feedPage(if pageNo < 1: 1 else: pageNo))
    .deferred("stats", statsWriter)
    .once("countries", countries)
  if title.len > 0:
    p = p.withTitle(title)
  if welcome.len > 0:
    p = p.flash("success", "Welcome, " & welcome & ".")
  x.respondPage(p)

proc usersIndex*(x: Exchange) {.passive.} =
  let p = page("Users/Index")
    .put("users", users)
    .always("total", users.len)
  x.respondPage(p)

proc usersShow*(x: Exchange) {.passive.} =
  let id = x.get(Path[int](name: "id"))
  var found = false
  var user = User(id: 0, name: "", role: "")
  var i = 0
  while i < users.len:
    if users[i].id == id:
      user = users[i]
      found = true
    inc i
  if not found:
    x.fail(notFound("user " & $id))
  else:
    x.respondPage(page("Users/Show").put("user", user))

proc labsStats(b: JsonBuilder) =
  b.put(%*{"score": 42})

proc labsPage*(x: Exchange) {.passive.} =
  ## Exercises the client helpers: optional (WhenVisible), deferred
  ## (Deferred), useProp, usePoll, useHttp and Form.
  x.respondPage(page("Labs")
    .put("message", "Labs page")
    .optional("lazy", "Loaded only when visible")
    .deferred("stats", labsStats)
    .withTitle("Labs"))

proc labsSubmit*(x: Exchange) {.passive.} =
  x.respond(redirect("/labs?sent=1"))

proc labsApi*(x: Exchange) {.passive.} =
  x.respond(stratus.json("{\"ok\":true,\"received\":true}"))

proc feedIndex*(x: Exchange) {.passive.} =
  ## Infinite scroll: `posts` is a wrapper object, so the merge path is
  ## `posts.data`; the scroll metadata drives the client's next page.
  var current = x.get(Query[int](name: "page"))
  if current < 1:
    current = 1
  let previous = if current > 1: current - 1 else: -1
  let next = if current < 5: current + 1 else: -1
  x.respondPage(page("Feed")
    .scroll("posts", %*{"data": feedPage(current)},
      scrollMeta("page", current, previous, next), matchOn = "id")
    .withTitle("Feed"))

proc subscribeForm*(x: Exchange) {.passive.} =
  x.respondPage(page("Subscribe").put("plans", @["Free", "Pro"]))

proc subscribe*(x: Exchange) {.passive.} =
  var doc = parseJson(x.get(Body()))
  let name = doc{"name"}.getStr()
  let email = doc{"email"}.getStr()
  var p = page("Subscribe").put("plans", @["Free", "Pro"])
  var ok = true
  if name.len == 0:
    p = p.error("name", "Tell us your name.")
    ok = false
  if not email.contains("@"):
    p = p.error("email", "Enter a valid email address.")
    ok = false
  if ok:
    x.respond(redirect("/?welcome=" & encodeUrl(name)))
  else:
    x.respondPage(p)

proc demoDenied*(x: Exchange) {.passive.} =
  ## A page-level 403: the error bridge renders it as the Error component.
  x.fail(forbidden("the demo hides this page"))

proc demoFailure*(x: Exchange) {.passive.} =
  ## A page-level 500. The page shows the status and a safe message; the
  ## detail ("demo: an intentional fault") stays out of the response.
  x.fail(internal("demo: an intentional fault"))

proc demoRoutes*(home: Handler): Router =
  ## The full demo surface. `home` is the only route each example owns.
  result = routes()
    .get("/", home)
    .get("/users", usersIndex)
    .get("/users/:id", usersShow)
    .get("/feed", feedIndex)
    .get("/labs", labsPage)
    .post("/labs/submit", labsSubmit)
    .get("/labs/api", labsApi)
    .post("/labs/api", labsApi)
    .get("/subscribe", subscribeForm)
    .post("/subscribe", subscribe)
    .get("/admin", demoDenied)
    .get("/boom", demoFailure)
