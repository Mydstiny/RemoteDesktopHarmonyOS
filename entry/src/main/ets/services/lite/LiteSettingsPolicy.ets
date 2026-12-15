import {
  SETTINGS_SECTION_MOONLIGHT, SETTINGS_SECTION_RDP, SETTINGS_SECTION_RUSTDESK, SETTINGS_SECTION_SSH, SETTINGS_SECTION_VNC
} from '../SettingsAccordionPolicy';

/** The protocol a setting belongs to, '' for one that is everybody's. Pure, for the search list and the assistant. */
export function liteTypeOfSetting(section: string, action: string, title: string = ''): string {
  if (section === SETTINGS_SECTION_RDP) { return 'rdp'; }
  if (section === SETTINGS_SECTION_RUSTDESK) { return 'rustdesk'; }
  if (section === SETTINGS_SECTION_SSH) { return 'ssh'; }
  if (section === SETTINGS_SECTION_VNC) { return 'vnc'; }
  if (section === SETTINGS_SECTION_MOONLIGHT) { return 'moonlight'; }
  if (action.startsWith('settings.vnc')) { return 'vnc'; }
  if (action.startsWith('settings.rdp') || action === 'rdp.credentials') { return 'rdp'; }
  if (action.startsWith('settings.moonlight')) { return 'moonlight'; }
  if (action.startsWith('settings.ssh') || action.startsWith('settings.terminal')) { return 'ssh'; }
  // The trust rows of 数据安全 carry their protocol in their name and have no action of their own.
  if (action === '' && title.startsWith('SSH ')) { return 'ssh'; }
  if (action === '' && title.startsWith('RDP ')) { return 'rdp'; }
  if (action === '' && title.startsWith('VNC ')) { return 'vnc'; }
  if (action === '' && title.startsWith('RustDesk ')) { return 'rustdesk'; }
  return '';
}
