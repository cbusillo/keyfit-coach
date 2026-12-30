// The case, plate and board holder of both halves of a design link, as STL files. How to run it: README.md, "Making the case again".
import cuttleform from '$assets/cuttleform.json' with { type: 'json' }
import { newGeometry, setBottomZ } from '$lib/worker/config'
import { fromCosmosConfig } from '$lib/worker/config.cosmos'
import { partBottom } from '$lib/geometry/socketsParts'
import { boardHolder, clampMountPositions, clampMountRibs, cutWithConnector, keyHoles, makePlate, makerScrewInserts, makeWalls, webSolid } from '$lib/worker/model'
import { combine } from '$lib/worker/modeling/index'
import Trsf, { Vector } from '$lib/worker/modeling/transformation'
import { measureShapeVolumeProperties, type Solid } from 'replicad'
import { mkdirSync, readFileSync, writeFileSync } from 'fs'
import { deserialize } from '$lib/../routes/beta/lib/serialize'
import { setup } from '$lib/../model_gen/node-model'

const [link, out] = process.argv.slice(2)
mkdirSync(out, { recursive: true })
await setup()
const full = fromCosmosConfig(deserialize(readFileSync(link, 'utf8').trim(), cuttleform).options as any)
setBottomZ(full)
const summary: string[] = []
for (const side of ['right', 'left'] as const) {
  const conf = full[side]!
  const geo = newGeometry(conf)
  const flip = side == 'left'
  const ribs = clampMountRibs(conf, geo)
  const nut = clampMountPositions(conf, geo as any)
  let min = Infinity
  conf.keys.forEach((k, i) => { for (const box of partBottom(k)) for (const c of box) { const p = geo.keyHolesTrsfs[i].apply(new Vector(...c)); for (const [bu, bv] of nut) if (Math.hypot(p.dot(geo.worldX) - bu, p.dot(geo.worldY) - bv) < 13) min = Math.min(min, p.dot(geo.worldZ) - (geo.bottomZ + 7)) } })
  summary.push(side + ': plate ' + conf.plateThickness + ' mm, ' + geo.screwPositions.length + ' plate screws, nut boss clearance ' + min.toFixed(1) + ' mm, ribs ' + ribs.map(r => Math.round(Math.hypot(r.to[0] - r.from[0], r.to[1] - r.from[1])) + 'x' + r.height.toFixed(0)).join(', '))
  let walls = makeWalls(conf, geo.allWallCriticalPoints(), geo.worldZ, geo.bottomZ).toSolid(true, false)
  if (geo.connectorOrigin) walls = cutWithConnector(conf, walls, geo.connectorOrigin)
  const web = webSolid(conf, geo).toSolid(true, true)
  const flipper = new Trsf().scaleIsDangerous(-1, 1, 1)
  const holes = await keyHoles(conf, geo.keyHolesTrsfs.map(t => flip ? t.multiply(flipper) : t))
  // Build the plate before the case's screw inserts: making the inserts first drops 7 of the plate's 8 screw holes.
  const plate = await makePlate(conf, geo, true, true).top()
  const inserts = geo.screwPositions.length ? makerScrewInserts(conf, geo, ['base']) : undefined
  const holder = boardHolder(conf, geo)
  const noRibs = await makePlate({ ...conf, clampMount: undefined }, geo, true, true).top()
  const bb = (s: Solid) => { const b = s.boundingBox.bounds; return [0, 1].map(i => Math.round(b[1][i] - b[0][i])).join(' x ') }
  summary.push(side + ': plate outline ' + bb(noRibs) + ' without ribs vs ' + bb(plate) + ' with; plate/holder overlap ' + measureShapeVolumeProperties(plate.intersect(holder)).volume.toFixed(1) + ' mm3')
  const down = new Trsf().translate(0, 0, -geo.floorZ)
  const finish = (s: Solid) => { let m = down.transform(s); if (flip) m = m.mirror('YZ', [0, 0, 0]) as Solid; return m }
  const write = async (name: string, s: Solid) => {
    const f = finish(s)
    writeFileSync(out + '/' + side + '-' + name + '.stl', Buffer.from(await f.blobSTL({ tolerance: 1e-2, angularTolerance: 1 }).arrayBuffer()))
    const b = f.boundingBox.bounds
    summary.push(side + '-' + name + ': ' + Math.round(measureShapeVolumeProperties(f).volume / 1000) + ' cm3, ' + [0, 1, 2].map(i => Math.round(b[1][i] - b[0][i])).join(' x ') + ' mm')
  }
  await write('case', combine([walls, web, holes as Solid, inserts as Solid].filter(Boolean)) as unknown as Solid)
  await write('plate', plate)
  await write('lemon-holder', holder)
}
writeFileSync(out + '/summary.txt', summary.join('\n') + '\n')
console.log(summary.join('\n'))
