## stratus — the convenience umbrella.
##
## import stratus
##
## gives you the DI, the HTTP values/router and the runtime. The layers are
## still separate modules (stratus/dep, stratus/http, stratus/serve); this
## module only re-exports them.

import stratus/dep
import stratus/http
import stratus/serve

export dep
export http
export serve
