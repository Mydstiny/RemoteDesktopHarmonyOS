import { common } from '@kit.AbilityKit';
import { SshAuthPromptRequest } from '../../../types/rdpnapi';
import { SshAuthenticatedHandoff } from './SshAuthenticatedHandoff';
import {
  SshConnectionPreflight,
  SshCredentialChoice,
  SshCredentialKeyOption,
  SshPreflightInteraction
} from './SshConnectionPreflight';
import { t } from '../../i18n/I18nService';

/**
 * Hosts an SshConnectionPreflight attempt independently of Sheet mounting so
 * opted-out SSH hosts can authenticate headlessly and escalate seamlessly to
 * SshConnectionPreflightSheet on any interactive prompt (host key, passphrase,
 * missing credential, KBI/MFA, RustDesk tunnel notice) or failure without
 * dropping or restarting the native SSH handshake.
 */
export class SshPreflightSessionController {
  readonly hostId: string;
  readonly generation: number;
  private connection: SshConnectionPreflight | null = null;
  private readonly isActiveFn: () => boolean;
  private readonly onNeedSheetFn: () => void;
  private readonly onAuthenticatedFn: (token: string) => void;
  private uiListener: (() => void) | null = null;
  private sheetEscalated: boolean = false;
  private settled: boolean = false;
  private cancelledFlag: boolean = false;

  request: SshAuthPromptRequest | null = null;
  secretTitle: string = '';
  secretLabel: string = '';
  credentialLabel: string = '';
  credentialKeys: SshCredentialKeyOption[] = [];
  error: string = '';

  private secretResolver: ((value: string) => void) | null = null;
  private credentialResolver: ((choice: SshCredentialChoice) => void) | null = null;

  constructor(
    hostId: string,
    generation: number,
    isActive: () => boolean,
    onNeedSheet: () => void,
    onAuthenticated: (token: string) => void
  ) {
    this.hostId = hostId;
    this.generation = generation;
    this.isActiveFn = isActive;
    this.onNeedSheetFn = onNeedSheet;
    this.onAuthenticatedFn = onAuthenticated;
  }

  hasEscalated(): boolean { return this.sheetEscalated; }
  isSettled(): boolean { return this.settled; }
  isCancelled(): boolean { return this.cancelledFlag; }
  hasPendingSecret(): boolean { return this.secretResolver !== null; }
  hasPendingCredential(): boolean { return this.credentialResolver !== null; }

  attachUi(listener: () => void): void {
    this.uiListener = listener;
    this.sheetEscalated = true;
    try { listener(); } catch (_err) { /* isolate UI sync */ }
  }

  detachUi(): void {
    this.uiListener = null;
  }

  private notifyUi(): void {
    const listener: (() => void) | null = this.uiListener;
    if (listener !== null) {
      try { listener(); } catch (_err) { /* isolate UI sync */ }
    }
  }

  private escalate(): void {
    if (this.cancelledFlag || this.settled) { return; }
    if (!this.sheetEscalated) {
      this.sheetEscalated = true;
      try { this.onNeedSheetFn(); } catch (_err) { /* isolate host callback */ }
    }
    this.notifyUi();
  }

  start(context: common.Context): void {
    if (this.connection !== null || this.cancelledFlag) { return; }
    const interaction: SshPreflightInteraction = {
      active: (): boolean => !this.cancelledFlag && !this.settled && this.isActiveFn(),
      secret: (title: string, label: string): Promise<string> => {
        this.secretTitle = title;
        this.secretLabel = label;
        const promise: Promise<string> = new Promise<string>((resolve): void => {
          this.secretResolver = resolve;
        });
        this.escalate();
        return promise;
      },
      credential: (label: string, keys: SshCredentialKeyOption[]): Promise<SshCredentialChoice> => {
        this.credentialLabel = label;
        this.credentialKeys = keys;
        const promise: Promise<SshCredentialChoice> = new Promise<SshCredentialChoice>((resolve): void => {
          this.credentialResolver = resolve;
        });
        this.escalate();
        return promise;
      },
      prompt: (request: SshAuthPromptRequest | null): void => {
        this.request = request;
        if (request !== null) {
          this.escalate();
        } else {
          this.notifyUi();
        }
      },
      cancelled: (): void => {
        this.resolveSecret('');
        this.resolveCredential('', '');
      }
    };
    this.connection = new SshConnectionPreflight(interaction);
    void this.run(context);
  }

  private async run(context: common.Context): Promise<void> {
    try {
      const token: string = await this.connection!.connect(this.hostId, context);
      if (this.cancelledFlag || !this.isActiveFn()) {
        SshAuthenticatedHandoff.getInstance().discard(token);
        return;
      }
      this.settled = true;
      this.onAuthenticatedFn(token);
    } catch (err) {
      if (this.cancelledFlag || !this.isActiveFn()) { return; }
      this.error = err instanceof Error ? err.message :
        t('ssh.sshconnectionpreflightsheet.129a56', undefined, 'SSH 鉴权失败，请重试');
      this.escalate();
    }
  }

  submitPrompt(request: SshAuthPromptRequest, responses: string[]): boolean {
    if (this.cancelledFlag || this.settled || this.connection === null) { return false; }
    const ok: boolean = this.connection.submit(request, responses);
    if (!ok) {
      this.error = t('ssh.sshconnectionpreflightsheet.ece1c4', undefined, '认证请求已失效或信任记录保存失败，请重新连接');
      this.notifyUi();
    }
    return ok;
  }

  resolveSecret(value: string): void {
    const resolve = this.secretResolver;
    this.secretResolver = null;
    this.secretTitle = '';
    this.secretLabel = '';
    if (resolve !== null) { resolve(value); }
    this.notifyUi();
  }

  resolveCredential(keyId: string, password: string): void {
    const resolve = this.credentialResolver;
    this.credentialResolver = null;
    this.credentialLabel = '';
    this.credentialKeys = [];
    if (resolve !== null) { resolve({ keyId, password }); }
    this.notifyUi();
  }

  cancel(): void {
    if (this.cancelledFlag) { return; }
    this.cancelledFlag = true;
    this.uiListener = null;
    this.connection?.cancel();
    this.connection = null;
    this.resolveSecret('');
    this.resolveCredential('', '');
    this.request = null;
  }
}
