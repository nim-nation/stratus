import std/[syncio, assertions]
import std/threadpool
import std/channels
import std/http/httpmsg
import stratus/dep
import stratus/http
import ./harness

{.feature: "assumeSync".}

proc body(x: Exchange) {.passive.} =
  x.respond(text("seam"))

let (rx, tx) = channel[int](1)

proc runIt(x: Exchange) {.passive.} =
  call(body, x)
  try:
    discard tx.send(1)
  except:
    discard

var g = newGraph()
let tags = newHttpTags()
let req = Request(meth: "GET", methodTag: TagId(0'u32), path: "/", query: "",
                  headers: newSeq[Header](), body: "", peer: "")
let x = newExchange(req, resolver(g), tags)

initPool(1)
submit(delay(runIt(x)), 0)
var got = 0
try:
  discard rx.recv(got)
except:
  discard
shutdownPool()

eqInt(got, 1, "seam completed")
eqInt(x.pending.status, 200, "seam status")
eqStr(x.pending.data, "seam", "seam body")

finish()
