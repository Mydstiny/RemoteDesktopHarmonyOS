/**
 * HostDeletionCascadeHooks.ets — Zero-kit hook registry connecting lightweight stores
 * (VncHostService, MoonlightLocalHostService)
 * to HostDeletionCascadeService without pulling UI/native dependencies into pure unit tests.
 */

import { AccountSessionLease } from './AccountScopePolicy';

export type VncHostDeletedHook = (vncId: string, context: Object | null, lease: AccountSessionLease) => void;
export type MoonlightHostDeletedHook = () => void;

let vncHostDeletedHook: VncHostDeletedHook | null = null;
let moonlightHostDeletedHook: MoonlightHostDeletedHook | null = null;

export function registerVncHostDeletedHook(hook: VncHostDeletedHook | null): void {
  vncHostDeletedHook = hook;
}

export function registerMoonlightHostDeletedHook(hook: MoonlightHostDeletedHook | null): void {
  moonlightHostDeletedHook = hook;
}

export function notifyVncHostDeleted(vncId: string, context: Object | null, lease: AccountSessionLease): void {
  if (vncHostDeletedHook === null || vncId.trim() === '') { return; }
  try {
    vncHostDeletedHook(vncId.trim(), context, lease);
  } catch (_err) { /* best-effort cascade */ }
}

export function notifyMoonlightHostDeleted(): void {
  try { moonlightHostDeletedHook?.(); } catch (_err) { /* durable cleanup resumes when the store reopens */ }
}
