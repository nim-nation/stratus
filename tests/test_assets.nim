import std/[syncio, strutils, result, assertions]
import ../src/stratus/assets
import ./harness

{.feature: "assumeSync".}

let css = case assetsOf("tests/static", ["site.css"])
  of Ok(a): a
  of Err(e): raiseAssert("load: " & $e)

eqInt(css.count, 1, "one asset")
check(css.url("site.css").startsWith("/assets/site-"), "hashed url")
check(css.url("site.css").endsWith(".css"), "keeps extension")
eqStr(css.url("nope.css"), "", "unknown asset")
eqStr(css.prefix, "/assets/", "prefix normalized")
eqStr(css.items[0].content, "body { color: #222; }\n", "content is the hashed bytes")
eqInt(css.items[0].digest.len, 64, "full sha256 digest")
check(css.items[0].cache == cpImmutable, "hashed is immutable")

# Prefix normal form: every spelling means the same public URL.
for form in ["/assets/", "/assets", "assets", "assets/", "//assets//"]:
  let a = case assetsOf("tests/static", ["site.css"], form)
    of Ok(x): x
    of Err(e): raiseAssert("prefix load: " & $e)
  eqStr(a.prefix, "/assets/", "prefix form: " & form)
  eqStr(a.url("site.css"), css.url("site.css"), "same url for " & form)

let root = case assetsOf("tests/static", ["site.css"], "")
  of Ok(x): x
  of Err(e): raiseAssert("root load: " & $e)
eqStr(root.prefix, "/", "empty prefix is the root")
eqStr(root.url("site.css"), "/" & root.items[0].target, "root url")

# Nested names keep the directory and hash the basename only.
let nested = case assetsOf("tests/static", ["sub/icon.svg"])
  of Ok(x): x
  of Err(e): raiseAssert("nested load: " & $e)
check(nested.url("sub/icon.svg").startsWith("/assets/sub/icon-"), "nested dir kept")

# Verbatim directory: Vite output, sorted, dotfiles skipped.
let built = case assetsIn("tests/static")
  of Ok(x): x
  of Err(e): raiseAssert("dir load: " & $e)
check(built.naming == nmVerbatim, "directory is verbatim")
eqInt(built.count, 3, "three visible files")
eqStr(built.items[0].name, "app.js", "sorted: app.js first")
eqStr(built.url("app.js"), "/assets/app.js", "verbatim url")
check(built.items[0].cache == cpRevalidate, "verbatim revalidates")
eqStr(built.url(".hidden"), "", "hidden file skipped")
eqStr(built.url(".vite/manifest.json"), "", "hidden dir skipped")
# Only route-safe names become assets; the directory walk drops the rest
# instead of registering a URL the router could not match.
eqStr(built.url("bad name.css"), "", "space in name skipped")
eqStr(built.stylesheets.join(","), "/assets/site.css", "stylesheets")

# A directory that does not exist is empty (the dev switch), not an error.
let absent = case assetsIn("tests/static/does-not-exist")
  of Ok(x): x
  of Err(e): raiseAssert("absent dir: " & $e)
eqInt(absent.count, 0, "absent dir is empty")

# Explicit declarations are strict.
case assetsOf("tests/static", ["missing.css"])
of Ok(a): raiseAssert("missing file must fail")
of Err(e): check(e.path.endsWith("missing.css"), "missing file names the path")

case assetsOf("tests/static", ["../escape.css"])
of Ok(a): raiseAssert("traversal name must fail")
of Err(e): check(e.detail.contains("invalid"), "traversal rejected")

case assetsOf("tests/static", ["bad name.css"])
of Ok(a): raiseAssert("a name with a space must fail")
of Err(e): check(e.detail.contains("invalid"), "space rejected")

case assetsOf("tests/static", ["icon@2x.png"])
of Ok(a): raiseAssert("a name with @ must fail")
of Err(e): check(e.detail.contains("invalid"), "@ rejected")

case assetsOf("tests/static", ["site.css", "site.css"])
of Ok(a): raiseAssert("duplicate name must fail")
of Err(e): check(e.detail.contains("duplicate"), "duplicate target rejected")

# Content types.
eqStr(contentTypeOf("app.JS"), "text/javascript; charset=utf-8", "js upper")
eqStr(contentTypeOf("x.css"), "text/css; charset=utf-8", "css")
eqStr(contentTypeOf("x.unknown"), "application/octet-stream", "unknown")
eqStr(contentTypeOf("README"), "application/octet-stream", "no extension")
eqStr(contentTypeOf("site.webmanifest"),
      "application/manifest+json; charset=utf-8", "webmanifest")
eqStr(contentTypeOf("song.mp3"), "audio/mpeg", "mp3")

finish()
