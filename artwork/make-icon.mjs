// Regenerate with "node artwork/make-icon.mjs" using Inkscape and ImageMagick 7.
import { readFileSync, writeFileSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const dir = dirname(fileURLToPath(import.meta.url))
const svg = readFileSync(join(dir, "AppIcon.svg"))
const raster = execFileSync("inkscape", [
  "--pipe", "--export-type=png", "--export-filename=-",
  "--export-width=2048", "--export-height=2048"
], { input: svg, maxBuffer: 32 << 20 })

// PNG payloads at native pixel sizes. Some have two logical sizes, e.g.
// a 32 px bitmap doubles as the Retina representation of the 16 pt icon.
const sizes = {
  icp4: 16, icp5: 32, icp6: 64, ic07: 128, ic08: 256, ic09: 512,
  ic10: 1024, ic11: 32, ic12: 64, ic13: 256, ic14: 512
}
const pngs = new Map()
function chunk(type, data) {
  const header = Buffer.alloc(8)
  header.write(type, 0, 4, 'ascii')
  header.writeUInt32BE(8 + data.length, 4)
  return Buffer.concat([header, data])
}
const entries = Object.entries(sizes).map(([type, size]) => {
  if (!pngs.has(size)) {
    const sharpen = size <= 64 ? ["-unsharp", "0x0.45+0.75+0.015"] : []
    const png = execFileSync("magick", [
      "png:-", "-filter", "Lanczos", "-resize", size + "x" + size,
      ...sharpen, "-strip", "PNG32:-"
    ], {input: raster, maxBuffer: 16 << 20})
    if (png.readUInt32BE(16) !== size || png.readUInt32BE(20) !== size) {
      throw new Error("Incorrect dimensions for " + type)
    }
    pngs.set(size, png)
  }
  return chunk(type, pngs.get(size))
})
writeFileSync(join(dir, "../Resources/AppIcon.icns"), chunk("icns", Buffer.concat(entries)))
