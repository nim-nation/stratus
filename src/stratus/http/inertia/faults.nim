## stratus/http/inertia/faults — a Fault rendered as an Inertia page.
##
## This is the bridge between the kernel's FaultRenderer seam and the page
## terminal: a 404 or 500 under the Inertia subtree becomes the app's error
## component with the real status, so the client swaps it in like any page
## instead of showing its diagnostic modal.
##
## The renderer is built once at seal and holds only the adapter. It never
## captures the exchange: storing a closure over x inside x would make a
## reference cycle that atomicArc cannot collect, leaking one request each.

import ../exchange
import ../types
import ../view
import ./config
import ./props
import ./page

proc errorView(ia: Inertia; x: Exchange; f: Fault): View =
  ## A 500 gets a generic message and no detail: the response is for the
  ## user, the trace (when it exists) is for the log. Below 500 the detail is
  ## the fault's own, human-readable reason.
  let status = statusOf(f)
  var p = page(ia.errorComponent)
    .put("status", status)
    .put("message", titleOf(f))
  if status < 500:
    p = p.put("detail", detailOf(f))
  result = pageView(ia, x, p, status)

func inertiaFaults*(ia: Inertia): FaultRenderer =
  ## The same seam folio's siteFaults uses: a fault is a View. An empty
  ## error component disables the bridge and leaves the default format.
  if ia.errorComponent.len == 0:
    result = problemJson()
  else:
    result = viewFaults(proc (x: Exchange; f: Fault): View {.closure.} =
      result = errorView(ia, x, f))
