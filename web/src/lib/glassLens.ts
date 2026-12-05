// The lens at the edge of Liquid Glass: near its rim, a thick convex surface bends what is behind it, so the rim shows
// the backdrop from just outside the shape, squeezed inwards, while the middle stays true. This draws that bend as an
// SVG displacement map for one rounded rectangle, at the size it is shown, so a capsule's curve never stretches.
//
// Only Chromium can use an SVG filter as a backdrop filter. Everywhere else the glass keeps its blur and its highlights
// (glass.css), which is the same material without the bend.

/** How far the rim reaches into the shape, and how far it pulls the backdrop in, in CSS pixels. */
export interface LensShape {
  width: number
  height: number
  radius: number
  bezel: number
  depth: number
}

/** The default lens for a shape: a bezel about half the corner, never more than 18 px, bending up to 70% of it. */
export function lensFor(width: number, height: number, radius: number): LensShape {
  const r = Math.min(radius, width / 2, height / 2)
  const bezel = Math.max(4, Math.min(18, r * 0.62))
  return { width, height, radius: r, bezel, depth: bezel * 0.7 }
}

/** How strongly a point `inside` pixels in from the rim is bent, 1 at the rim and 0 past the bezel. The surface is a
 *  squircle in section, so it is flat across most of its width and turns over quickly at the edge. */
export function bend(inside: number, bezel: number): number {
  if (inside >= bezel) return 0
  const x = Math.max(0, inside) / bezel
  // The slope of y = (1 - (1 - x)^4)^(1/4), normalised so the rim is 1: steep at the edge, level in the middle.
  const slope = (1 - x) ** 3 / Math.max(1e-6, (1 - (1 - x) ** 4) ** 0.75)
  return Math.min(1, slope / 1.5)
}

/** The distance in from the edge of a centred rounded rectangle, and the outward direction there. */
export function edge(px: number, py: number, w: number, h: number, r: number): { inside: number; nx: number; ny: number } {
  const dx = px - w / 2
  const dy = py - h / 2
  const qx = Math.abs(dx) - (w / 2 - r)
  const qy = Math.abs(dy) - (h / 2 - r)
  const sx = dx < 0 ? -1 : 1
  const sy = dy < 0 ? -1 : 1
  if (qx > 0 && qy > 0) {
    const len = Math.hypot(qx, qy) || 1
    return { inside: r - len, nx: (qx / len) * sx, ny: (qy / len) * sy }
  }
  if (qx > qy) return { inside: r - qx, nx: sx, ny: 0 }
  return { inside: r - qy, nx: 0, ny: sy }
}

/** The displacement map as RGBA bytes: red moves sampling across, green down, 128 is no move, and 0 or 255 move by
 *  `depth` pixels. A point near the rim samples from further out, which reads as the surface bending light in. */
export function lensPixels(shape: LensShape, scale = 1): { data: Uint8ClampedArray<ArrayBuffer>; width: number; height: number } {
  const width = Math.max(1, Math.round(shape.width * scale))
  const height = Math.max(1, Math.round(shape.height * scale))
  const data = new Uint8ClampedArray(new ArrayBuffer(width * height * 4))
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      const { inside, nx, ny } = edge((x + 0.5) / scale, (y + 0.5) / scale, shape.width, shape.height, shape.radius)
      const amount = inside < 0 ? 0 : bend(inside, shape.bezel)
      const i = (y * width + x) * 4
      data[i] = 128 + Math.round(nx * amount * 127)
      data[i + 1] = 128 + Math.round(ny * amount * 127)
      data[i + 2] = 128
      data[i + 3] = 255
    }
  }
  return { data, width, height }
}

const maps = new Map<string, string>()

/** The map as a PNG data URL, drawn once per size. */
export function lensMap(shape: LensShape): string | undefined {
  const key = `${shape.width}x${shape.height}r${shape.radius}`
  const known = maps.get(key)
  if (known) return known
  const canvas = document.createElement('canvas')
  const { data, width, height } = lensPixels(shape)
  canvas.width = width
  canvas.height = height
  const context = canvas.getContext('2d')
  if (!context) return undefined
  context.putImageData(new ImageData(data, width, height), 0, 0)
  const url = canvas.toDataURL('image/png')
  maps.set(key, url)
  return url
}

/** Whether this browser bends the backdrop through an SVG filter. Safari parses `url()` in backdrop-filter but draws
 *  nothing, so WebKit is left out by name. */
export function lensSupported(): boolean {
  if (typeof CSS === 'undefined' || !CSS.supports('backdrop-filter', 'url(#a)')) return false
  if (CSS.supports('-webkit-touch-callout', 'none')) return false
  return !/AppleWebKit(?!.*Chrome)/.test(navigator.userAgent)
}
