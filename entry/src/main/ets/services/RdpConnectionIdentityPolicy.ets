/** RDP client identity is independent from the transport peer and TLS/NLA server identity. */
export function normalizeRdpClientHostname(value: string): string | null {
  if (value === '') { return ''; }
  if (value.length > 253 || !/^[A-Za-z0-9.-]+$/.test(value)) {
    return null;
  }
  const labels: string[] = value.split('.');
  for (let index = 0; index < labels.length; index++) {
    const label: string = labels[index];
    if (label.length < 1 || label.length > 63 || label.startsWith('-') || label.endsWith('-')) {
      return null;
    }
  }
  return value;
}

/**
 * The client name Windows shows for this device ("<share> 在 <name>") when the host sets none.
 * Without it FreeRDP sends the process hostname, which is "localhost" on HarmonyOS. Windows keeps at
 * most 15 characters of a client name, and only letters, digits and inner hyphens pass the
 * hostname check above.
 */
export function defaultRdpClientHostname(marketName: string): string {
  const words: string[] = (marketName ?? '').split(/[^A-Za-z0-9]+/).filter((word: string): boolean => word.length > 0);
  let name: string = words.join('-').substring(0, 15);
  while (name.endsWith('-')) { name = name.substring(0, name.length - 1); }
  return name.length > 0 ? name : 'HarmonyOS';
}
