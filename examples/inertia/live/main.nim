## The live-props demo: one Nimony server, pulse for the socket, drift for
## the page. Open two tabs and send a message; both update, and the tab that
## sent it does not get its own broadcast twice.
##
##   nimony c -o:bin/inertia-live examples/inertia/live/main.nim
##   ./bin/inertia-live
##
## Then, in examples/inertia/ui:
##   PORT=5176 STRATUS_TARGET=http://localhost:18084 pnpm dev -- --bypass-lock

import std/[syncio, envvars, strutils, locks, json, logging]
import stratus
import jot
import pulse
import pulse/stratus
import pulse/inertia

{.feature: "assumeSync".}

const LiveChannelName = "chat"

var messages: seq[string] = @[]
var msgLock: Lock
initLock(msgLock)

let hub = newHub()
let live = newLiveHub(hub)

var logger: Logger
addHandler(newConsoleLogger())

proc portFromEnv(): uint16 =
  let s = getEnv("STRATUS_PORT")
  if s.len == 0:
    result = 18084'u16
  else:
    try:
      result = uint16(parseInt(s))
    except:
      result = 18084'u16

proc entryFromEnv(): string =
  let s = getEnv("STRATUS_INERTIA_ENTRY")
  if s.len == 0:
    result = "/src/views/live.tsx"
  else:
    result = s

proc snapshot(): seq[string] =
  acquire(msgLock)
  result = messages
  release(msgLock)

proc chatPage(x: Exchange) {.passive.} =
  x.respondPage(page("Chat")
    .live("messages", snapshot(),
      listeners = @[liveListener(livePublic(LiveChannelName),
                                 @["message.created"])])
    .withTitle("Live chat"))

proc sendMessage(x: Exchange) {.passive.} =
  var text = ""
  try:
    var doc = parseJson(x.get(Body()))
    text = doc{"text"}.getStr().strip()
  except:
    text = ""

  if text.len == 0:
    x.respondPage(page("Chat")
      .put("messages", snapshot())
      .error("text", "Write a message first.")
      .withTitle("Live chat"), status = 422)
    return

  acquire(msgLock)
  messages.add text
  let next = messages
  release(msgLock)

  ## The envelope carries the new value, so every other tab applies it
  ## without a reload. The origin tab is excluded by X-Socket-Id and gets
  ## the same data from the redirect's page response.
  discard live.publishTo(x, public(LiveChannelName), "message.created",
                         %*{"messages": next})
  x.respond(redirect("/"))

proc onLive(s: Session) {.passive.} =
  liveLoop(s)

let app = stratus(newGraph())
  .around(inertiaMiddleware(inertia(
    version = "1",
    title = "Nimony × drift — live",
    entry = entryFromEnv())))
  .mount("/", routes()
    .get("/", chatPage)
    .post("/messages", sendMessage)
    .ws("/live", hub, onLive))

proc main() {.passive, raises.} =
  info("inertia live on ", portFromEnv())
  info("entry ", entryFromEnv())
  run(app, defaultConfig(portFromEnv()))

try:
  main()
except:
  echo "server failed"