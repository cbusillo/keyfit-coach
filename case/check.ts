// Cosmos's own collision check of both halves of a design link: bun .scratch/check.ts <design link file>
import { mock } from 'bun:test'
mock.module('$app/environment', () => ({ browser: false, dev: false }))
const { readFileSync } = await import('fs')
const { decodeConfigIdk } = await import('$lib/worker/config.serialize')
const { fromCosmosConfig } = await import('$lib/worker/config.cosmos')
const { newGeometry, setBottomZ } = await import('$lib/worker/config')
const { checkConfig } = await import('$lib/worker/check')
const { intersections } = await import('$lib/worker/api')
const full: any = fromCosmosConfig(decodeConfigIdk(readFileSync(process.argv[2], 'utf8').trim().replace(/^.*cm:/, '')))
setBottomZ(full)
for (const side of ['right', 'left']) {
  const conf = full[side]; const geo = newGeometry(conf)
  const errs = [...checkConfig(conf, geo, true, side as any), ...(await intersections(conf, side as any))]
  const desc = (e: any) => `${e.type}${e.what ? '/' + e.what : ''}${e.i != null ? ' keys ' + e.i + (e.j != null ? '&' + e.j : '') : ''}`
  console.log(side, errs.length ? errs.map(desc).join('; ') : 'no problems')
  const lab = (i: number) => { const k = conf.keys[i]; return k ? `${k.cluster}:${k.keycap?.letter ?? k.type}` : i }
  for (const e of errs as any[]) if (e.i != null) console.log("   ", JSON.stringify(e, (k, v) => (k == "side" ? undefined : typeof v == "object" && v?.constructor?.name?.includes("Vector") ? [v.x, v.y, v.z].map((n: number) => +n.toFixed(1)) : v)).slice(0, 600), lab(e.i), e.j != null ? lab(e.j) : "")
}
