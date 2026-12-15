import { t } from './i18n/I18nService';
export interface SessionCapabilityState {
  protocol: 'rdp' | 'rustdesk' | 'ssh' | 'vnc' | 'moonlight' | string;
  connected: boolean;
  rdpDriveMounted: boolean;
  rdpClipboardEnabled: boolean;
  rdpClipboardReady: boolean;
  sftpConnected: boolean;
  rustDeskVerifiedPeer: boolean;
  rustDeskInboundClipboard: boolean;
  rustDeskTransferConfirmed: boolean;
  rustDeskFileSessionAvailable?: boolean;
  rustDeskClipboardPermissionAllowed?: boolean;
  rustDeskFilePermissionAllowed?: boolean;
  rustDeskDownloadAvailable?: boolean;
  rustDeskDisplaySupported?: boolean;
  vncClipboardEnabled: boolean;
  vncClipboardReady: boolean;
  vncViewOnly: boolean;
  moonlightRuntimeAvailable?: boolean;
  moonlightHostControlReady?: boolean;
}

export interface CapabilityAvailability {
  enabled: boolean;
  reason: string;
}

export interface RemoteSessionCapabilities {
  connect: CapabilityAvailability;
  clipboardSend: CapabilityAvailability;
  clipboardReceive: CapabilityAvailability;
  fileUpload: CapabilityAvailability;
  fileDownload: CapabilityAvailability;
  multiDisplay: CapabilityAvailability;
}

function available(): CapabilityAvailability {
  return { enabled: true, reason: '' };
}

function unavailable(reason: string): CapabilityAvailability {
  return { enabled: false, reason };
}

function disconnected(): CapabilityAvailability {
  return unavailable(t('common.remotesessiontopbar.2c3c25', undefined, '远程会话尚未连接'));
}

function unsupported(protocol: string): CapabilityAvailability {
  return unavailable(t('common.remotesessioncapabilitypolic.0db97b', undefined, '当前版本暂不支持 ') + protocol.toUpperCase() + t('common.remotesessioncapabilitypolic.e89eb3', undefined, ' 会话'));
}

function moonlightConnectAvailability(state: SessionCapabilityState): CapabilityAvailability {
  if (state.moonlightRuntimeAvailable !== true) {
    return unavailable(t('common.remotesessioncapabilitypolic.de7755', undefined, 'Moonlight 串流功能尚不可用'));
  }
  if (state.moonlightHostControlReady !== true) {
    return unavailable(t('common.remotesessioncapabilitypolic.d93225', undefined, 'Moonlight 主机控制尚未就绪'));
  }
  return available();
}

export function resolveSessionCapabilities(state: SessionCapabilityState): RemoteSessionCapabilities {
  if (state.protocol === 'vnc') {
    const vncSend = !state.connected
      ? disconnected()
      : state.vncViewOnly
        ? unavailable(t('common.remotesessioncapabilitypolic.fc36df', undefined, 'VNC 当前会话为只读连接'))
        : state.vncClipboardEnabled
          ? available() : unavailable(t('common.remotesessioncapabilitypolic.0427ca', undefined, '剪贴板未在此主机的设置中开启'));
    const vncReceive = !state.connected
      ? disconnected()
      : !state.vncClipboardEnabled
        ? unavailable(t('common.remotesessioncapabilitypolic.0427ca', undefined, '剪贴板未在此主机的设置中开启'))
        : state.vncClipboardReady
          ? available() : unavailable(t('common.remotesessioncapabilitypolic.c1bcd9', undefined, '尚未收到远端复制的文字'));
    return {
      connect: available(),
      clipboardSend: vncSend,
      clipboardReceive: vncReceive,
      fileUpload: unavailable(t('common.remotesessioncapabilitypolic.286803', undefined, 'VNC 不支持文件传输')),
      fileDownload: unavailable(t('common.remotesessioncapabilitypolic.286803', undefined, 'VNC 不支持文件传输')),
      multiDisplay: unavailable(t('common.remotesessioncapabilitypolic.f10e03', undefined, '当前 VNC 会话只提供一个画面'))
    };
  }

  if (state.protocol === 'moonlight') {
    const connect = moonlightConnectAvailability(state);
    const unsupportedMoonlight = unavailable(t('common.remotesessioncapabilitypolic.efa5cc', undefined, 'Moonlight 不支持这项远程桌面功能'));
    return {
      connect: connect,
      clipboardSend: unsupportedMoonlight,
      clipboardReceive: unsupportedMoonlight,
      fileUpload: unsupportedMoonlight,
      fileDownload: unsupportedMoonlight,
      multiDisplay: unavailable(t('common.remotesessioncapabilitypolic.7d78ad', undefined, 'Moonlight 当前只提供单路串流画面'))
    };
  }

  const connect = state.protocol === 'rdp' || state.protocol === 'rustdesk' || state.protocol === 'ssh'
    ? available()
    : unsupported(state.protocol);
  if (!state.connected) {
    return {
      connect,
      clipboardSend: disconnected(),
      clipboardReceive: disconnected(),
      fileUpload: disconnected(),
      fileDownload: disconnected(),
      multiDisplay: disconnected()
    };
  }

  if (state.protocol === 'rdp') {
    const drive = state.rdpDriveMounted ? available() : unavailable(t('common.remotesessioncapabilitypolic.c8aa31', undefined, 'RDP 共享盘尚未挂载'));
    const clipboardDisabled = unavailable(t('common.remotesessioncapabilitypolic.299a05', undefined, 'RDP 文本剪贴板未在 RDP 设置中开启'));
    const inbound = !state.rdpClipboardEnabled
      ? clipboardDisabled
      : state.rdpClipboardReady ? available() : unavailable(t('common.remotesessioncapabilitypolic.9aaade', undefined, 'RDP 剪贴板通道尚未就绪'));
    return {
      connect,
      // Sending is not a local-only operation: FreeRDP must have negotiated
      // cliprdr for the current session. Keep the capability truthful when a
      // user enables the preference after connecting with the channel off.
      clipboardSend: !state.rdpClipboardEnabled
        ? clipboardDisabled
        : state.rdpClipboardReady ? available() : unavailable(t('common.remotesessioncapabilitypolic.9aaade', undefined, 'RDP 剪贴板通道尚未就绪')),
      clipboardReceive: inbound,
      fileUpload: !state.rdpClipboardEnabled
        ? clipboardDisabled
        : state.rdpClipboardReady ? available() : unavailable(t('common.remotesessioncapabilitypolic.f1ea38', undefined, 'RDP 文件剪贴板通道尚未就绪')),
      // Remote clipboard file receive is independent of RDPDR's shared drive.
      // Expose the receive action as soon as cliprdr is ready; the shared-drive
      // path remains available as a second source when it has been mounted.
      fileDownload: state.rdpClipboardEnabled && state.rdpClipboardReady ? available() : drive,
      multiDisplay: unavailable(t('common.remotesessioncapabilitypolic.71c959', undefined, '当前 RDP 画面仅支持单显示器'))
    };
  }

  if (state.protocol === 'ssh') {
    const sftp = state.sftpConnected ? available() : unavailable(t('common.remotesessioncapabilitypolic.ed736f', undefined, 'SFTP 通道尚未连接'));
    return {
      connect,
      clipboardSend: unavailable(t('common.remotesessioncapabilitypolic.370c36', undefined, 'SSH 会话暂不支持远程剪贴板同步')),
      clipboardReceive: unavailable(t('common.remotesessioncapabilitypolic.370c36', undefined, 'SSH 会话暂不支持远程剪贴板同步')),
      fileUpload: sftp,
      fileDownload: sftp,
      multiDisplay: unavailable(t('common.remotesessioncapabilitypolic.e21306', undefined, 'SSH 终端不支持多显示器'))
    };
  }

  if (state.protocol === 'rustdesk') {
    const peer = state.rustDeskVerifiedPeer && state.rustDeskClipboardPermissionAllowed !== false
      ? available() : unavailable(t('common.remotesessioncapabilitypolic.7ecc25', undefined, 'RustDesk 剪贴板不可用或远端已禁用'));
    const inbound = state.rustDeskVerifiedPeer && state.rustDeskInboundClipboard && state.rustDeskClipboardPermissionAllowed !== false
      ? available()
      : unavailable(t('common.remotesessioncapabilitypolic.66079c', undefined, '尚未确认可以接收 RustDesk 远端复制的纯文本'));
    const transfer = (state.rustDeskVerifiedPeer &&
      (state.rustDeskFileSessionAvailable === true || state.rustDeskTransferConfirmed) &&
      state.rustDeskFilePermissionAllowed !== false
      ? available()
      : unavailable(t('common.remotesessioncapabilitypolic.860e79', undefined, 'RustDesk 文件通道不可用或远端已禁用')));
    const display = state.rustDeskDisplaySupported === true
      ? available() : unavailable(t('common.remotesessioncapabilitypolic.398e5e', undefined, '当前 RustDesk 会话没有提供显示器信息'));
    return {
      connect,
      clipboardSend: peer,
      clipboardReceive: inbound,
      fileUpload: transfer,
      fileDownload: (state.rustDeskDownloadAvailable === true ? transfer :
        unavailable(t('common.remotesessioncapabilitypolic.d7e34a', undefined, '当前 RustDesk 会话未开放文件下载'))),
      multiDisplay: display
    };
  }

  const unknown = unsupported(state.protocol);
  return {
    connect: unknown,
    clipboardSend: unknown,
    clipboardReceive: unknown,
    fileUpload: unknown,
    fileDownload: unknown,
    multiDisplay: unknown
  };
}
