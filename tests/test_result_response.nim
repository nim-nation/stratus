import std/[syncio, strutils]
import std/http/httpmsg
import std/result
import vessel
import stratus/http
import ./harness

{.feature: "assumeSync".}

proc mkReq(query = ""): Request =
  Request(meth: "GET", methodTag: TagId(0'u32), path: "/", query: query,
          headers: newSeq[Header](), body: "", peer: "")

var g = newGraph()
let tags = newHttpTags()
let r = resolver(g)

# respond(Result): Ok becomes a value, Err becomes a Fault.
let okEx = newExchange(mkReq(), r, tags)
okEx.respond(ok[int, Fault](42))
eqInt(okEx.pending.status, 200, "respond Ok status")
eqStr(okEx.pending.data, "42", "respond Ok body")

let errEx = newExchange(mkReq(), r, tags)
errEx.respond(err[int, Fault](notFound("thing")))
eqInt(errEx.pending.status, 404, "respond Err status")
check(errEx.pending.data.contains("thing"), "respond Err body")

# respondJson(Result): same semantics, JSON representation.
let jsonOk = newExchange(mkReq(), r, tags)
jsonOk.respondJson(ok[string, Fault]("hi"))
check(jsonOk.pending.data.contains("\"hi\""), "respondJson Ok body")

let jsonErr = newExchange(mkReq(), r, tags)
jsonErr.respondJson(err[string, Fault](notFound("missing")))
eqInt(jsonErr.pending.status, 404, "respondJson Err status")
check(jsonErr.pending.data.contains("missing"), "respondJson Err body")

# Plain respondJson still works.
let plain = newExchange(mkReq(), r, tags)
plain.respondJson(7)
check(plain.pending.data == "7", "plain respondJson")

# Value-first extraction is a pure read, so both orders are available.
let q = newExchange(mkReq("id=7"), r, tags)
eqInt(Query[int](name: "id").get(q), 7, "value-first Query get")
eqStr(q.get(Query[string](name: "id")), "7", "Exchange-first Query get")

finish()
