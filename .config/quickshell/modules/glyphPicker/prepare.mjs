// Worker-thread half of the glyph picker: turns one dataset into ready-to-use
// rows. Adds [3] the lowercase search haystack and [4] the display name with the
// data files' <small> keyword tags stripped.
WorkerScript.onMessage = function (msg) {
  try {
    const rows = JSON.parse(msg.text)
    for (let i = 0; i < rows.length; i++) {
      const e = rows[i]
      const name = e[1]
      e[3] = (e[0] + " " + name + " " + (e[2] || "")).toLowerCase()
      e[4] = name.indexOf("<") >= 0 ? name.replace(/<[^>]*>/g, "") : name
    }
    WorkerScript.sendMessage({ kind: msg.kind, rows: rows })
  } catch (e) {
    WorkerScript.sendMessage({ kind: msg.kind, error: true })
  }
}
