import std/[syncio, cpuinfo]
import stratus/serve
import ./harness

let cfg = defaultConfig(8080'u16)

eqInt(int(cfg.port), 8080, "port")
eqInt(cfg.bodyLimit, 1024 * 1024, "body limit")
check(cfg.headMs > 0, "head deadline")
check(cfg.requestMs > 0, "request deadline")
check(cfg.idleMs > 0, "idle deadline")
check(cfg.maxRequests > 0, "max requests")
eqStr(cfg.serverName, "", "server name default")
check(cfg.checkTargets, "check targets default")
check(not cfg.compression, "compression default is off")

# The small pool is deliberate: max(2, min(4, cores div 2)).
let want = max(2, min(4, cpuinfo.countProcessors() div 2))
eqInt(cfg.poolSize, want, "pool size policy")

# A custom port only changes the port.
let zero = defaultConfig(0'u16)
eqInt(int(zero.port), 0, "zero port")
eqInt(zero.bodyLimit, cfg.bodyLimit, "same body limit")

finish()