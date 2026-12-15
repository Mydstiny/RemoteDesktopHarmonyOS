import { LiteModeStore } from './LiteModeStore';

/** Whether a settings sheet shared by several protocols lists this one. */
export function liteProtocolShown(type: string): boolean {
  const store: LiteModeStore = LiteModeStore.getInstance();
  return store.typeShown(type);
}

/** Whether another listed protocol comes before this one, so its row needs a line above it. */
export function liteProtocolFollows(all: string[], type: string): boolean {
  return all.slice(0, Math.max(0, all.indexOf(type))).some((earlier: string): boolean => liteProtocolShown(earlier));
}
