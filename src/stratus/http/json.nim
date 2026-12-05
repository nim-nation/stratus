## stratus/http/json — JSON responses at the HTTP boundary.
##
## The Exchange is the subject: `x.respondJson(value)` answers. Result-aware
## overloads let a handler end with a Result without an imperative unwrap.

import std/json
import std/result
import ./exchange
import ./types

proc respondJson*[T](x: Exchange; v: T) =
  ## Serialize a value with std/json and answer. Use it for DTOs that
  ## std/json already knows; for a custom representation implement
  ## IntoResponse or serialize with jot first.
  var t = toJson(v)
  x.respond(json($t))

proc respondJson*[T](x: Exchange; r: Result[T, Fault]) =
  ## The result-aware boundary: Ok -> 200 JSON, Err -> the mounted
  ## FaultRenderer. Do not unwrap the Result in the middle of a handler.
  case r
  of Ok(v): x.respondJson(v)
  of Err(f): x.fail(f)
