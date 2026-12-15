import { EndpointAddressResult, endpointTransportHost, formatEndpointHostPort,
  parseEndpointAuthority, parseEndpointFields } from './EndpointAddressPolicy';

/** RustDesk alone accepts full WS/WSS endpoints; other protocols keep their own parsing rules. */
export class RustDeskTransportEndpoint extends EndpointAddressResult {
  webSocketUrl: string = '';
}

export function rustDeskIsWebSocket(value: string): boolean {
  return /^wss?:\/\//i.test(value.trim());
}

export function parseRustDeskTransportEndpoint(value: string, port: number): RustDeskTransportEndpoint {
  const result = new RustDeskTransportEndpoint();
  const text = value.trim();
  let parsed: EndpointAddressResult;
  if (rustDeskIsWebSocket(text)) {
    // Paths are case sensitive. Query credentials and fragments are not part of
    // a RustDesk endpoint and must never leak to diagnostics or another server.
    const match = /^(wss?):\/\/([^/?#]+)(\/[^?#]*)?$/i.exec(text);
    if (text.length > 2048 || match === null || /[\s\\\u0000-\u001f\u007f]/.test(text) ||
      /%(?![0-9a-f]{2})/i.test(text) || match[2].indexOf('@') >= 0) { return result; }
    const scheme = match[1].toLowerCase();
    parsed = parseEndpointAuthority(match[2], scheme === 'wss' ? 443 : 80);
    if (parsed.ok && parsed.endpoint.scope === '') {
      result.webSocketUrl = scheme + '://' + formatEndpointHostPort(parsed.endpoint) + (match[3] ?? '/');
    }
  } else {
    parsed = parseEndpointFields(text, port);
  }
  result.ok = parsed.ok && parsed.endpoint.scope === '';
  result.error = parsed.endpoint.scope !== '' ? 'scope_not_allowed' : parsed.error;
  result.endpoint = parsed.endpoint;
  return result;
}

export function rustDeskTransportHost(parsed: RustDeskTransportEndpoint): string {
  return parsed.webSocketUrl !== '' ? parsed.webSocketUrl : endpointTransportHost(parsed.endpoint);
}

export function rustDeskTransportAuthority(parsed: RustDeskTransportEndpoint): string {
  return parsed.webSocketUrl !== '' ? parsed.webSocketUrl : formatEndpointHostPort(parsed.endpoint);
}

export function rustDeskTransportLabel(value: string, port: number): string {
  const parsed = parseRustDeskTransportEndpoint(value, port);
  return parsed.ok ? rustDeskTransportAuthority(parsed) : value;
}
