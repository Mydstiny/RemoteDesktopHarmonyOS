import { Palette, themePalette, AppConfig } from '../../common/Theme';
import { AppRadius, AppSpace, AppType, AppWeight } from '../../common/AppTokens';
import { AppSettingsSwitchRow } from '../AppSettingsSwitchRow';
import { AppFormField } from '../ui/AppFormField';
import { appToast, AppToastKind } from '../ui/AppFeedback';
import {
  RDP_SHARED_FOLDER_MAX_EXTRA,
  RdpSharedFolderConfig,
  RdpSharedFolderExtra,
  RdpSharedFolderSource,
  cloneRdpSharedFolderConfig,
  parseRdpSharedFolderConfig,
  rdpShareFileManagerPath,
  rdpSharePathFromDocsUri,
  rdpShareRemoteName,
  rdpShareRemoteNames,
  rdpShareUncPath,
  serializeRdpSharedFolderConfig
} from '../../model/RdpSharedFolderConfig';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

/** Result of a folder choice made through the system picker. */
export interface RdpSharedFolderChoice {
  ok: boolean;
  uri: string;
  label: string;
  /** Error text to show when not ok and not cancelled; '' when cancelled. */
  message: string;
}

export function rdpSharedFolderChoice(ok: boolean, uri: string, label: string, message: string): RdpSharedFolderChoice {
  return { ok: ok, uri: uri, label: label, message: message };
}

/**
 * 「共享文件夹」 group of the RDP host editor. Owns its draft and reports the
 * serialized config on every change; the parent stores it per device.
 */
@Component
export struct RdpSharedFolderEditor {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop initialValue: string = '';
  @Prop canPickFolder: boolean = false;
  /** Shown for hosts still on the old global setting. */
  @Prop legacyNote: boolean = false;
  onChange: (serialized: string) => void = (_serialized: string): void => {};
  /** Creates 下载/<应用名>/共享给电脑 (system DOWNLOAD picker the first time). */
  onPrepareAppFolder: () => Promise<RdpSharedFolderChoice> =
    (): Promise<RdpSharedFolderChoice> => Promise.resolve(rdpSharedFolderChoice(true, '', '', ''));
  onPickFolder: () => Promise<RdpSharedFolderChoice> =
    (): Promise<RdpSharedFolderChoice> => Promise.resolve(rdpSharedFolderChoice(false, '', '', ''));

  @State private shareOn: boolean = false;
  @State private source: RdpSharedFolderSource = 'appShared';
  @State private pickedLabel: string = '';
  @State private remoteName: string = '';
  @State private busy: boolean = false;
  @State private appFolderLabel: string = '';
  /** RDP-20: further picked folders, each its own \\tsclient share. */
  @State private extras: RdpSharedFolderExtra[] = [];
  private draft: RdpSharedFolderConfig = {
    enabled: false, source: 'appShared', uri: '', label: '', remoteName: '', extraFolders: []
  };

  private pal(): Palette { return themePalette(this.theme, this.accent); }

  aboutToAppear(): void {
    try {
      const raw: Object = JSON.parse(this.initialValue) as Object;
      const record: Record<string, Object> = raw as Record<string, Object>;
      this.draft.enabled = record['enabled'] === true;
      const source: Object = record['source'];
      if (source === 'appShared' || source === 'picked' || source === 'sessionTemp') {
        this.draft.source = source as RdpSharedFolderSource;
      }
      this.draft.uri = typeof record['uri'] === 'string' ? record['uri'] as string : '';
      this.draft.label = typeof record['label'] === 'string' ? record['label'] as string : '';
      this.draft.remoteName = typeof record['remoteName'] === 'string' ? record['remoteName'] as string : '';
    } catch (_err) { /* new host: defaults */ }
    const parsed: RdpSharedFolderConfig | null = parseRdpSharedFolderConfig(this.initialValue);
    this.draft.extraFolders = parsed !== null ? parsed.extraFolders : [];
    this.extras = cloneRdpSharedFolderConfig(this.draft).extraFolders;
    this.shareOn = this.draft.enabled;
    this.source = this.draft.source;
    this.pickedLabel = this.draft.label;
    this.remoteName = this.draft.remoteName;
  }

  private publish(): void {
    const next: RdpSharedFolderConfig = cloneRdpSharedFolderConfig(this.draft);
    next.enabled = this.shareOn;
    next.source = this.source;
    next.remoteName = this.remoteName.trim();
    next.extraFolders = this.extras.map((extra: RdpSharedFolderExtra): RdpSharedFolderExtra =>
      ({ uri: extra.uri, label: extra.label, remoteName: extra.remoteName }));
    this.draft = next;
    this.onChange(serializeRdpSharedFolderConfig(next));
  }

  private effectiveName(): string {
    const preview: RdpSharedFolderConfig = cloneRdpSharedFolderConfig(this.draft);
    preview.source = this.source;
    preview.remoteName = this.remoteName;
    return rdpShareRemoteName(preview);
  }

  /** Windows name of further folder `index`, unique against the main folder and the earlier ones. */
  private extraName(index: number): string {
    const preview: RdpSharedFolderConfig = cloneRdpSharedFolderConfig(this.draft);
    preview.source = this.source;
    preview.remoteName = this.remoteName;
    preview.extraFolders = this.extras;
    const names: string[] = rdpShareRemoteNames(preview);
    return index + 1 < names.length ? names[index + 1] : '';
  }

  private async addExtraFolder(): Promise<void> {
    if (this.busy || this.extras.length >= RDP_SHARED_FOLDER_MAX_EXTRA) { return; }
    this.busy = true;
    let choice: RdpSharedFolderChoice = rdpSharedFolderChoice(false, '', '', '');
    try { choice = await this.onPickFolder(); } catch (_err) { /* handled below */ }
    this.busy = false;
    if (!choice.ok) {
      if (choice.message.length > 0) { appToast(choice.message, AppToastKind.ERROR); }
      return;
    }
    const duplicate: boolean = choice.uri === this.draft.uri ||
      this.extras.some((extra: RdpSharedFolderExtra): boolean => extra.uri === choice.uri);
    if (duplicate) {
      appToast(t('rdp.sharedfolder.extra_duplicate', undefined, '这个文件夹已经共享了', this.i18nRevision),
        AppToastKind.INFO);
      return;
    }
    const next: RdpSharedFolderExtra[] = this.extras.slice();
    next.push({ uri: choice.uri, label: choice.label, remoteName: '' });
    this.extras = next;
    this.publish();
  }

  private removeExtraFolder(uri: string): void {
    this.extras = this.extras.filter((extra: RdpSharedFolderExtra): boolean => extra.uri !== uri);
    this.publish();
  }

  /** 「更多文件夹」: picked folders shared next to the main one; the add row only where folders can be picked. */
  @Builder private extraFoldersGroup() {
    Column({ space: AppSpace.xs }) {
      Text(t('rdp.sharedfolder.extra_title', undefined, '更多文件夹', this.i18nRevision))
        .fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontColor(this.pal().text2)
        .fontFamily(AppConfig.fontFamily).width('100%').padding({ left: AppSpace.lg, right: AppSpace.lg })
      Column({ space: AppSpace.xs }) {
        ForEach(this.extras, (extra: RdpSharedFolderExtra, index: number) => {
          Row({ space: AppSpace.md }) {
            Column({ space: AppSpace.xxs }) {
              Text(extra.label.length > 0 ? extra.label : extra.uri).fontSize(AppType.callout.size)
                .fontWeight(AppWeight.medium).fontColor(this.pal().text).fontFamily(AppConfig.fontFamily)
                .width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(rdpShareUncPath(this.extraName(index))).fontSize(AppType.caption.size)
                .fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily).width('100%')
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            SymbolGlyph($r('sys.symbol.xmark')).fontSize(16).fontColor([this.pal().text3])
              .accessibilityText(t('rdp.sharedfolder.extra_remove', undefined, '不再共享', this.i18nRevision))
              .onClick((): void => { this.removeExtraFolder(extra.uri); })
          }.width('100%').padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
          .borderRadius(AppRadius.md)
        }, (extra: RdpSharedFolderExtra, index: number): string =>
          extra.uri + ':' + index.toString() + ':' + this.remoteName + ':' + this.source)
        if (this.canPickFolder && this.extras.length < RDP_SHARED_FOLDER_MAX_EXTRA) {
          Row({ space: AppSpace.md }) {
            Text(t('rdp.sharedfolder.extra_add', undefined, '添加文件夹…', this.i18nRevision))
              .fontSize(AppType.callout.size).fontWeight(AppWeight.medium).fontColor(this.pal().primary)
              .fontFamily(AppConfig.fontFamily).layoutWeight(1)
            SymbolGlyph($r('sys.symbol.plus')).fontSize(16).fontColor([this.pal().primary])
          }.width('100%').padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
          .borderRadius(AppRadius.md)
          .accessibilityText(t('rdp.sharedfolder.extra_add', undefined, '添加文件夹…', this.i18nRevision))
          .onClick((): void => { void this.addExtraFolder(); })
        }
      }.width('100%').padding(AppSpace.xs).borderRadius(AppRadius.lg).backgroundColor(this.pal().surface)
      Text(t('rdp.sharedfolder.extra_detail', undefined,
        '每个文件夹在 Windows 上各是一个共享，重名时自动加数字区分', this.i18nRevision))
        .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text3)
        .fontFamily(AppConfig.fontFamily).width('100%').padding({ left: AppSpace.lg, right: AppSpace.lg })
    }.width('100%')
  }

  private async prepareAppFolder(): Promise<boolean> {
    this.busy = true;
    let choice: RdpSharedFolderChoice = rdpSharedFolderChoice(false, '', '', '');
    try { choice = await this.onPrepareAppFolder(); } catch (_err) { /* handled below */ }
    this.busy = false;
    if (!choice.ok) {
      if (choice.message.length > 0) { appToast(choice.message, AppToastKind.ERROR); }
      return false;
    }
    // The grant names the app's Download folder; show the shared sub-folder as 文件管理 lists it.
    const visible: string = rdpShareFileManagerPath(rdpSharePathFromDocsUri(choice.uri) + '/' + choice.label);
    this.appFolderLabel = visible.length > 0 ? visible : choice.label;
    return true;
  }

  private async chooseSource(source: RdpSharedFolderSource): Promise<void> {
    if (this.busy) { return; }
    if (source === 'picked') {
      this.busy = true;
      let choice: RdpSharedFolderChoice = rdpSharedFolderChoice(false, '', '', '');
      try { choice = await this.onPickFolder(); } catch (_err) { /* handled below */ }
      this.busy = false;
      if (!choice.ok) {
        if (choice.message.length > 0) { appToast(choice.message, AppToastKind.ERROR); }
        return;
      }
      this.draft.uri = choice.uri;
      this.draft.label = choice.label;
      this.pickedLabel = choice.label;
    } else if (source === 'appShared' && !await this.prepareAppFolder()) {
      return;
    }
    this.source = source;
    this.publish();
  }

  /** Read inside the builder: a by-value @Builder argument would not refresh after the grant or a new pick. */
  private sourceDetail(source: RdpSharedFolderSource): string {
    if (source === 'appShared') {
      return this.appFolderLabel.length > 0 ?
        t('rdp.sharedfolder.source_app_at', [{ key: 'path', value: this.appFolderLabel }],
          '已就绪：文件管理 › {path}', this.i18nRevision) :
        t('rdp.sharedfolder.source_app_detail', undefined,
          '「文件管理 › Download」里以本应用包名命名的文件夹中的「共享给电脑」，所有电脑共用', this.i18nRevision);
    }
    if (source === 'picked') {
      return this.pickedLabel.length > 0 ?
        t('rdp.sharedfolder.source_picked_at', [{ key: 'name', value: this.pickedLabel }],
          '已选「{name}」，点一下可以换', this.i18nRevision) :
        t('rdp.sharedfolder.source_picked_detail', undefined, '从文件管理里选一个已有的文件夹', this.i18nRevision);
    }
    return t('rdp.sharedfolder.source_temp_detail', undefined,
      '只在应用里能看到，电脑写进来的文件可在会话中取回', this.i18nRevision);
  }

  @Builder private sourceRow(source: RdpSharedFolderSource, title: string) {
    Row({ space: AppSpace.md }) {
      Column({ space: AppSpace.xxs }) {
        Text(title).fontSize(AppType.callout.size).fontWeight(AppWeight.medium).fontColor(this.pal().text)
          .fontFamily(AppConfig.fontFamily).width('100%')
        Text(this.sourceDetail(source)).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
          .fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily).width('100%')
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (this.source === source) {
        SymbolGlyph($r('sys.symbol.checkmark')).fontSize(18).fontColor([this.pal().primary])
      } else if (source === 'picked') {
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(16).fontColor([this.pal().text3])
      }
    }.width('100%').padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
    .borderRadius(AppRadius.md)
    .backgroundColor(this.source === source ? this.pal().primarySoft : Color.Transparent)
    .accessibilityText(title)
    .accessibilitySelected(this.source === source)
    .onClick((): void => { void this.chooseSource(source); })
  }

  build() {
    Column({ space: AppSpace.md }) {
      Column() {
        AppSettingsSwitchRow({
          title: t('rdp.sharedfolder.title', undefined, '共享文件夹', this.i18nRevision),
          detail: t('rdp.sharedfolder.switch_detail', undefined,
            '连接后，Windows 上能打开这台设备的一个文件夹', this.i18nRevision),
          isOn: this.shareOn,
          onChange: (on: boolean): void => {
            this.shareOn = on;
            if (on && this.source === 'appShared') {
              void this.prepareAppFolder().then((ok: boolean): void => {
                if (!ok) { this.source = 'sessionTemp'; }
                this.publish();
              });
              return;
            }
            this.publish();
          }
        })
      }.width('100%').borderRadius(AppRadius.lg).backgroundColor(this.pal().surface)

      if (this.legacyNote && !this.shareOn) {
        Text(t('rdp.sharedfolder.legacy_note', undefined,
          '这台电脑之前跟随「设置 → 文件共享盘」开关；在这里设置后改为单独生效', this.i18nRevision))
          .fontSize(AppType.caption.size).fontColor(this.pal().text3).fontFamily(AppConfig.fontFamily)
          .width('100%').padding({ left: AppSpace.lg, right: AppSpace.lg })
      }

      if (this.shareOn) {
        Column({ space: AppSpace.md }) {
          Column({ space: AppSpace.xs }) {
            this.sourceRow('appShared', t('rdp.sharedfolder.source_app', undefined, '应用共享文件夹', this.i18nRevision))
            if (this.canPickFolder) {
              this.sourceRow('picked', t('rdp.sharedfolder.source_picked', undefined, '选择文件夹…', this.i18nRevision))
            }
            this.sourceRow('sessionTemp', t('rdp.sharedfolder.source_temp', undefined, '应用内临时文件夹', this.i18nRevision))
          }.width('100%').padding(AppSpace.xs).borderRadius(AppRadius.lg).backgroundColor(this.pal().surface)

          AppFormField({
            label: t('rdp.sharedfolder.name_label', undefined, '在 Windows 上的名称', this.i18nRevision),
            value: this.remoteName,
            placeholder: this.effectiveName(),
            helper: rdpShareUncPath(this.effectiveName()) + ' · ' +
              t('rdp.sharedfolder.name_helper', undefined, '最多 7 个字符，只能用英文字母、数字、_ 和 -', this.i18nRevision),
            maxLength: 7,
            onChange: (value: string): void => { this.remoteName = value; this.publish(); }
          })

          if (this.canPickFolder || this.extras.length > 0) {
            this.extraFoldersGroup()
          }

          Row({ space: AppSpace.sm }) {
            SymbolGlyph($r('sys.symbol.exclamationmark_circle')).fontSize(16).fontColor([this.pal().editColor])
            Text(t('rdp.sharedfolder.risk', undefined,
              '电脑上运行的程序都能读写、删除这个文件夹里的文件，只对信任的电脑开启', this.i18nRevision))
              .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
              .fontFamily(AppConfig.fontFamily).layoutWeight(1)
          }.width('100%').alignItems(VerticalAlign.Top).padding(AppSpace.md).borderRadius(AppRadius.md)
          .backgroundColor(this.pal().warningSoft)
        }.width('100%').transition(TransitionEffect.OPACITY)
      }
    }.width('100%').margin({ bottom: AppSpace.md })
  }
}
