/** One IPv4 address of the network in use, with its prefix length. */
export interface MoonlightOnLinkAddress {
  address: string;
  prefixLength: number;
}

function ipv4Number(value: string): number {
  const parts: string[] = value.split('.');
  if (parts.length !== 4) { return -1; }
  let result: number = 0;
  for (const part of parts) {
    if (!/^\d{1,3}$/.test(part) || Number(part) > 255) { return -1; }
    result = result * 256 + Number(part);
  }
  return result;
}

/** 'host' or 'host:port', an IPv4 literal on the same subnet as this device: its traffic never reaches the carrier. */
export function moonlightHostIsOnLink(hostAddress: string, links: MoonlightOnLinkAddress[]): boolean {
  const colon: number = hostAddress.indexOf(':');
  const host: number = ipv4Number(colon < 0 ? hostAddress : hostAddress.substring(0, colon));
  if (host < 0) { return false; }
  return links.some((link: MoonlightOnLinkAddress): boolean => {
    const local: number = ipv4Number(link.address);
    if (local < 0 || link.prefixLength < 8 || link.prefixLength > 30) { return false; }
    const block: number = Math.pow(2, 32 - link.prefixLength);
    return Math.floor(local / block) === Math.floor(host / block);
  });
}
