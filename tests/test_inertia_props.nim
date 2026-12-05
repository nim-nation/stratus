import std/[syncio, assertions, strutils, json]
import std/http/httpmsg
import vessel
import stratus/http
import jot
import ./harness

{.feature: "assumeSync".}

proc writer42(b: JsonBuilder) = b.put(42)

proc checkProp(p: Page; index: int; name: string; mode: PropMode;
               what: string) =
  eqStr(p.props[index].name, name, what & " name")
  check(p.props[index].mode == mode, what & " mode")

block builders:
  let p = page("Users/Index")
  eqStr(p.component, "Users/Index", "component")
  eqInt(p.props.len, 0, "no props yet")

  let q = p.put("users", @[1, 2]).always("auth", "ada").optional("stats", 7)
  eqInt(q.props.len, 3, "three props")
  checkProp(q, 0, "users", pmPut, "put")
  checkProp(q, 1, "auth", pmAlways, "always")
  checkProp(q, 2, "stats", pmOptional, "optional")

block deferred:
  let p = page("Home")
    .deferred("stats", writer42)
    .deferred("extra", proc (b: JsonBuilder) {.closure.} = b.put("x"), "slow")
  checkProp(p, 0, "stats", pmDeferred, "deferred")
  eqStr(p.props[0].group, "default", "deferred default group")
  eqStr(p.props[1].group, "slow", "deferred named group")

block merge:
  let p = page("Feed")
    .merge("feed", @[1])
    .merge("users", @[1, 2], matchOn = "id")
    .prepend("newest", @[3])
    .deepMerge("stats", %*{"a": 1})
  check(pfMerge in p.props[0].flags, "merge flag")
  check(pfMerge in p.props[1].flags, "merge with match flag")
  check(pfPrepend in p.props[2].flags, "prepend flag")
  check(pfDeepMerge in p.props[3].flags, "deep merge flag")
  eqInt(p.matches.len, 1, "one match entry")
  eqStr(p.matches[0].prop, "users", "match prop")
  eqStr(p.matches[0].field, "id", "match field")

block once:
  let p = page("Home").once("countries", @["AR", "BR"])
  check(pfOnce in p.props[0].flags, "once flag")
  eqInt(p.props[0].expiresAt, 0, "no expiry by default")
  let q = page("Home").once("countries", @["AR"], expiresAt = 1700)
  eqInt(q.props[0].expiresAt, 1700, "explicit expiry")

block metadata:
  let p = page("Form")
    .error("email", "is required")
    .errorIn("login", "password", "too short")
    .flash("success", "Saved")
    .withTitle("Sign up")
    .withUrl("/subscribe")
  eqInt(p.errors.len, 2, "two errors")
  eqStr(p.errors[0].bag, "", "default bag")
  eqStr(p.errors[1].bag, "login", "named bag")
  eqInt(p.flashes.len, 1, "one flash")
  eqStr(p.title, "Sign up", "title")
  eqStr(p.url, "/subscribe", "url")

block shadow:
  let p = page("Home").put("auth", "page").put("count", 2)
  eqInt(p.propIndex("auth"), 0, "auth present")
  eqInt(p.propIndex("count"), 1, "count present")
  eqInt(p.propIndex("nope"), -1, "missing prop")

block writers:
  let p = page("Home")
    .putWriter("a", writer42)
    .alwaysWriter("b", writer42)
    .optionalWriter("c", writer42)
    .mergeWriter("d", writer42, "id")
    .prependWriter("e", writer42)
    .deepMergeWriter("f", writer42)
    .onceWriter("g", writer42, 99)
    .flashWriter("h", writer42)
  eqInt(p.props.len, 7, "writer props")
  eqInt(p.flashes.len, 1, "writer flash")
  eqStr(p.matches[0].field, "id", "writer match")

finish()