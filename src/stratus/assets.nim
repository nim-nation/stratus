## stratus/assets — declared static files: read, hash, name.
##
## A value module: std only, no HTTP. Two declarations, two intents:
##
## - `assetsOf(dir, names)` declares an explicit list. A missing file is a
##   source typo, so it is a `Result` Err at boot.
## - `assetsIn(dir)` declares a built directory (a Vite dist). Its presence
##   is the dev/bundle switch: absent means "the bundler serves it", so it
##   loads as an empty set instead of failing.
##
## The same value feeds the router, the Inertia adapter and a static writer,
## so the bytes that were hashed are the bytes that are served, and `url` is
## the only producer of a public path.

import std/[syncio, strutils, result, algorithm]
import std/dirs, std/paths
import std/crypto/sha2

type
  AssetError* = object
    path*: string
    detail*: string

  Naming* = enum
    nmHashed     ## the public name carries the hash: "site-3f9a1c2b.css"
    nmVerbatim   ## the on-disk name is the public name: "app.js" (Vite)

  CachePolicy* = enum
    cpRevalidate  ## no-cache + ETag: a stable name whose bytes can change
    cpImmutable   ## public, max-age=1y, immutable: the name carries the hash
    cpNone        ## no Cache-Control at all

  Asset* = object
    name*: string        ## declared name, relative: "site.css", "sub/icon.svg"
    source*: string      ## where it was read from
    target*: string      ## public file name, relative to the prefix
    digest*: string      ## sha256 hex of the bytes: the ETag source
    content*: string     ## the bytes that were hashed: serve these
    cache*: CachePolicy  ## implied by the naming, fixed at load

  Assets* = object
    items*: seq[Asset]
    prefix*: string      ## "/assets/": the one public prefix
    naming*: Naming

func `$`*(e: AssetError): string =
  result = e.detail & ": " & e.path

# ----------------------------------------------------------- the public URL --

func assetPrefix*(p: string): string =
  ## The one normal form of a prefix: leading slash, trailing slash, no
  ## repeated slashes. "", "/", "assets" and "/assets" all mean "/assets/",
  ## so the router, the writer and the shell cannot disagree.
  result = "/"
  var prevSlash = true
  for c in p:
    if c == '/':
      if not prevSlash:
        result.add c
        prevSlash = true
    else:
      result.add c
      prevSlash = false
  if not prevSlash:
    result.add '/'

func assetUrl*(a: Assets; it: Asset): string =
  ## The one public path of an asset. Both terminals consume it. The prefix
  ## is normalized here, so a hand-built value (a test, a writer) cannot
  ## disagree with the router about the leading or trailing slash.
  result = assetPrefix(a.prefix) & it.target

proc url*(a: Assets; name: string): string =
  ## The public URL of a declared asset. An unknown name is a programming
  ## error and yields an empty URL, like folio always did.
  for it in a.items:
    if it.name == name:
      return assetUrl(a, it)
  result = ""

proc count*(a: Assets): int =
  result = a.items.len

func stylesheets*(a: Assets): seq[string] =
  ## Every CSS asset as a public URL, in declaration order. A shell that is
  ## the only HTML of the app uses this to link what the bundler extracted.
  result = @[]
  for it in a.items:
    if it.target.endsWith(".css"):
      result.add assetUrl(a, it)

# ---------------------------------------------------------------- the files --

func splitExt(name: string): (string, string) =
  ## The extension of the basename. A dot in a directory ("v1.2/app") is not
  ## an extension, and a leading dot (".env") is not one either.
  var slash = -1
  var dot = -1
  for i, c in name:
    if c == '/':
      slash = i
      dot = -1
    elif c == '.':
      dot = i
  if dot > slash + 1:
    result = (name[0 ..< dot], name[dot .. ^1])
  else:
    result = (name, "")

func validName(name: string): bool =
  ## A relative asset name: no leading slash, no empty segment, no "..".
  ## Anything else could not be mounted as a route or would escape the dir.
  if name.len == 0 or name[0] == '/':
    return false
  var start = 0
  var i = 0
  while i <= name.len:
    if i == name.len or name[i] == '/':
      if i == start:
        return false
      if i - start == 2 and name[start] == '.' and name[start + 1] == '.':
        return false
      start = i + 1
    else:
      let c = name[i]
      if not ((c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or
              (c >= '0' and c <= '9') or c == '.' or c == '_' or c == '-'):
        return false
    inc i
  result = true

func hashedTarget(name, digest: string): string =
  let (base, ext) = splitExt(name)
  result = base & "-" & digest[0 .. 7] & ext

proc readAsset(dir, name: string; naming: Naming): Result[Asset, AssetError] =
  if not validName(name):
    return err(AssetError(path: name, detail: "invalid asset name"))
  let source = dir & "/" & name
  var content = ""
  try:
    content = readFile(source)
  except:
    return err(AssetError(path: source, detail: "cannot read asset"))
  let digest = toHex(sha256(content))
  let target = if naming == nmHashed: hashedTarget(name, digest) else: name
  let cache = if naming == nmHashed: cpImmutable else: cpRevalidate
  result = ok(Asset(name: name, source: source, target: target,
                    digest: digest, content: content, cache: cache))

proc append(a: var Assets; item: Asset): Result[int, AssetError] =
  ## Two names can hash to the same target (a truncated digest) or two
  ## declared names can be the same. That is a boot error, not a silent
  ## overwrite: `immutable` would cache the wrong bytes forever.
  for it in a.items:
    if it.target == item.target:
      return err(AssetError(path: item.source,
                            detail: "duplicate target " & item.target))
  a.items.add item
  result = ok(a.items.len)

proc loadAll(dir: string; names: seq[string];
             prefix: string; naming: Naming): Result[Assets, AssetError] =
  var a = Assets(items: @[], prefix: assetPrefix(prefix), naming: naming)
  for name in names:
    case readAsset(dir, name, naming)
    of Err(e):
      return err(e)
    of Ok(item):
      case append(a, item)
      of Err(e):
        return err(e)
      of Ok(n):
        discard
  result = ok(a)

proc assetsOf*(dir: string; names: openArray[string];
               prefix = "/assets/"; naming = nmHashed): Result[Assets, AssetError] =
  ## Reads every declared file, hashes its content and computes its URL once,
  ## at boot. A missing file is a value, not a crash and never a request 500.
  var wanted: seq[string] = @[]
  for name in names:
    wanted.add name
  result = loadAll(dir, wanted, prefix, naming)

proc isHidden(name: string): bool =
  ## Dotfiles and dot-directories (`.vite/`, `.DS_Store`) are build plumbing,
  ## not public assets.
  if name.len > 0 and name[0] == '.':
    return true
  var i = 0
  while i + 1 < name.len:
    if name[i] == '/' and name[i + 1] == '.':
      return true
    inc i
  result = false

proc assetsIn*(dir: string; prefix = "/assets/";
               naming = nmVerbatim): Result[Assets, AssetError] =
  ## A built directory as one value. Read once at boot, sorted so the order
  ## is deterministic. A directory that does not exist is empty: that is the
  ## dev mode, where the bundler serves the files. A directory that exists
  ## but cannot be walked is an error.
  var names: seq[string] = @[]
  try:
    for p in walkDirRec(path(dir), relative = true):
      # The public name is always slash-separated, whatever the platform.
      let name = ($p).replace('\\', '/')
      if validName(name) and not isHidden(name):
        names.add name
  except:
    return err(AssetError(path: dir, detail: "cannot read directory"))
  names.sort()
  result = loadAll(dir, names, prefix, naming)

# ------------------------------------------------------------ content types --

func contentTypeOf*(name: string): string =
  ## By extension, lowercased. Unknown is octet-stream: never text/html.
  result = "application/octet-stream"
  var dot = -1
  for i, c in name:
    if c == '.':
      dot = i
  if dot < 0:
    return
  let ext = toLowerAscii(name[dot + 1 .. ^1])
  case ext
  of "css": result = "text/css; charset=utf-8"
  of "js", "mjs": result = "text/javascript; charset=utf-8"
  of "json", "map": result = "application/json; charset=utf-8"
  of "svg": result = "image/svg+xml"
  of "png": result = "image/png"
  of "jpg", "jpeg": result = "image/jpeg"
  of "gif": result = "image/gif"
  of "webp": result = "image/webp"
  of "avif": result = "image/avif"
  of "ico": result = "image/x-icon"
  of "woff": result = "font/woff"
  of "woff2": result = "font/woff2"
  of "ttf": result = "font/ttf"
  of "otf": result = "font/otf"
  of "txt": result = "text/plain; charset=utf-8"
  of "csv": result = "text/csv; charset=utf-8"
  of "html": result = "text/html; charset=utf-8"
  of "webmanifest": result = "application/manifest+json; charset=utf-8"
  of "zip": result = "application/zip"
  of "xml": result = "application/xml; charset=utf-8"
  of "wasm": result = "application/wasm"
  of "pdf": result = "application/pdf"
  of "mp4": result = "video/mp4"
  of "webm": result = "video/webm"
  of "mp3": result = "audio/mpeg"
  of "ogg": result = "audio/ogg"
  of "wav": result = "audio/wav"
  else: discard