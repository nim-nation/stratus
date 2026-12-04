## stratus/http/json — JSON responses at the HTTP boundary.
##
## The Exchange is the subject: `x.respondJson(value)` answers. Result-aware
## overloads let a handler end with a Result without an imperative unwrap.

import std/json
import std/result
import ./exchange
import ./types

proc respondJson*[T](x: Exchange; v: T) =
  var t = toJson(v)
  x.respond(json($t))

proc respondJson*[T](x: Exchange; r: Result[T, Fault]) =
  case r
  of Ok(v): x.respondJson(v)
  of Err(f): x.fail(f)
