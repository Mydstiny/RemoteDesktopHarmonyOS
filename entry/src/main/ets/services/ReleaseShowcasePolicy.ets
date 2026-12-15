import { ReleaseNotePage } from './ReleaseNotesRegistry';

/** One chip under the release hero: a tag and how many changes carry it. */
export interface ReleaseTagCount {
  tag: string;
  count: number;
}

function isFixTag(tag: string): boolean {
  const norm: string = tag.trim().toLowerCase();
  return norm === '修复' || norm === 'fix' || norm === 'fixes' || norm === 'bug fix' || norm === 'bug fixes';
}

/** Gradient of a change's icon tile (#RRGGBB pair), by its tag; the accent for an untagged change. */
export function releaseTagHues(tag: string, accent: string): string[] {
  const norm: string = tag.trim().toLowerCase();
  if (norm === '新功能' || norm === 'new' || norm === 'feature') { return ['#3A7BFF', '#7B5CFF']; }
  if (norm === '改进' || norm === 'improved' || norm === 'improvement') { return ['#1FB89A', '#2D8CFF']; }
  if (isFixTag(tag)) { return ['#FF9F0A', '#FF6B3D']; }
  if (norm === '即将推出' || norm === 'coming soon' || norm === 'upcoming') { return ['#9B5DE5', '#5B8CFF']; }
  if (norm === 'beta') { return ['#5AC8FA', '#3A7BFF']; }
  if (norm === '说明' || norm === 'note' || norm === 'notes') { return ['#8E8E93', '#636366']; }
  const hue: string = /^#[0-9A-Fa-f]{6}$/.test(accent) ? accent : '#007DFF';
  return [hue, hue];
}

/** The hero's chips: each tag once, in the order the changes first use it. */
export function releaseTagSummary(items: ReleaseNotePage[]): ReleaseTagCount[] {
  const result: ReleaseTagCount[] = [];
  for (const item of items) {
    const tag: string = (item.tag ?? '').trim();
    if (tag.length === 0) { continue; }
    const found: ReleaseTagCount | undefined = result.find((entry: ReleaseTagCount): boolean => entry.tag === tag);
    if (found !== undefined) { found.count++; } else { result.push({ tag: tag, count: 1 }); }
  }
  return result;
}

/** Whether a change has details to open. */
export function releaseNoteExpandable(item: ReleaseNotePage): boolean {
  return (item.points ?? []).length > 0;
}

/**
 * Cards in rows: two a row on wide windows, one on narrow ones. The opened change takes a row of its own across the
 * whole width; the cards around it keep their order.
 */
export function releaseShowcaseRows(items: ReleaseNotePage[], wide: boolean, expandedId: string): ReleaseNotePage[][] {
  const size: number = wide ? 2 : 1;
  const result: ReleaseNotePage[][] = [];
  let line: ReleaseNotePage[] = [];
  for (const item of items) {
    if (expandedId.length > 0 && item.id === expandedId) {
      if (line.length > 0) { result.push(line); line = []; }
      result.push([item]);
      continue;
    }
    line.push(item);
    if (line.length >= size) { result.push(line); line = []; }
  }
  if (line.length > 0) { result.push(line); }
  return result;
}

/** The release's headlines: changes with a rendered picture, in their listed order. */
export function releaseSpotlights(items: ReleaseNotePage[]): ReleaseNotePage[] {
  return items.filter((item: ReleaseNotePage): boolean => item.image !== undefined);
}

/** Everything else except the fixes, in their listed order. */
export function releaseOtherChanges(items: ReleaseNotePage[]): ReleaseNotePage[] {
  return items.filter((item: ReleaseNotePage): boolean => item.image === undefined && !isFixTag(item.tag ?? ''));
}

/** The fixes, shown last in a group of their own. */
export function releaseFixes(items: ReleaseNotePage[]): ReleaseNotePage[] {
  return items.filter((item: ReleaseNotePage): boolean => item.image === undefined && isFixTag(item.tag ?? ''));
}

/** The spotlight to show after a step of `delta` from `index` among `count`, wrapping round. */
export function releaseSpotlightStep(index: number, delta: number, count: number): number {
  if (count <= 0) { return 0; }
  return ((index + delta) % count + count) % count;
}
