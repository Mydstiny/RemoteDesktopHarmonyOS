/**
 * Which brand a connected pad is, from its name and its USB or Bluetooth ids. The name comes first: many pads borrow
 * Microsoft's or Nintendo's ids in a compatibility mode but still say whose they are.
 */
export type MoonlightPadBrand = 'xbox' | 'playstation' | 'nintendo' | '8bitdo' | 'gamesir' | 'flydigi' | 'betop' |
  'machenike' | 'gulikit' | 'logitech' | 'razer' | 'steam' | 'other';

/** How the pad's buttons are printed. */
export type MoonlightPadLayout = 'xbox' | 'playstation' | 'nintendo';

export interface MoonlightPadIdentity {
  brand: MoonlightPadBrand;
  layout: MoonlightPadLayout;
  /** The model, as the maker writes it; empty when only the brand is known. */
  model: string;
  /** Another maker's pad under Microsoft's, Sony's or Nintendo's ids. */
  imitating: boolean;
}

interface BrandName {
  brand: MoonlightPadBrand;
  words: string[];
}

interface PadModel {
  vendor: number;
  products: number[];
  model: string;
}

const VENDOR_MICROSOFT: number = 0x045E;
const VENDOR_SONY: number = 0x054C;
const VENDOR_NINTENDO: number = 0x057E;

/** Lower case. The three console makers come last, as others put "for Switch" or "Xbox mode" in their names. */
const BRAND_NAMES: BrandName[] = [
  { brand: '8bitdo', words: ['8bitdo'] },
  { brand: 'gamesir', words: ['gamesir'] },
  { brand: 'flydigi', words: ['flydigi', 'feizhi'] },
  { brand: 'betop', words: ['betop', 'beitong'] },
  { brand: 'machenike', words: ['machenike'] },
  { brand: 'gulikit', words: ['gulikit'] },
  { brand: 'logitech', words: ['logitech'] },
  { brand: 'razer', words: ['razer'] },
  { brand: 'steam', words: ['steam controller', 'steam deck', 'valve'] },
  { brand: 'playstation', words: ['dualsense', 'dualshock', 'playstation'] },
  { brand: 'nintendo', words: ['nintendo', 'joy-con', 'pro controller'] },
  { brand: 'xbox', words: ['xbox', 'x-box', 'xinput'] }
];

const MODELS: PadModel[] = [
  { vendor: VENDOR_MICROSOFT, products: [0x0B12, 0x0B13], model: 'Xbox Series X|S' },
  { vendor: VENDOR_MICROSOFT, products: [0x0B00, 0x0B05, 0x0B22], model: 'Xbox Elite 2' },
  { vendor: VENDOR_MICROSOFT, products: [0x02E3], model: 'Xbox Elite' },
  { vendor: VENDOR_MICROSOFT, products: [0x02D1, 0x02DD, 0x02E0, 0x02EA, 0x02FD, 0x0B20], model: 'Xbox One' },
  { vendor: VENDOR_MICROSOFT, products: [0x028E, 0x028F, 0x0291, 0x0719], model: 'Xbox 360' },
  { vendor: VENDOR_SONY, products: [0x0CE6], model: 'DualSense' },
  { vendor: VENDOR_SONY, products: [0x0DF2], model: 'DualSense Edge' },
  { vendor: VENDOR_SONY, products: [0x05C4, 0x09CC, 0x0BA0], model: 'DualShock 4' },
  { vendor: VENDOR_SONY, products: [0x0268], model: 'DualShock 3' },
  { vendor: VENDOR_NINTENDO, products: [0x2009], model: 'Switch Pro' },
  { vendor: VENDOR_NINTENDO, products: [0x2006], model: 'Joy-Con (L)' },
  { vendor: VENDOR_NINTENDO, products: [0x2007], model: 'Joy-Con (R)' },
  { vendor: VENDOR_NINTENDO, products: [0x200E], model: 'Joy-Con' },
  { vendor: VENDOR_NINTENDO, products: [0x2069], model: 'Switch 2 Pro' }
];

function brandFromName(name: string): MoonlightPadBrand {
  const text: string = name.toLowerCase();
  for (const entry of BRAND_NAMES) {
    if (entry.words.some((word: string): boolean => text.includes(word))) { return entry.brand; }
  }
  return 'other';
}

function brandFromVendor(vendor: number): MoonlightPadBrand {
  if (vendor === VENDOR_MICROSOFT) { return 'xbox'; }
  if (vendor === VENDOR_SONY) { return 'playstation'; }
  if (vendor === VENDOR_NINTENDO) { return 'nintendo'; }
  if (vendor === 0x2DC8) { return '8bitdo'; }
  if (vendor === 0x3537) { return 'gamesir'; }
  if (vendor === 0x37D7) { return 'flydigi'; }
  if (vendor === 0x20BC) { return 'betop'; }
  if (vendor === 0x2345) { return 'machenike'; }
  if (vendor === 0x342D) { return 'gulikit'; }
  if (vendor === 0x046D) { return 'logitech'; }
  if (vendor === 0x1532) { return 'razer'; }
  if (vendor === 0x28DE) { return 'steam'; }
  return 'other';
}

export function identifyMoonlightPad(vendor: number, product: number, name: string): MoonlightPadIdentity {
  const named: MoonlightPadBrand = brandFromName(name);
  const owner: MoonlightPadBrand = brandFromVendor(vendor);
  const brand: MoonlightPadBrand = named !== 'other' ? named : owner;
  const console: boolean = owner === 'xbox' || owner === 'playstation' || owner === 'nintendo';
  const imitating: boolean = console && brand !== owner;
  // In a compatibility mode the ids say whose button layout the pad follows.
  const layoutOf: MoonlightPadBrand = console ? owner : brand;
  const layout: MoonlightPadLayout = layoutOf === 'playstation' ? 'playstation' :
    layoutOf === 'nintendo' ? 'nintendo' : 'xbox';
  let model: string = '';
  if (!imitating) {
    for (const entry of MODELS) {
      if (entry.vendor === vendor && entry.products.includes(product)) { model = entry.model; }
    }
  }
  return { brand: brand, layout: layout, model: model, imitating: imitating };
}

/** What is printed on one button. `bit` is Moonlight's button flag, which is a place on the pad and not a letter. */
export function moonlightPadButtonLabel(bit: number, layout: MoonlightPadLayout): string {
  const at: number = layout === 'playstation' ? 1 : layout === 'nintendo' ? 2 : 0;
  if (bit === 0x1000) { return ['A', '✕', 'B'][at]; }
  if (bit === 0x2000) { return ['B', '○', 'A'][at]; }
  if (bit === 0x4000) { return ['X', '□', 'Y'][at]; }
  if (bit === 0x8000) { return ['Y', '△', 'X'][at]; }
  if (bit === 0x0100) { return ['LB', 'L1', 'L'][at]; }
  if (bit === 0x0200) { return ['RB', 'R1', 'R'][at]; }
  if (bit === 0x0020) { return ['View', 'Create', '−'][at]; }
  if (bit === 0x0010) { return ['Menu', 'Options', '+'][at]; }
  if (bit === 0x0400) { return ['Xbox', 'PS', 'HOME'][at]; }
  return '';
}

export function moonlightPadTriggerLabel(left: boolean, layout: MoonlightPadLayout): string {
  if (layout === 'playstation') { return left ? 'L2' : 'R2'; }
  if (layout === 'nintendo') { return left ? 'ZL' : 'ZR'; }
  return left ? 'LT' : 'RT';
}

/** 0 follows the pad, 1 Xbox, 2 PlayStation, 3 Nintendo: the values the native side takes. */
export interface MoonlightPadSettings {
  type: number;
  swapFaceAB: boolean;
  swapFaceXY: boolean;
  stickDeadzone: number;
  triggerDeadzone: number;
  vibration: boolean;
  /** Share of the strength the host asks for. */
  vibrationStrength: number;
}

export function defaultMoonlightPadSettings(): MoonlightPadSettings {
  return { type: 0, swapFaceAB: false, swapFaceXY: false, stickDeadzone: 0, triggerDeadzone: 0,
    vibration: true, vibrationStrength: 1 };
}

function share(value: number | undefined, most: number, fallback: number): number {
  return typeof value === 'number' && Number.isFinite(value) && value >= 0 && value <= most ? value : fallback;
}

/** Saved settings; anything missing or out of range takes its default. */
export function parseMoonlightPadSettings(text: string): MoonlightPadSettings {
  const result: MoonlightPadSettings = defaultMoonlightPadSettings();
  if (text.length === 0) { return result; }
  try {
    const saved: Partial<MoonlightPadSettings> | null = JSON.parse(text) as Partial<MoonlightPadSettings> | null;
    if (saved === null || typeof saved !== 'object') { return result; }
    const type: number = share(saved.type, 3, 0);
    result.type = Number.isInteger(type) ? type : 0;
    result.swapFaceAB = saved.swapFaceAB === true;
    result.swapFaceXY = saved.swapFaceXY === true;
    result.stickDeadzone = share(saved.stickDeadzone, 0.5, 0);
    result.triggerDeadzone = share(saved.triggerDeadzone, 0.5, 0);
    result.vibration = saved.vibration !== false;
    result.vibrationStrength = share(saved.vibrationStrength, 1, 1);
  } catch (_error) {
    return defaultMoonlightPadSettings();
  }
  return result;
}

/** The strength (0-1) to vibrate at for what the host asked of each motor (0-65535). A phone has one motor for all. */
export function moonlightPadVibrationLevel(low: number, high: number, leftTrigger: number, rightTrigger: number,
  strength: number): number {
  // The heavy motor is felt most; the light one and the trigger motors are weaker on a real pad too.
  const asked: number = Math.max(low, high * 0.75, leftTrigger * 0.6, rightTrigger * 0.6) / 65535;
  const level: number = asked * strength;
  return Number.isFinite(level) && level >= 0.03 ? Math.min(1, level) : 0;
}
