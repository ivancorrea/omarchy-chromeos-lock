// Face unlock policy, kept free of QML so it can be tested with node.
//
// Facelock does the recognition through the omarchy-lock-face PAM service.
// This file only decides whether the lock may ask it to.

// Face attempts allowed per lock before only the password is accepted.
var MAX_FAILURES = 3
// Facelock gives up after its own timeout (5 s by default); this bounds a
// PAM conversation that never completes.
var GUARD_TIMEOUT_MS = 12000
var MAX_TRUSTED_NETWORKS = 8
var MAX_NETWORK_NAME = 32

// Facelock refuses RGB cameras unless [security] require_ir = false. When it
// still requires IR, it only ever matches through an infrared camera.
function parseRequireIr(tomlText) {
  var lines = String(tomlText || "").split("\n")
  var section = ""
  var requireIr = true
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i].replace(/#.*$/, "").trim()
    if (line.length === 0) continue
    var header = /^\[([^\]]+)\]$/.exec(line)
    if (header) { section = header[1].trim(); continue }
    if (section !== "security") continue
    var pair = /^require_ir\s*=\s*(true|false)$/.exec(line)
    if (pair) requireIr = pair[1] === "true"
  }
  return requireIr
}

function normalizeMac(value) {
  var mac = String(value || "").trim().toLowerCase()
  return /^([0-9a-f]{2}:){5}[0-9a-f]{2}$/.test(mac) && mac !== "00:00:00:00:00:00" ? mac : ""
}

function parseJsonArray(text) {
  try {
    var value = JSON.parse(String(text || ""))
    return Array.isArray(value) ? value : []
  } catch (e) {
    return []
  }
}

// MAC addresses of the routers behind the default routes, read from
// `ip -j route show default` and `ip -j neigh show`. A router the kernel
// could not reach (FAILED, INCOMPLETE) does not count.
function gatewayMacs(routesText, neighText) {
  var routes = parseJsonArray(routesText)
  var neighbours = parseJsonArray(neighText)
  var macs = []
  for (var r = 0; r < routes.length; r++) {
    var route = routes[r]
    if (!route || route.dst !== "default" || !route.gateway) continue
    for (var n = 0; n < neighbours.length; n++) {
      var entry = neighbours[n]
      if (!entry || entry.dst !== route.gateway || entry.dev !== route.dev) continue
      var states = Array.isArray(entry.state) ? entry.state : []
      if (states.indexOf("FAILED") !== -1 || states.indexOf("INCOMPLETE") !== -1) continue
      var mac = normalizeMac(entry.lladdr)
      if (mac && macs.indexOf(mac) === -1) macs.push(mac)
    }
  }
  return macs
}

// Network names come off the air, so keep them short and printable.
function cleanNetworkName(value) {
  return String(value || "").replace(/[\u0000-\u001f\u007f]/g, "").trim().slice(0, MAX_NETWORK_NAME)
}

// The SSID line of `iw dev`, for naming a network; empty on a wired link.
function parseSsid(iwText) {
  var match = /^\s*ssid\s+(.+)$/m.exec(String(iwText || ""))
  return match ? cleanNetworkName(match[1]) : ""
}

// Settings hold [{ mac, name }]; a bare MAC string is accepted too.
function normalizeTrustedNetworks(value) {
  var list = Array.isArray(value) ? value : []
  var out = []
  for (var i = 0; i < list.length && out.length < MAX_TRUSTED_NETWORKS; i++) {
    var item = list[i]
    var mac = normalizeMac(typeof item === "string" ? item : (item && item.mac))
    if (!mac) continue
    var seen = false
    for (var j = 0; j < out.length; j++) if (out[j].mac === mac) seen = true
    if (seen) continue
    out.push({ mac: mac, name: cleanNetworkName(item && typeof item === "object" ? item.name : "") })
  }
  return out
}

function isTrusted(currentMacs, trustedNetworks) {
  var trusted = normalizeTrustedNetworks(trustedNetworks)
  var macs = Array.isArray(currentMacs) ? currentMacs : []
  for (var i = 0; i < macs.length; i++) {
    for (var j = 0; j < trusted.length; j++) if (trusted[j].mac === macs[i]) return true
  }
  return false
}

// Why the lock may not ask for a face right now, or "" when it may.
//   off          face unlock is not enabled, set up, or enrolled
//   slept        the computer slept since it locked
//   attempts     too many faces were refused during this lock
//   away         an RGB camera, and not on a trusted network
// The network is checked last: it needs a probe, the others do not.
function blockReason(state) {
  if (!state || !state.enabled || !state.configured || !state.enrolled) return "off"
  if (state.slept) return "slept"
  if (state.failures >= MAX_FAILURES) return "attempts"
  if (!state.infrared && !state.trusted) return "away"
  return ""
}

// `threshold` under [recognition]; Facelock's default when it is unset.
var DEFAULT_THRESHOLD = 0.80
// The similarity an ordinary camera asks for once allowed.
var RGB_THRESHOLD = 0.85

function parseThreshold(tomlText) {
  var lines = String(tomlText || "").split("\n")
  var section = ""
  var threshold = DEFAULT_THRESHOLD
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i].replace(/#.*$/, "").trim()
    if (line.length === 0) continue
    var header = /^\[([^\]]+)\]$/.exec(line)
    if (header) { section = header[1].trim(); continue }
    if (section !== "recognition") continue
    var pair = /^threshold\s*=\s*([0-9]*\.?[0-9]+)$/.exec(line)
    if (pair) threshold = Number(pair[1])
  }
  return threshold
}

// The setup assistant's steps, in order. `irCamera` is true, false, or null
// when the probe could not tell. The camera step appears unless an infrared
// camera was seen, and is done once Facelock accepts an ordinary camera.
function setupSteps(state) {
  var steps = [
    { id: "install", done: !!state.installed },
    { id: "prepare", done: !!(state.installed && state.setupDone && state.daemonEnabled) }
  ]
  if (state.irCamera !== true) steps.push({ id: "camera", done: !!(state.installed && !state.requireIr) })
  steps.push({ id: "enroll", done: !!(state.installed && state.enrolled) })
  steps.push({ id: "pam", done: !!(state.installed && state.pam) })
  var current = -1
  for (var i = 0; i < steps.length; i++) {
    if (!steps[i].done) { current = i; break }
  }
  for (var j = 0; j < steps.length; j++) steps[j].current = j === current
  return steps
}

// The last line a failed command printed, fit for a one-line message.
function lastLine(text) {
  var lines = String(text || "")
    .replace(/\u001b\[[0-9;?]*[A-Za-z]/g, "")
    .replace(/[\u0000-\u0008\u000b-\u001f\u007f]/g, "")
    .split("\n")
  for (var i = lines.length - 1; i >= 0; i--) {
    var line = lines[i].trim()
    if (line.length > 0) return line.length > 200 ? line.slice(0, 199) + "…" : line
  }
  return ""
}

function setupComplete(steps) {
  for (var i = 0; i < steps.length; i++) if (!steps[i].done) return false
  return steps.length > 0
}

if (typeof module !== "undefined") {
  module.exports = {
    MAX_FAILURES: MAX_FAILURES,
    GUARD_TIMEOUT_MS: GUARD_TIMEOUT_MS,
    MAX_TRUSTED_NETWORKS: MAX_TRUSTED_NETWORKS,
    DEFAULT_THRESHOLD: DEFAULT_THRESHOLD,
    RGB_THRESHOLD: RGB_THRESHOLD,
    parseRequireIr: parseRequireIr,
    parseThreshold: parseThreshold,
    setupSteps: setupSteps,
    setupComplete: setupComplete,
    lastLine: lastLine,
    normalizeMac: normalizeMac,
    gatewayMacs: gatewayMacs,
    cleanNetworkName: cleanNetworkName,
    parseSsid: parseSsid,
    normalizeTrustedNetworks: normalizeTrustedNetworks,
    isTrusted: isTrusted,
    blockReason: blockReason
  }
}
