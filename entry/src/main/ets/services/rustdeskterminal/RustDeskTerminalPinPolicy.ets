/**
 * The native terminal's record of a device's identity key (plan 4.7, D7): the Ed25519 key the ID server vouched for,
 * kept the first time a terminal opened and compared on every later one. A different key stops the connection before
 * any credential is sent.
 *
 * The key is public, so the row is not encrypted and is not touched by turning the master password off, moving to the
 * cloud's one or the forgotten-password reset (C2, C3: only secrets go). It is device-local like the tunnel tables:
 * never in cloud sync, backup, device import, export, sharing or the AI tools. Every statement carries the owner id.
 *
 * Pure policy. CloudStore owns the SQL (CloudStoreRustDeskTerminalPinPort); the behaviour is RustDeskTerminalPinStore.
 */

export const RUSTDESK_TERMINAL_PEERS_TABLE: string = 'rustdeskterminalpeers';
/** Tables that must never appear in any sync, backup, export or import list (the isolation guard asserts it). */
export const RUSTDESK_TERMINAL_LOCAL_TABLES: string[] = [RUSTDESK_TERMINAL_PEERS_TABLE];
export const RUSTDESK_TERMINAL_PIN_SOURCE_DEFAULT: string = 'default';

export interface RustDeskTerminalPinColumn {
  name: string;
  sqlType: string;
  primaryKey: boolean;
}

function column(name: string, sqlType: string, primaryKey: boolean = false): RustDeskTerminalPinColumn {
  return { name: name, sqlType: sqlType, primaryKey: primaryKey };
}

/** The composite key is (ownerid, source, peerid): the same device id on two servers is two devices. */
export const RUSTDESK_TERMINAL_PEER_COLUMNS: RustDeskTerminalPinColumn[] = [
  column('ownerid', 'TEXT', true), column('source', 'TEXT', true), column('peerid', 'TEXT', true),
  column('peerpk', 'TEXT'), column('pinnedat', 'INTEGER')
];

export function rustDeskTerminalPeersCreateSql(): string {
  const parts: string[] = [];
  const keys: string[] = [];
  for (let i = 0; i < RUSTDESK_TERMINAL_PEER_COLUMNS.length; i++) {
    const item: RustDeskTerminalPinColumn = RUSTDESK_TERMINAL_PEER_COLUMNS[i];
    parts.push(item.name + ' ' + item.sqlType + (item.primaryKey ? ' NOT NULL' : ''));
    if (item.primaryKey) { keys.push(item.name); }
  }
  return 'CREATE TABLE IF NOT EXISTS ' + RUSTDESK_TERMINAL_PEERS_TABLE + ' (' + parts.join(', ') +
    ', PRIMARY KEY (' + keys.join(', ') + '))';
}

/** True when every expected column exists with the right primary-key flag. */
export function rustDeskTerminalPinSchemaIsCompatible(actual: RustDeskTerminalPinColumn[],
  expected: RustDeskTerminalPinColumn[]): boolean {
  for (let i = 0; i < expected.length; i++) {
    let found: boolean = false;
    for (let j = 0; j < actual.length; j++) {
      if (actual[j].name === expected[i].name) {
        if (actual[j].primaryKey !== expected[i].primaryKey) { return false; }
        found = true;
        break;
      }
    }
    if (!found) { return false; }
  }
  return true;
}

/** A device identity key as the native layer reports it: 32 bytes, 64 lower-case hex digits. */
export function isRustDeskTerminalIdentityKey(hex: string): boolean {
  if (hex.length !== 64) { return false; }
  for (let i = 0; i < hex.length; i++) {
    const c: string = hex.charAt(i);
    if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) { return false; }
  }
  return true;
}

export function isRustDeskTerminalPinPart(value: string): boolean {
  if (value.length === 0 || value.length > 255) { return false; }
  for (let i = 0; i < value.length; i++) {
    const code: number = value.charCodeAt(i);
    if (code <= 0x20 || code === 0x7f) { return false; }
  }
  return true;
}

/** The source part of a pin key: the relay id of the host, 'default' for the built-in server. */
export function rustDeskTerminalPinSource(relayId: string): string {
  const trimmed: string = relayId.trim();
  return trimmed === '' ? RUSTDESK_TERMINAL_PIN_SOURCE_DEFAULT : trimmed;
}
