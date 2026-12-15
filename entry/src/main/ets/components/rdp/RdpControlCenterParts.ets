import { AppTheme, Palette } from '../../common/Theme';
import { SessionGlassTone, sessionGlass, sessionGlassPalette } from '../../common/SessionGlass';
import {
  RDP_SESSION_CONTROL_ACCENT,
  RDP_SESSION_CONTROL_ACCENT_SOFT
} from '../../services/RdpSessionSidebarPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';
import { HostScopeDot, HostScopeItemArea } from '../hostsession/HostScopeDot';
import { HostScopeGroupHeader } from '../hostsession/HostScopeGroupHeader';
import { RdpHostScopeCard, rdpHostScopeCardOverridden } from '../../services/hostsession/RdpHostScopePanelPolicy';
import { liquidSwitch } from '../ui/LiquidSwitch';

/**
 * The RDP 控制中心's rows and chips. They are components, not @Builder methods: a @Builder called with several
 * arguments receives them by value, so a choice made while the panel stayed open changed the session but kept the
 * old tick, switch and text until the panel was reopened. @Prop keeps every one of them bound to the live value.
 */
@Component
export struct RdpChoiceChip {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') glassTheme: string = 'light';
  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop label: string = '';
  @Prop selected: boolean = false;
  onSelect: () => void = (): void => {};

  private pal(): Palette { return sessionGlassPalette(this.accentColor, this.gt().dark); }

  build() {
    Button(this.selected ? '✓ ' + this.label : this.label).height(34).fontSize(11).borderRadius(10)
      .padding({ left: 8, right: 8 })
      .fontColor(this.selected ? Color.White : this.pal().text2)
      .backgroundColor(this.selected ? RDP_SESSION_CONTROL_ACCENT : this.pal().surface)
      .accessibilityText(this.label + (this.selected ? t('rdp.rdpcontrolcenterparts.b4f8be', undefined, '，已选择', this.i18nRevision) : ''))
      .accessibilitySelected(this.selected)
      .onClick((): void => { this.onSelect(); })
  }
}

@Component
export struct RdpToggleRow {
  @StorageProp('currentTheme') glassTheme: string = 'light';
  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop title: string = '';
  @Prop detail: string = '';
  @Prop value: boolean = false;
  /** Host-follow settings: this host set the row on its own (dot after the title, long press / right click menu). */
  @Prop scopeOverridden: boolean = false;
  @Prop scopeCanApplyAll: boolean = false;
  @Prop scopeOwnerId: string = 'RdpToggleRow';
  onToggle: (enabled: boolean) => void = (_enabled: boolean): void => {};
  onScopeApplyAll: () => void = (): void => {};
  onScopeFollowGlobal: () => void = (): void => {};

  private pal(): Palette { return sessionGlassPalette(this.accentColor, this.gt().dark); }

  build() {
    HostScopeItemArea({
      overridden: this.scopeOverridden,
      canApplyAll: this.scopeCanApplyAll,
      menuOwnerId: this.scopeOwnerId,
      onApplyAll: (): void => { this.onScopeApplyAll(); },
      onFollowGlobal: (): void => { this.onScopeFollowGlobal(); }
    }) {
    Row() {
      Column() {
        Row() {
          Text(this.title).fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.pal().text)
            .fontFamily(AppTheme.fontFamily).flexShrink(1)
          HostScopeDot({
            visible: this.scopeOverridden,
            canApplyAll: this.scopeCanApplyAll,
            dark: this.gt().dark,
            accentColor: this.accentColor,
            menuOwnerId: this.scopeOwnerId,
            onApplyAll: (): void => { this.onScopeApplyAll(); },
            onFollowGlobal: (): void => { this.onScopeFollowGlobal(); }
          })
        }.alignItems(VerticalAlign.Center)
        Text(this.detail).fontSize(11).fontColor(this.pal().text3).fontFamily(AppTheme.fontFamily)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).margin({ top: 2 })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: this.value })
        .contentModifier(liquidSwitch(RDP_SESSION_CONTROL_ACCENT))
        .selectedColor(RDP_SESSION_CONTROL_ACCENT)
        // Forward the target; the state owner is the single source of truth and handles a duplicate request.
        .onChange((next: boolean): void => { this.onToggle(next); })
    }.width('100%').constraintSize({ minHeight: 60 }).padding({ left: 12, right: 12, top: 7, bottom: 7 })
    }
  }
}

@Component
export struct RdpActionRow {
  @StorageProp('currentTheme') glassTheme: string = 'light';
  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  icon: Resource = $r('sys.symbol.keyboard');
  @Prop title: string = '';
  @Prop detail: string = '';
  @Prop dangerous: boolean = false;
  onAction: () => void = (): void => {};

  private pal(): Palette { return sessionGlassPalette(this.accentColor, this.gt().dark); }

  build() {
    Row() {
      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph(this.icon).fontSize(18).fontColor([this.dangerous ? this.pal().danger : this.pal().text])
      }.width(38).height(38).borderRadius(11).backgroundColor(this.pal().surface)
      Column() {
        Text(this.title).fontSize(14).fontWeight(FontWeight.Medium)
          .fontColor(this.dangerous ? this.pal().danger : this.pal().text)
          .fontFamily(AppTheme.fontFamily)
        Text(this.detail).fontSize(11).fontColor(this.pal().text3).fontFamily(AppTheme.fontFamily)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).margin({ top: 2 })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1).margin({ left: 10 })
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(14).fontColor([this.pal().text3])
    }.width('100%').constraintSize({ minHeight: 60 }).padding({ left: 10, right: 12, top: 7, bottom: 7 })
      .onClick((): void => { this.onAction(); })
  }
}

@Component
export struct RdpSectionTitle {
  @StorageProp('currentTheme') glassTheme: string = 'light';
  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop title: string = '';
  @Prop activation: string = '';
  @Prop reconnectRequired: boolean = false;

  private isReconnectActivation(): boolean {
    return this.reconnectRequired || this.activation === '重连后生效' || this.activation === 'Reconnect required';
  }

  build() {
    Row() {
      Text(this.title).fontSize(12).fontWeight(FontWeight.Medium).fontColor(this.gt().ink3)
        .fontFamily(AppTheme.fontFamily)
      if (this.activation.length > 0) {
        Text(this.activation).fontSize(9).fontColor(this.isReconnectActivation() ?
          this.gt().ink2 : RDP_SESSION_CONTROL_ACCENT)
          .padding({ left: 7, right: 7, top: 3, bottom: 3 }).borderRadius(9)
          .backgroundColor(this.isReconnectActivation() ?
            this.gt().track : RDP_SESSION_CONTROL_ACCENT_SOFT)
          .margin({ left: 8 })
      }
    }.width('100%').padding({ left: 4 }).margin({ top: 16, bottom: 6 })
  }
}

@Component
export struct RdpMetricRow {
  @StorageProp('currentTheme') glassTheme: string = 'light';
  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop label: string = '';
  @Prop value: string = '';
  /** '' : the panel's text colour. */
  @Prop color: string = '';

  build() {
    Row() {
      Text(this.label).fontSize(11).fontColor(sessionGlassPalette(this.accentColor, this.gt().dark).text2).layoutWeight(1)
      Text(this.value).fontSize(11).fontColor(this.color.length > 0 ? this.color : sessionGlassPalette(this.accentColor, this.gt().dark).text)
        .fontFamily('monospace').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.width('100%').height(22)
  }
}

/** The host-follow dot of one item (plan 2026-12-09 §5): shown while this host has its own value. */
@Component
export struct RdpScopeDot {
  @StorageProp('currentTheme') glassTheme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop itemKey: string = '';
  @Prop overridden: string[] = [];
  @Prop applyAll: string[] = [];
  onApplyAll: (keys: string[]) => void = (_keys: string[]): void => {};
  onFollowGlobal: (keys: string[]) => void = (_keys: string[]): void => {};

  build() {
    HostScopeDot({
      visible: this.overridden.indexOf(this.itemKey) >= 0,
      canApplyAll: this.applyAll.indexOf(this.itemKey) >= 0,
      dark: this.glassTheme === 'dark',
      accentColor: this.accentColor,
      menuOwnerId: 'RdpControlCenter:' + this.itemKey,
      onApplyAll: (): void => { this.onApplyAll([this.itemKey]); },
      onFollowGlobal: (): void => { this.onFollowGlobal([this.itemKey]); }
    })
  }
}

/** A section title with the 本机单独 N 项 capsule of the items on its card. */
@Component
export struct RdpScopeSectionTitle {
  @StorageProp('currentTheme') glassTheme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop card: string = 'control';
  @Prop title: string = '';
  @Prop activation: string = '';
  @Prop overridden: string[] = [];
  @Prop applyAll: string[] = [];
  onApplyAll: (keys: string[]) => void = (_keys: string[]): void => {};
  onFollowGlobal: (keys: string[]) => void = (_keys: string[]): void => {};
  onOpenSummary: () => void = (): void => {};

  private cardKeys(list: string[]): string[] {
    return rdpHostScopeCardOverridden(this.card as RdpHostScopeCard, list);
  }

  build() {
    Row() {
      RdpSectionTitle({ title: this.title, activation: this.activation }).layoutWeight(1)
      HostScopeGroupHeader({
        title: '',
        count: this.cardKeys(this.overridden).length,
        canApplyAll: this.cardKeys(this.applyAll).length > 0,
        dark: this.glassTheme === 'dark',
        accentColor: this.accentColor,
        menuOwnerId: 'RdpControlCenter:' + this.card,
        onApplyAll: (): void => { this.onApplyAll(this.cardKeys(this.applyAll)); },
        onFollowGlobal: (): void => { this.onFollowGlobal(this.cardKeys(this.overridden)); },
        onOpenSummary: (): void => { this.onOpenSummary(); }
      }).margin({ top: 10 })
    }.width('100%').alignItems(VerticalAlign.Center)
  }
}
