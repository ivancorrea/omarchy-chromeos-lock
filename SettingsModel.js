// The plugin's options live on its entries in ~/.config/omarchy/shell.json:
// the "plugins" list entry, and the bar layout entry once its button is on
// the bar. The shell writes a setting to the bar entry when there is one, so
// that entry wins over the plugins list.

function isPlainObject(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value)
}

// Returns null when the file does not parse, so a half-written shell.json
// keeps the settings already in effect.
function readSettings(raw, pluginId) {
  var config
  try {
    config = JSON.parse(String(raw || ""))
  } catch (e) {
    return null
  }
  if (!isPlainObject(config)) return null

  var merged = {}
  var plugins = Array.isArray(config.plugins) ? config.plugins : []
  for (var i = 0; i < plugins.length; i++) {
    if (isPlainObject(plugins[i]) && plugins[i].id === pluginId) {
      for (var key in plugins[i]) merged[key] = plugins[i][key]
      break
    }
  }

  var layout = isPlainObject(config.bar) && isPlainObject(config.bar.layout) ? config.bar.layout : {}
  for (var section in layout) {
    var entries = Array.isArray(layout[section]) ? layout[section] : []
    for (var j = 0; j < entries.length; j++) {
      if (isPlainObject(entries[j]) && entries[j].id === pluginId) {
        for (var k in entries[j]) merged[k] = entries[j][k]
      }
    }
  }

  delete merged.id
  return merged
}

if (typeof module !== "undefined") {
  module.exports = { readSettings: readSettings }
}
