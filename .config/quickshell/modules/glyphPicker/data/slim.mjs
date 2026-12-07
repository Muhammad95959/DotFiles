#!/usr/bin/env node
// Rewrites the picker datasets into the compact row form the picker reads:
//   [char, name, category]
// `detail` is a byte-identical copy of `name`, and `category` already equals
// `block`/`prefix`, so nothing is lost. Safe to re-run (arrays pass through).
import { readFileSync, writeFileSync } from "node:fs"
import { dirname, join } from "node:path"
import { fileURLToPath } from "node:url"

const dir = dirname(fileURLToPath(import.meta.url))

for (const file of ["emojis.json", "nerdfonts.json", "unicode.json"]) {
  const path = join(dir, file)
  const rows = JSON.parse(readFileSync(path, "utf8"))
  const slim = rows.map(r => (Array.isArray(r) ? r : [r.char, r.name, r.category]))
  const out = JSON.stringify(slim)
  writeFileSync(path, out)
  console.log(`${file}: ${rows.length} rows -> ${(out.length / 1048576).toFixed(2)} MB`)
}
