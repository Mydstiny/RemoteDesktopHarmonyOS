import { liquidCheckbox } from './ui/LiquidCheckbox';
import { CloudStore } from '../services/CloudStore';
import { secretFieldStateMessage } from '../services/SensitiveDataStatePolicy';
/**
 * SshKeyCard.ets — SSH 密钥卡片: a tap opens 密钥管理, the ⋯ menu copies the public key (verified when locked).
 */
import { SshKey, SshKeyType } from '../model/SshKey';
import { Palette, AppTheme, AppMotion, themePalette } from '../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../common/AppTokens';
import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { showLockGate, lockGateErrorMessage } from './LockGate';
import {
  appUiAccentInk,
  appUiAccentTextOnSurface,
  appUiButtonFill,
  appUiLayer,
  appUiOnAccentText,
  appUiSwitchOnColor
} from '../common/AppUiColorPolicy';
import { sshKeyTypePending, sshPublicKeyMissingHint } from '../services/KeyVaultFormPolicy';
import { AppToastKind, appToast } from './ui/AppFeedback';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

/** One object argument, so a @Builder row refreshes when its label or colour changes (plain values do not). */
interface SshKeyMenuRowArgs {
  symbol: Resource;
  label: string;
  danger: boolean;
  action: () => void;
}

interface SshKeyTagArgs {
  label: string;
  color: ResourceColor;
  fill: ResourceColor;
}

@Component
export struct SshKeyCard {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Prop sshKey: SshKey;
  @Prop showCheckbox: boolean = false;
  @Prop checkboxSelected: boolean = false;
  onCheckChange?: (checked: boolean) => void;
  onEdit?: () => void;
  onToggleLock?: () => void;
  onSelect?: () => void;
  onDelete?: () => void;
  @StorageLink('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @StorageProp('currentBreakpoint') breakpoint: string = 'sm';
  @State menuVisible: boolean = false;
  @State private hovered: boolean = false;
  @State private pressed: boolean = false;

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private font(): string { return AppTheme.fontFamily; }

  private typeLabel(kt: SshKeyType): string {
    if (kt === SshKeyType.RSA) { return 'RSA'; }
    if (kt === SshKeyType.ED25519) { return 'ED'; }
    if (kt === SshKeyType.ECDSA) { return 'EC'; }
    return 'KEY';
  }

  /** 缩略指纹: 前8字符 + ... + 后8字符 */
  private shortFingerprint(): string {
    const fp: string = this.sshKey.fingerprint;
    if (fp.length <= 24) { return fp; }
    const prefix: string = fp.substring(0, 10);
    const suffix: string = fp.substring(fp.length - 8);
    return prefix + '…' + suffix;
  }

  private typePending(): boolean {
    return sshKeyTypePending(this.sshKey.privateKey, this.sshKey.publicKey);
  }

  /** A key saved with a passphrase before its public key could be derived has none to copy. */
  private publicKeyMissing(): boolean {
    return this.sshKey.publicKey === '' && this.sshKey.privateKey !== '' && !this.sshKey.isLegacyFormat();
  }

  private async copyPublicKey(): Promise<void> {
    if (this.publicKeyMissing()) {
      appToast(sshPublicKeyMissingHint(), AppToastKind.ERROR, 3200);
      return;
    }
    // 锁定状态需先验证身份
    if (this.sshKey.locked) {
      const r = await showLockGate(this.sshKey.label, 'biometric');
      if (!r.ok) {
        const msg: string = lockGateErrorMessage(r);
        if (msg !== '') { appToast(msg, AppToastKind.ERROR); }
        return;
      }
    }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.sshKey.publicKey);
      pasteboard.getSystemPasteboard().setDataSync(data);
      appToast(t('ssh.sshkeycard.3a2a3b', undefined, '公钥已复制', this.i18nRevision), AppToastKind.SUCCESS);
    } catch (err) {
      appToast(t('ssh.sshkeycard.f2c6b5', undefined, '复制失败', this.i18nRevision), AppToastKind.ERROR);
    }
  }

  /** The type tile and the gap after it follow the home host cards: 42vp on a phone, 46vp from md up. */
  private tileSize(): number { return this.breakpoint === 'sm' ? 42 : 46; }

  /** The card fill: the selection tint and the pointer overlays are laid over the card colour, never replace it. */
  private cardFill(): string {
    const base: string = this.showCheckbox && this.checkboxSelected ?
      appUiLayer(this.pal().card, this.pal().primarySoft) : this.pal().card;
    if (this.pressed) { return appUiLayer(base, this.pal().pressedOverlay); }
    return this.hovered ? appUiLayer(base, this.pal().hoverOverlay) : base;
  }

  private cardSelected(): boolean { return this.showCheckbox && this.checkboxSelected; }

  private onCardTouch(event: TouchEvent): void {
    if (event.type === TouchType.Down) { this.pressed = true; }
    if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressed = false; }
  }

  private onCardTap(): void {
    // In multi-select a tap selects; it does not copy or ask for verification.
    if (this.showCheckbox) {
      if (this.onCheckChange) { this.onCheckChange(!this.checkboxSelected); }
      return;
    }
    // A tap opens 密钥管理; copying the public key lives in the ⋯ menu.
    if (this.onEdit) { this.onEdit(); }
  }

  private closeMenuThen(action: () => void): void {
    animateTo(AppMotion.ease(AppMotion.quick), (): void => { this.menuVisible = false; });
    action();
  }

  private sshKeyMenuWidth(): number {
    const labels: string[] = [t('ssh.sshkeycard.4989b5', undefined, '管理', this.i18nRevision), t('ssh.sshkeycard.310bba', undefined, '复制公钥', this.i18nRevision), this.sshKey.locked ? t('ssh.sshkeycard.eb7cf7', undefined, '解锁', this.i18nRevision) : t('ssh.sshkeycard.c640b9', undefined, '上锁', this.i18nRevision), t('ssh.sshkeycard.83c680', undefined, '多选', this.i18nRevision), t('ssh.sshkeycard.3755f5', undefined, '删除', this.i18nRevision)];
    let longestTextVp: number = 0;
    const uiContext = this.getUIContext();
    labels.forEach((label: string): void => {
      const measuredPx: number = uiContext.getMeasureUtils().measureText({
        textContent: label,
        fontSize: AppType.body.size,
        fontFamily: this.font()
      });
      longestTextVp = Math.max(longestTextVp, uiContext.px2vp(measuredPx));
    });
    // Popup shell padding (2 × 4) + row padding (2 × 12) + 16vp icon + 8vp text gap, and a little room for font scaling.
    return Math.ceil(longestTextVp + 72);
  }

  @Builder sshKeyMenuRow($$: SshKeyMenuRowArgs) {
    Row({ space: AppSpace.md }) {
      SymbolGlyph($$.symbol).fontSize(AppSize.iconSm).fontColor([$$.danger ? this.pal().danger : this.pal().text])
        .accessibilityLevel('no')
      Text($$.label).fontSize(AppType.body.size).fontColor($$.danger ? this.pal().danger : this.pal().text)
        .fontFamily(this.font()).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .maxFontScale(AppType.denseMaxFontScale)
    }
    .width('100%').constraintSize({ minHeight: AppSize.minTouchTarget })
    .padding({ left: AppSpace.lg, right: AppSpace.lg })
    .borderRadius(AppRadius.sm)
    .stateStyles({
      pressed: { .backgroundColor(this.pal().pressedOverlay) },
      normal: { .backgroundColor(Color.Transparent) }
    })
    .hoverEffect(HoverEffect.Highlight)
    .focusable(true)
    .focusBox({
      margin: LengthMetrics.vp(-AppStroke.focus),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    })
    .accessibilityGroup(true)
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilityText($$.label)
    .onClick((): void => { this.closeMenuThen($$.action); })
  }

  @Builder sshKeyMenuBuilder() {
    Column() {
      this.sshKeyMenuRow({ symbol: $r('sys.symbol.square_and_pencil'), label: t('ssh.sshkeycard.4989b5', undefined, '管理', this.i18nRevision), danger: false,
        action: (): void => { if (this.onEdit) { this.onEdit(); } } })
      // A tap opens 密钥管理, so copying lives here.
      this.sshKeyMenuRow({ symbol: $r('sys.symbol.key_fill'), label: t('ssh.sshkeycard.310bba', undefined, '复制公钥', this.i18nRevision), danger: false,
        action: (): void => { void this.copyPublicKey(); } })
      this.sshKeyMenuRow({ symbol: this.sshKey.locked ? $r('sys.symbol.lock_open') : $r('sys.symbol.ohos_lock'),
        label: this.sshKey.locked ? t('ssh.sshkeycard.eb7cf7', undefined, '解锁', this.i18nRevision) : t('ssh.sshkeycard.c640b9', undefined, '上锁', this.i18nRevision), danger: false,
        action: (): void => { if (this.onToggleLock) { this.onToggleLock(); } } })

      Divider().strokeWidth(AppStroke.hairline).color(this.pal().cardBorder).width('100%')
        .margin({ top: AppSpace.xs, bottom: AppSpace.xs })

      this.sshKeyMenuRow({ symbol: $r('sys.symbol.list_bullet'), label: t('ssh.sshkeycard.83c680', undefined, '多选', this.i18nRevision), danger: false,
        action: (): void => { if (this.onSelect) { this.onSelect(); } } })
      this.sshKeyMenuRow({ symbol: $r('sys.symbol.ohos_trash'), label: t('ssh.sshkeycard.3755f5', undefined, '删除', this.i18nRevision), danger: true,
        action: (): void => { if (this.onDelete) { this.onDelete(); } } })
    }
    .width('100%').padding(AppSpace.xs).borderRadius(AppRadius.lg)
    .transition(AppMotion.fadeScaleTransition())
  }

  /** A small status tag in the third line. */
  @Builder keyTag($$: SshKeyTagArgs) {
    Text($$.label)
      .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).maxFontScale(AppType.denseMaxFontScale)
      .fontColor($$.color).fontFamily(this.font()).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      .padding({ left: AppSpace.sm, right: AppSpace.sm, top: AppSpace.xxs, bottom: AppSpace.xxs })
      .borderRadius(AppRadius.xs).backgroundColor($$.fill)
      .margin({ right: AppSpace.xs, top: AppSpace.xxs })
  }

  /** What the screen reader says for the card: name, type and state. */
  private cardA11yText(): string {
    const parts: string[] = [this.sshKey.label,
      this.typePending() ? t('ssh.sshkeycard.cb4be1', undefined, '类型待识别', this.i18nRevision) : SshKey.typeLabel(this.sshKey.keyType)];
    if (this.sshKey.locked) { parts.push(t('ssh.sshkeycard.3cc7a5', undefined, '已锁定', this.i18nRevision)); }
    if (this.sshKey.privateKeyEncrypted) { parts.push(t('ssh.sshkeycard.c51f0d', undefined, '加密', this.i18nRevision)); }
    if (this.publicKeyMissing()) { parts.push(t('ssh.sshkeycard.81453f', undefined, '公钥未生成', this.i18nRevision)); }
    return parts.join(t('common.punct.comma_sep', undefined, '，', this.i18nRevision));
  }

  build() {
    Row() {
      if (this.showCheckbox) {
        Checkbox()
          .select(this.checkboxSelected)
          .contentModifier(liquidCheckbox(appUiSwitchOnColor(this.accentColor, this.pal().text)))
          .margin({ right: AppSpace.md })
          .onChange((v: boolean) => { if (this.onCheckChange) { this.onCheckChange(v); } })
      }

      Row() {
        // 密钥类型: the same rounded-square tile as the home host cards; a key whose type is not known yet is grey.
        Column() {
          Text(this.typePending() ? 'KEY' : this.typeLabel(this.sshKey.keyType))
            .fontSize(this.breakpoint === 'sm' ? AppType.callout.size : AppType.headline.size)
            .maxFontScale(AppType.denseMaxFontScale).fontWeight(AppWeight.bold).fontFamily(this.font())
            .fontColor(this.typePending() ? this.pal().text3 : appUiOnAccentText(this.accentColor))
            .textAlign(TextAlign.Center).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width(this.tileSize()).height(this.tileSize())
        .borderRadius(AppRadius.lg)
        .backgroundColor(this.typePending() ? this.pal().surface : appUiButtonFill(this.accentColor))
        .justifyContent(FlexAlign.Center)
        .margin({ right: this.breakpoint === 'sm' ? AppSpace.md + 2 : AppSpace.lg })
        .accessibilityLevel('no')

        // 信息区
        Column() {
          // 第一行: 名称 + 标签
          Row() {
            Text(this.sshKey.label)
              .fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight)
              .fontWeight(AppWeight.medium).fontFamily(this.font())
              .fontColor(this.pal().text).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            if (this.sshKey.isLegacyFormat()) {
              Text(t('ssh.sshkeycard.b12cb4', undefined, '旧格式', this.i18nRevision))
                .fontSize(AppType.caption.size).maxFontScale(AppType.denseMaxFontScale)
                .fontColor(this.pal().warning).fontFamily(this.font())
                .padding({ left: AppSpace.sm, right: AppSpace.sm, top: AppSpace.xxs, bottom: AppSpace.xxs })
                .borderRadius(AppRadius.xs).backgroundColor(this.pal().warningSoft)
                .margin({ left: AppSpace.xs })
            }
            if (this.sshKey.locked) {
              SymbolGlyph($r('sys.symbol.ohos_lock'))
                .fontSize(AppSize.iconXs).fontColor([appUiAccentInk(this.accentColor, this.pal().text)])
                .margin({ left: AppSpace.xs })
            }
          }.width('100%')

          // 第二行: 指纹 (始终显示, 用于识别密钥)
          if (this.sshKey.fingerprint !== '') {
            Text(this.shortFingerprint())
              .fontSize(AppType.caption.size).maxFontScale(AppType.denseMaxFontScale)
              .fontColor(this.pal().text3).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              .fontFamily('monospace').margin({ top: AppSpace.xxs })
          }

          // 第三行: 附加信息
          Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
            this.keyTag({ label: this.typePending() ? t('ssh.sshkeycard.cb4be1', undefined, '类型待识别', this.i18nRevision) : SshKey.typeLabel(this.sshKey.keyType),
              color: appUiAccentTextOnSurface(this.accentColor, this.pal().text2), fill: this.pal().primarySoft })
            if (this.sshKey.privateKeyEncrypted) {
              this.keyTag({ label: t('ssh.sshkeycard.c51f0d', undefined, '加密', this.i18nRevision), color: this.pal().text2, fill: this.pal().surface })
            }
            // Empty while the master password is locked, or after a forgotten-
            // password reset cleared it (re-import the private key).
            if (this.publicKeyMissing()) {
              Text(t('ssh.sshkeycard.81453f', undefined, '公钥未生成', this.i18nRevision))
                .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
                .maxFontScale(AppType.denseMaxFontScale).fontColor(this.pal().warning).fontFamily(this.font())
                .padding({ left: AppSpace.sm, right: AppSpace.sm, top: AppSpace.xxs, bottom: AppSpace.xxs })
                .borderRadius(AppRadius.xs).backgroundColor(this.pal().warningSoft)
                .margin({ right: AppSpace.xs, top: AppSpace.xxs })
            }
            if (this.sshKey.privateKey.length === 0) {
              this.keyTag({ label: secretFieldStateMessage(CloudStore.getInstance().secretFieldState(
                'sshkeys', this.sshKey.id, 'privatekey'), t('ssh.sshkeycard.d45209', undefined, '私钥', this.i18nRevision)) || t('ssh.sshkeycard.543c44', undefined, '私钥不可用', this.i18nRevision), color: this.pal().warning,
                fill: this.pal().warningSoft })
            }
            if (this.sshKey.locked) {
              this.keyTag({ label: t('ssh.sshkeycard.3cc7a5', undefined, '已锁定', this.i18nRevision), color: this.pal().warning, fill: this.pal().warningSoft })
            }
            if (this.sshKey.comment !== '' && !this.sshKey.locked) {
              Text(this.sshKey.comment)
                .fontSize(AppType.caption.size).maxFontScale(AppType.denseMaxFontScale)
                .fontColor(this.pal().text3).fontFamily(this.font()).maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis }).margin({ top: AppSpace.xxs })
            }
          }.width('100%').margin({ top: AppSpace.xxs })
        }
        .alignItems(HorizontalAlign.Start).layoutWeight(1)
      }
      .layoutWeight(1)
      .focusable(true)
      .focusBox({
        margin: LengthMetrics.vp(AppStroke.focus),
        strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
        strokeWidth: LengthMetrics.vp(AppStroke.focus)
      })
      .accessibilityGroup(true)
      .accessibilityRole(this.showCheckbox ? AccessibilityRoleType.CHECKBOX : AccessibilityRoleType.BUTTON)
      .accessibilityChecked(this.showCheckbox && this.checkboxSelected)
      .accessibilityText(this.cardA11yText())
      .accessibilityDescription(this.showCheckbox ? '' : t('ssh.sshkeycard.89c80c', undefined, '打开密钥管理', this.i18nRevision))
      .onTouch((event: TouchEvent): void => { this.onCardTouch(event); })
      .onClick((): void => { this.onCardTap(); })

      // 省略号按钮 → 弹出操作菜单 (every device; swiping still works on phones and tablets)
      if (!this.showCheckbox) {
        Button() {
          SymbolGlyph($r('sys.symbol.dot_grid_2x2')).fontSize(AppSize.iconMd).fontColor([this.pal().text])
            .accessibilityLevel('no')
        }
        .width(AppSize.controlMd).height(AppSize.controlMd).borderRadius(AppRadius.full).padding(0)
        .backgroundColor(this.pal().surface)
        .hoverEffect(HoverEffect.Highlight)
        .responseRegion({ x: -AppSpace.xxs, y: -AppSpace.xxs, width: AppSize.minTouchTarget,
          height: AppSize.minTouchTarget })
        .focusBox({
          margin: LengthMetrics.vp(AppStroke.focus),
          strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
          strokeWidth: LengthMetrics.vp(AppStroke.focus)
        })
        .accessibilityText(t('ssh.sshkeycard.77836d', undefined, '更多操作', this.i18nRevision))
        .margin({ left: AppSpace.sm })
        .bindPopup(this.menuVisible, {
          builder: this.sshKeyMenuBuilder(),
          placement: Placement.BottomRight,
          enableArrow: true,
          popupColor: this.pal().card,
          width: this.sshKeyMenuWidth(),
          onStateChange: (e: Object) => {
            const ev: Record<string, boolean> = e as Record<string, boolean>;
            if (!ev['isVisible']) { this.menuVisible = false; }
          }
        })
        .onClick(() => {
          animateTo(AppMotion.ease(AppMotion.quick), () => { this.menuVisible = !this.menuVisible; });
        })
      }
    }
    .width('100%')
    .constraintSize({ minHeight: this.breakpoint === 'sm' ? 66 : 80 })
    .padding(this.breakpoint === 'sm' ? AppSpace.lg : AppSpace.xl)
    .borderRadius(AppRadius.xl).backgroundColor(this.cardFill())
    .backgroundBlurStyle(BlurStyle.Regular)
    .border({
      width: this.cardSelected() ? AppStroke.thin : AppStroke.hairline,
      color: this.cardSelected() ? appUiButtonFill(this.accentColor) : this.pal().cardBorder,
      style: BorderStyle.Solid
    })
    .scale(this.pressed ? { x: 0.98, y: 0.98 } : { x: 1, y: 1 })
    .animation(AppMotion.spring(AppMotion.springSnappy()))
    .onHover((hovering: boolean): void => { this.hovered = hovering; })
  }
}
