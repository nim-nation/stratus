import std/[syncio, strutils]
import stratus/http/types
import ./harness

# A type from "the app" with its own representation.
type Dto = object
  id: int
  name: string

proc intoResponse(d: Dto): Response =
  json("{\"id\":" & $d.id & ",\"name\":\"" & d.name & "\"}")

# The concept is what generic code sees.
proc render[T: IntoResponse](v: T): Response =
  v.intoResponse()

eqStr(intoResponse("hi").data, "hi", "string")
eqInt(intoResponse(42).status, 200, "int status")
eqStr(intoResponse(42).data, "42", "int body")
eqStr(intoResponse(true).data, "true", "bool true")
eqStr(intoResponse(false).data, "false", "bool false")

let d = render(Dto(id: 7, name: "ada"))
eqInt(d.status, 200, "dto status")
eqStr(d.headers.get("content-type"), "application/json; charset=utf-8", "dto type")
check(d.data.contains("\"id\":7"), "dto id")
check(d.data.contains("\"name\":\"ada\""), "dto name")

finish()
