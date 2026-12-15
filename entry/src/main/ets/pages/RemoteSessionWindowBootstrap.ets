import { common } from '@kit.AbilityKit';
import {
  RemoteSessionWindowCoordinator,
  RemoteSessionWindowRecord
} from '../services/RemoteSessionWindowCoordinator';
import { AppToastKind, appToast } from '../components/ui/AppFeedback';
import { I18N_STORAGE_DIRECTION_KEY, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nManifest.generated';
import { t } from '../services/i18n/I18nService';

@Entry
@Component
struct RemoteSessionWindowBootstrap {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp(I18N_STORAGE_DIRECTION_KEY) appLayoutDirection: string = 'ltr';
  @State errorMessage: string = '';
  private sessionWindowId: string = '';
  private routing: boolean = false;
  private live: boolean = false;

  async aboutToAppear(): Promise<void> {
    if (this.routing) { return; }
    this.routing = true;
    this.live = true;
    const storage: LocalStorage | undefined = this.getUIContext().getSharedLocalStorage();
    this.sessionWindowId = storage?.get<string>('sessionWindowId') ?? '';
    const startupError: string = storage?.get<string>('sessionWindowStartupError') ?? '';
    if (startupError === 'prepare' || startupError === 'load') {
      storage?.set<string>('sessionWindowStartupError', '');
      this.errorMessage = startupError === 'prepare'
        ? t('common.remotesessionwindowbootstrap.4a89b5', undefined, '会话画面还没有移交完成，请关闭此窗口或稍后重试。', this.i18nRevision)
        : t('common.remotesessionwindowbootstrap.cd8e4e', undefined, '无法装载远程会话页面。', this.i18nRevision);
      return;
    }
    const record: RemoteSessionWindowRecord | null =
      RemoteSessionWindowCoordinator.getInstance().resolve(this.sessionWindowId);
    if (record === null || record.page.length === 0) {
      this.errorMessage = t('common.remotesessionwindowbootstrap.b278f2', undefined, '会话窗口启动信息已失效，请从主机列表重新连接。', this.i18nRevision);
      return;
    }
    if (!await RemoteSessionWindowCoordinator.getInstance().preparePageRestore(record.id) || !this.live) {
      this.errorMessage = t('common.remotesessionwindowbootstrap.4a89b5', undefined, '会话画面还没有移交完成，请关闭此窗口或稍后重试。', this.i18nRevision);
      return;
    }
    const params: Record<string, Object> = {};
    Object.keys(record.request.routeParams).forEach((key: string): void => {
      params[key] = record.request.routeParams[key];
    });
    params['sessionWindowId'] = record.id;
    this.getUIContext().getRouter().replaceUrl({
      url: record.page,
      params
    }).then((): void => {
      // Route replacement is only the page-mount boundary. Live authenticated
      // sessions commit later from their real renderer/input ready callback.
      RemoteSessionWindowCoordinator.getInstance().markPageReady(record.id);
    }).catch((err: Error): void => {
      this.errorMessage = t('common.remotesessionwindowbootstrap.cd8e4e', undefined, '无法装载远程会话页面。', this.i18nRevision);
      appToast(this.errorMessage, AppToastKind.ERROR);
      this.routing = false;
      RemoteSessionWindowCoordinator.getInstance().failBeforeReady(
        record.id, 'target-route-load-failed');
    });
  }

  aboutToDisappear(): void { this.live = false; }

  private closeWindow(): void {
    const context: common.UIAbilityContext =
      this.getUIContext().getHostContext() as common.UIAbilityContext;
    RemoteSessionWindowCoordinator.getInstance().release(this.sessionWindowId);
    void context.terminateSelf();
  }

  build() {
    Column({ space: 18 }) {
      if (this.errorMessage.length === 0) {
        LoadingProgress().width(40).height(40)
        Text(t('common.remotesessionwindowbootstrap.e425fe', undefined, '正在打开独立会话窗口…', this.i18nRevision))
          .fontSize(16).fontColor('#667085')
      } else {
        Text(t('common.remotesessionwindowbootstrap.ab0e25', undefined, '无法打开会话', this.i18nRevision)).fontSize(22).fontWeight(FontWeight.Medium)
        Text(this.errorMessage).fontSize(15).fontColor('#667085').textAlign(TextAlign.Center)
        Button(t('common.remotesessionwindowbootstrap.0146e7', undefined, '重试恢复', this.i18nRevision)).onClick((): void => {
          this.errorMessage = ''; this.routing = false; void this.aboutToAppear();
        })
        Button(t('common.remotesessionwindowbootstrap.51daef', undefined, '关闭窗口', this.i18nRevision)).onClick((): void => { this.closeWindow(); })
      }
    }
    .width('100%')
    .height('100%')
    .direction(this.appLayoutDirection === 'rtl' ? Direction.Rtl : Direction.Ltr)
    .padding(32)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .backgroundColor('#F7F8FA')
  }
}
