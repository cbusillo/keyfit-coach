// Fresh design from the hand scan: stock Fit to Hand staggers, 6 columns of 4, no arc,
// Orbyl thumbs with a Split-Ball, then the fork's Thumb Fit (ball raise rule + level buttons).
// Usage: bun .scratch/design.ts <hands.json> <base design link file> <new design link file>
// GAP is how far the thumb keys sit from the ball in mm: 2 on the right half, 6 on the left. How to run it: README.md, "Making the case again".
import { mock } from 'bun:test'
mock.module('$app/environment', () => ({ browser: false, dev: false }))
const { readFileSync, writeFileSync } = await import('fs')
const { Matrix4, Euler, Vector3, Quaternion } = await import('three')
const { decodeConfigIdk, encodeCosmosConfig, serializeCosmosConfig } = await import('$lib/worker/config.serialize')
const { fromCosmosConfig, nthKey, cosmosKeyPosition } = await import('$lib/worker/config.cosmos')
const { encodeTuple, tupleToXYZ } = await import('$lib/worker/config')
const { encodeVariant } = await import('$lib/geometry/socketsParts')
const { SolvedHand } = await import('$lib/hand')
const { DEFAULT_THUMB_REST } = await import('$lib/thumbfit')
const { refine } = await import('$lib/../routes/beta/lib/handoptim')
const { pos, findKeyByAttr } = await import('$lib/../routes/beta/lib/viewers/viewer3dHelpers')
const H = await import('$lib/../routes/beta/lib/viewers/thumbFitHelpers')

const [handsFile, baseFile, outFile] = process.argv.slice(2)
// Thumb buttons: one toward the index (Space), three in an even arc on the outer side; none on the palm side, where
// the thumb map shows the thumb has to tuck back. Checked collision-free with Cosmos's check on both halves.
// Thumb keys 2 mm from the ball's widest point (28 mm from its axis): measured against Skree's real cup model,
// switches still clear it by 3.9 mm and pressed keycaps the ball by 5.8 mm.
const ARRANGE = { ...H.DEFAULT_ARRANGE, gap: Number(process.env.GAP ?? 2), directions: (process.env.DIRS ?? '10,110,160,210,260,310').split(',').map(Number) }
const CUP_TILT = (Number(process.env.CUP_TILT ?? 0) * Math.PI) / 180
const BALL_FROM = process.env.BALL_FROM ?? baseFile
const hands = JSON.parse(readFileSync(handsFile, 'utf8'))
for (const side of ['left', 'right']) for (const js of Object.values(hands[side]) as any[]) for (const j of js) if (hands.version >= 2) j.length /= 1000
const proto: any = decodeConfigIdk(readFileSync(baseFile, 'utf8').trim().replace(/^.*cm:/, ''))

// Pumpkin sockets without the hotswap holes or the pegs under the case: they print badly and the switch pins hold the PCB.
proto.partType = { ...proto.partType, type: 'mx-pumpkin', variant: encodeVariant('mx-pumpkin', { led: 'North LED', guides: process.env.GUIDES ?? 'No Guides' }) }

// 1. Fingers: 4 rows per column, plus an outer pinky column; columns parallel.
proto.curvature.arc = Number(process.env.ARC ?? 0)
// Column spacing: 20.0 mm puts home-row cap tops about 19 mm apart (like a standard keyboard and the scan's knuckle span);
// 21.5 (Cosmos's default) held the pinky spread. Tighter spacing only adds collisions at the pinky number key.
proto.curvature.horizontalSpacing = Number(process.env.SPACING ?? 20)
// Room under every part, so the trackball sensor board and its flat cable clear the bottom plate.
// Clamp nut: off the plate centroid, which sat against the inner wall and a left plate screw.
proto.clampMount = { offsetX: Number(process.env.NUT_DX ?? -5), offsetY: Number(process.env.NUT_DY ?? 7) }
proto.verticalClearance = Number(process.env.CLEARANCE ?? 8)
if (process.env.WEB) proto.webMinThicknessFactor = Number(process.env.WEB)
// Pumpkin sockets are 6.1 mm deep: the web from the ring column's number key cuts the pinky number key's socket
// unless that one key moves out a little (2.4 mm at 20 mm spacing, with the outer column moved out the same, found by Cosmos's collision check).
const OUTER_TOP_NUDGE = Number(process.env.OUTER_TOP_NUDGE ?? 0.12)
const TOP_KEY_NUDGE: Record<string, number> = { right: 0.12, left: 0.12 }
const COLUMN_SHIFT = Number(process.env.COLUMN_SHIFT ?? -0.5)
const PINKY_GAP = Number(process.env.PINKY_GAP ?? 0)
const OUTER_STEP = Number(process.env.OUTER_STEP ?? 1)
const OUTER_BACK = Number(process.env.OUTER_BACK ?? 3)
const OUTER: Record<string, string[]> = { right: ['-', '[', "'", ']'], left: ['=', 'tab', 'esc', '`'] }
for (const c of proto.clusters.filter((c: any) => c.name == 'fingers')) {
  for (const col of c.clusters) col.keys = col.keys.filter((k: any) => k.row >= -2 && k.row <= 1)
  const pinky = c.clusters.find((col: any) => col.keys.some((k: any) => k.profile.home == 'pinky'))
  const ring = c.clusters.find((col: any) => col.keys.some((k: any) => k.profile.home == 'ring'))
  // Pumpkin sockets are deeper than the October print's Plum sockets: the web from the ring column's top key
  // cuts the pinky's top socket unless the pinky column moves a little further out.
  pinky.column += PINKY_GAP * Math.sign(pinky.column - ring.column)
  const outer = structuredClone(pinky)
  outer.column = pinky.column + OUTER_STEP * Math.sign(pinky.column - ring.column)
  outer.keys.forEach((k: any, i: number) => { k.profile = { ...k.profile, letter: OUTER[c.side][i], home: null } })
  if (!process.env.NO_OUTER) c.clusters.push(outer)
  // October's columns sat on whole numbers (-3 to 2), which centers the bowl on the ring column.
  // Left column numbers run the other way, so the same move is the opposite sign there.
  for (const col of c.clusters) col.column += COLUMN_SHIFT * (c.side == 'left' ? -1 : 1)
  if (process.env.DROP_PINKY_TOP) pinky.keys = pinky.keys.filter((k: any) => k.row != -2)
  // The outer column's number key moves out with the pinky's, so they don't collide; the rest of the outer column stays put.
  const outerTop = outer.keys.find((k: any) => k.row == -2)
  if (outerTop) outerTop.column = outer.column + OUTER_TOP_NUDGE * Math.sign(pinky.column - ring.column)
  if (TOP_KEY_NUDGE[c.side]) {
    const top = pinky.keys.find((k: any) => k.row == -2)
    top.column = pinky.column + TOP_KEY_NUDGE[c.side] * Math.sign(pinky.column - ring.column)
  }
}

// 2. Stock Fit to Hand: column staggers from finger lengths (same math as HandFitView.svelte).
function relativeStagger(js: any[]) {
  let x = 0, y = 0, a = 0
  ;[5, 4, 9].forEach((ang, i) => { a += ang; x += js[i + 1].length * 1000 * Math.cos(a * Math.PI / 180); y -= js[i + 1].length * 1000 * Math.sin(a * Math.PI / 180) })
  return [x, y]
}
for (const c of proto.clusters.filter((c: any) => c.name == 'fingers')) {
  const j = hands[c.side]
  const [ix, iy] = relativeStagger(j.indexFinger)
  const home: Record<string, string> = { index: 'indexFinger', middle: 'middleFinger', ring: 'ringFinger', pinky: 'pinky' }
  for (const col of c.clusters) {
    const h = col.keys.find((k: any) => k.profile.home)?.profile.home
    const finger = h ? home[h] : col === c.clusters[c.clusters.length - 1] ? 'pinky' : 'indexFinger'
    const [x, y] = relativeStagger(j[finger])
    const flip = c.side == 'left'
    // The outer column sits 3 mm nearer the wrist than the pinky's, as on the October print; level with it, its top socket meets the wall.
    const back = col === c.clusters[c.clusters.length - 1] ? OUTER_BACK : 0
    col.position = encodeTuple([0, Math.round((x - ix - back) * 10), Math.round((y - iy) * 10)].map((v, i) => (i == 0 && flip ? -v : v)))
  }
}

// 3. Thumbs: keep the printed design's right thumb cluster (the photographed one: Split-Ball plus four
// buttons in the directions the owner's thumb already used); the left becomes its mirror.
proto.clusters = proto.clusters.filter((c: any) => !(c.name == 'thumbs' && c.side == 'left'))
// Test version: extra thumb buttons, copies of an existing one, so a typing test can pick the best spots.
const THUMB_KEYS = Number(process.env.THUMB_KEYS ?? 6)
{
  const rt = proto.clusters.find((c: any) => c.name == 'thumbs' && c.side == 'right')
  const plain = rt.clusters.find((col: any) => !col.partType?.type?.startsWith('trackball'))
  const count = () => rt.clusters.filter((col: any) => !col.partType?.type?.startsWith('trackball')).reduce((n: number, col: any) => n + col.keys.length, 0)
  while (count() < THUMB_KEYS) rt.clusters.push(structuredClone(plain))
}
H.separateLeftThumbs(proto)

// 4. Thumb Fit per half: place the hand on the home row, move the ball under the thumb (never below the finger keys), arrange buttons.
function handFor(side: 'left' | 'right') {
  const conf = (fromCosmosConfig(proto, true) as any)[side]
  const tg: any = {}
  for (const [finger, homeName] of [['indexFinger', 'index'], ['middleFinger', 'middle'], ['ringFinger', 'ring'], ['pinky', 'pinky']]) tg[finger] = pos(conf, findKeyByAttr(conf, false, 'home', homeName), side, false)
  const [x, y, z] = tupleToXYZ(proto.wristRestPosition)
  const seed = new Matrix4().makeRotationFromEuler(new Euler(0, -Math.PI / 2, 0)).setPosition(side == 'left' ? -x : x, y, z)
  const { m } = refine(seed, hands[side], tg)
  return { conf, hand: new SolvedHand(hands[side], m) }
}
H.separateLeftThumbs(proto)
// The ball goes where it sits on the printed case, which the person's photos show under the resting thumb,
// measured from that half's index home key so the new finger layout carries it along.
const printed: any = fromCosmosConfig(decodeConfigIdk(readFileSync(BALL_FROM, 'utf8').trim().replace(/^.*cm:/, '')), true)
const indexHome = (c: any, side: string) => {
  const k = c.keys.find((k: any) => k.keycap?.home == 'index')
  const p = pos(c, k, side as any, false)!
  return p
}
// Only the right ball is validated (the photos); the left mirrors it, measured from each half's index home key.
const rightPrinted = H.thumbGeometry(printed.right, 'right', false)!.current.clone().sub(indexHome(printed.right, 'right'))
for (const side of ['right', 'left'] as const) {
  let { conf, hand } = handFor(side)
  const fit = H.fitThumb(hand, conf, side, false, DEFAULT_THUMB_REST)!
  const offset = rightPrinted.clone()
  if (side == 'left') offset.x = -offset.x
  fit.target.copy(indexHome(conf, side)).add(offset)
  const index = H.trackballIndex(proto, side)!
  H.setPose(proto, index, 'cluster', H.shiftedClusterMatrix(proto, index, H.configDelta(fit)))
  // Level the Split-Ball cup (it inherited an 18° tilt): turn the ball key about its own centre until its axis is
  // CUP_TILT from vertical, so the housing and sensor sit straight below the ball instead of reaching out and down.
  {
    const { key, column, cluster } = nthKey(proto, index)
    const m = cosmosKeyPosition(key, column, cluster, proto).evaluate({ flat: false }).Matrix4()
    const c = new Vector3().setFromMatrixPosition(m)
    const axis = new Vector3(0, 0, 1).applyMatrix4(new Matrix4().extractRotation(m)).normalize()
    const lean = new Vector3(axis.x, axis.y, 0)
    const want = lean.lengthSq() > 1e-9 ? lean.normalize().multiplyScalar(Math.sin(CUP_TILT)).setZ(Math.cos(CUP_TILT)) : new Vector3(0, 0, 1)
    const q = new Quaternion().setFromUnitVectors(axis, want)
    const turn = new Matrix4().makeTranslation(c.x, c.y, c.z).multiply(new Matrix4().makeRotationFromQuaternion(q)).multiply(new Matrix4().makeTranslation(-c.x, -c.y, -c.z))
    H.setPose(proto, index, 'key', turn.multiply(m))
  }
  ;({ conf, hand } = handFor(side))
  const fit2 = H.fitThumb(hand, conf, side, false, DEFAULT_THUMB_REST)!
  for (const { index: i, matrix } of H.arrangeThumbKeys(proto, side, fit2, ARRANGE)) H.setPose(proto, i, 'key', matrix)
  console.log(side, `ball placed; model's thumb rest is ${fit2.current.distanceTo(fit2.target).toFixed(1)} mm from it`)
}
const hash = 'cm:' + serializeCosmosConfig(encodeCosmosConfig(proto))
writeFileSync(outFile, hash + '\n')
console.log('wrote', outFile, hash.length, 'chars')
