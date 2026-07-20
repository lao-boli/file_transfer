type RgbColor = readonly [number, number, number];

const colorVariants = {
  50: (color: RgbColor) => tint(color, .95),
  100: (color: RgbColor) => tint(color, .9),
  200: (color: RgbColor) => tint(color, .75),
  300: (color: RgbColor) => tint(color, .6),
  400: (color: RgbColor) => tint(color, .3),
  500: (color: RgbColor) => color,
  600: (color: RgbColor) => shade(color, .9),
  700: (color: RgbColor) => shade(color, .6),
  800: (color: RgbColor) => shade(color, .45),
  900: (color: RgbColor) => shade(color, .3),
  950: (color: RgbColor) => shade(color, .2),
} as const;

export function generateColorPalette(hex: string) {
  const color = parseHexColor(hex);
  return Object.fromEntries(
    Object.entries(colorVariants).map(([step, transform]) => [
      Number(step),
      transform(color),
    ]),
  ) as Record<number, RgbColor>;
}

export function applyThemePalette(seed: string) {
  const root = document.documentElement;
  const palette = generateColorPalette(seed);
  for (const [step, color] of Object.entries(palette)) {
    root.style.setProperty(`--primary-${step}`, toHslCssVariable(color));
  }
  root.style.setProperty('--primary', toHslCssVariable(palette[500]));
}

function parseHexColor(value: string): RgbColor {
  const match = /^#?([\da-f]{2})([\da-f]{2})([\da-f]{2})$/i.exec(value);
  if (!match) throw new Error('Invalid color format');
  return [
    Number.parseInt(match[1], 16),
    Number.parseInt(match[2], 16),
    Number.parseInt(match[3], 16),
  ];
}

function tint(color: RgbColor, intensity: number): RgbColor {
  return color.map((component) =>
    Math.round(component + (255 - component) * intensity),
  ) as unknown as RgbColor;
}

function shade(color: RgbColor, intensity: number): RgbColor {
  return color.map((component) =>
    Math.round(component * intensity),
  ) as unknown as RgbColor;
}

function toHslCssVariable([red, green, blue]: RgbColor) {
  const r = red / 255;
  const g = green / 255;
  const b = blue / 255;
  const maximum = Math.max(r, g, b);
  const minimum = Math.min(r, g, b);
  const delta = maximum - minimum;
  const lightness = (maximum + minimum) / 2;
  let hue = 0;
  let saturation = 0;
  if (delta !== 0) {
    saturation = delta / (1 - Math.abs(2 * lightness - 1));
    if (maximum === r) hue = 60 * (((g - b) / delta) % 6);
    if (maximum === g) hue = 60 * ((b - r) / delta + 2);
    if (maximum === b) hue = 60 * ((r - g) / delta + 4);
    if (hue < 0) hue += 360;
  }
  return `${Math.round(hue)} ${Math.round(saturation * 100)}% ${Math.round(lightness * 100)}%`;
}
