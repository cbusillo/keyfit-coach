// Writes one half's key outlines (mm, seen from above, y toward the number row) from a Cosmos design link.
// Run from a Cosmos-Keyboards checkout (it resolves $lib there):
//   cp layout/export-keys.ts <cosmos>/.scratch/ && cd <cosmos> && SIDE=left bun .scratch/export-keys.ts <design-hash.txt> <keys-left.json>
import { mock } from 'bun:test'
mock.module('$app/environment', () => ({ browser: false, dev: false }))
const { readFileSync, writeFileSync } = await import('fs')
const { decodeConfigIdk } = await import('$lib/worker/config.serialize')
const { fromCosmosConfig } = await import('$lib/worker/config.cosmos')
const { keyPositionTop, keyPosition } = await import('$lib/worker/modeling/transformation-ext')
const [hashFile, outFile] = process.argv.slice(2)
const side = process.env.SIDE ?? 'right'
const design: any = (fromCosmosConfig(decodeConfigIdk(readFileSync(hashFile, 'utf8').trim().replace(/^.*cm:/, '')), true) as any)[side]
const mirror = (p: number[]) => (side == 'left' ? [-p[0], p[1], p[2]] : p)
const round = (p: number[]) => p.map(v => Math.round(v * 100) / 100)
const keys = design.keys.map((k: any) => {
  const top = keyPositionTop(design, k, false)
  const isBall = k.type.startsWith('trackball')
  return {
    cluster: k.cluster,
    designRow: k.keycap?.row ?? null,
    letter: k.keycap?.letter ?? '',
    home: k.keycap?.home ?? '',
    ball: isBall,
    center: round(mirror(isBall ? keyPosition(design, k, false).xyz() : top.xyz())),
    corners: [[-9, -9], [9, -9], [9, 9], [-9, 9]].map(([x, y]) => round(mirror(top.pretranslated(x, y, 0).xyz()))),
  }
})
writeFileSync(outFile, JSON.stringify({ side, keys }, null, 1) + '\n')
