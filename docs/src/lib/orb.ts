// The recording indicator's colors and ring, mirroring RecordingPalette and WaveformRing in the app.

export type Palette = { hue: number; shift: number };
export type OrbColors = { a: string; b: string; ring: string; accent: string; inkA: string; inkB: string };

const avoided = { from: 48, to: 128 };
const paper = [0xfa, 0xf8, 0xf2];

export const wrap = (hue: number) => ((hue % 360) + 360) % 360;

function rgb(hue: number, saturation: number, brightness: number): number[] {
  const h = wrap(hue) / 60;
  const chroma = brightness * saturation;
  const x = chroma * (1 - Math.abs((h % 2) - 1));
  const [r, g, b] = [[chroma, x, 0], [x, chroma, 0], [0, chroma, x], [0, x, chroma], [x, 0, chroma], [chroma, 0, x]][Math.floor(h) % 6];
  return [r, g, b].map((value) => Math.round((value + brightness - chroma) * 255));
}

const hex = (color: number[]) => "#" + color.map((value) => value.toString(16).padStart(2, "0")).join("");

function luminance(color: number[]): number {
  const [r, g, b] = color.map((value) => {
    const channel = value / 255;
    return channel <= 0.03928 ? channel / 12.92 : ((channel + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

/** The hue darkened until it reads on the page's paper at the given contrast ratio. */
function readable(hue: number, contrast: number): string {
  let brightness = 0.7;
  let color = rgb(hue, 0.86, brightness);
  while (brightness > 0.2 && (luminance(paper) + 0.05) / (luminance(color) + 0.05) < contrast) {
    brightness -= 0.02;
    color = rgb(hue, 0.86, brightness);
  }
  return hex(color);
}

export function colors({ hue, shift }: Palette): OrbColors {
  return {
    a: hex(rgb(hue, 0.6, 1)),
    b: hex(rgb(hue + shift, 0.88, 0.92)),
    ring: hex(rgb(hue + shift / 2, 0.62, 0.97)),
    accent: readable(hue + shift / 2, 4.7),
    inkA: readable(hue, 3.4),
    inkB: readable(hue + shift, 3.4)
  };
}

const distance = (a: number, b: number) => {
  const gap = Math.abs(wrap(a) - wrap(b));
  return Math.min(gap, 360 - gap);
};

function pick(): Palette {
  const hue = wrap(avoided.to + Math.random() * (360 - (avoided.to - avoided.from)));
  const size = 45 + Math.random() * 25;
  const shift = Math.random() < 0.5 ? size : -size;
  const end = wrap(hue + shift);
  return { hue, shift: end >= avoided.from && end <= avoided.to ? -shift : shift };
}

/** A random palette whose hue is clearly different from the previous one. */
export function randomPalette(previous?: Palette): Palette {
  let palette = pick();
  for (let tries = 0; tries < 16 && previous && distance(palette.hue, previous.hue) < 50; tries++) palette = pick();
  return palette;
}

/** One value from 0 to 1 for each bar, clockwise from the top; the bands run once around the circle. */
export function ringLevels(bands: number[], bars: number): number[] {
  return Array.from({ length: bars }, (_, bar) => {
    const position = (bar / bars) * bands.length;
    const lower = Math.floor(position) % bands.length;
    const blend = position - Math.floor(position);
    const level = bands[lower] * (1 - blend) + bands[(lower + 1) % bands.length] * blend;
    return Math.min(1, Math.max(0, level));
  });
}

/** Speech-like frequency bands: two moving peaks, scaled by how loud the voice is. */
export function voiceBands(seconds: number, loudness: number, count = 16): number[] {
  const first = 4.5 + 3.5 * Math.sin(seconds * 2.1) + 1.5 * Math.sin(seconds * 5.3);
  const second = 11.5 + 2.5 * Math.sin(seconds * 3.7 + 1);
  return Array.from({ length: count }, (_, band) => {
    const near = (peak: number) => Math.exp(-(((band - peak) / 1.7) ** 2));
    const share = Math.max(near(first), 0.7 * near(second));
    return loudness * (0.22 + 0.78 * share ** 1.3);
  });
}
