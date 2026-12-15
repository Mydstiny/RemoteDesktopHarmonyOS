/**
 * ColorPickerSheet.ets v2 — 二维色彩空间 + 灰阶合并面板 + 预设色系
 */
import { liquidSlider } from './ui/LiquidSlider';
import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { AppMotion, COLOR_PRESETS, ColorPreset, Palette, themePalette } from '../common/Theme';
import { preferences } from '@kit.ArkData';
import { CloudStore } from '../services/CloudStore';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../common/AppTokens';
import { appUiButtonFill, appUiLayer, appUiOnAccentText } from '../common/AppUiColorPolicy';
import { AppSheetHeader } from './AppSheetHeader';
import { SlidingSegment } from './SlidingSegment';
import { AppFormField } from './ui/AppFormField';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

/** The colour plane's pick dot and the hue handle: large enough to see under a finger. */
const PICK_DOT: number = 22;
/** The colour plane's height. */
const PLANE_HEIGHT: number = 180;
/** The hue track's height (the handle is drawn a little larger than it). */
const HUE_TRACK: number = 28;
/** Width of the 预设色系 / 自定义 segment. */
const TAB_SEGMENT_WIDTH: number = 200;
/** Height of the preset grid, which scrolls inside the sheet. */
const PRESET_GRID_HEIGHT: number = 260;

@Component
export struct ColorPickerSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageLink('currentTheme') theme: string = 'light';
  @StorageLink('accentColor') accentColor: string = '#007DFF';
  @State selectedHex: string = '#007DFF';
  @State hue: number = 211;
  @State sat: number = 100;
  @State bri: number = 100;
  @State gray: number = 128;
  @State activeTab: number = 0;
  /** What the HEX field shows: follows the colour, or what is being typed until it is a valid colour. */
  @State hexDraft: string = '#007DFF';
  @State hexError: string = '';
  @State private hoveredHex: string = '-';
  @State private pressedHex: string = '-';
  private colorPlaneWidth: number = 0;
  private colorPlaneHeight: number = 0;
  private hueTrackWidth: number = 0;
  onColorChange?: (hex: string) => void;
  onClose: () => void = (): void => {};

  aboutToAppear(): void {
    this.selectedHex = this.accentColor;
    this.hexDraft = this.selectedHex;
    const rgb: number[] = this.hexToRgb(this.selectedHex);
    const hsv: number[] = this.rgbToHsv(rgb[0], rgb[1], rgb[2]);
    this.hue = hsv[0];
    this.sat = hsv[1];
    this.bri = hsv[2];
    this.gray = Math.round((rgb[0] + rgb[1] + rgb[2]) / 3);
  }

  private pal(): Palette {
    const accent: string = this.accentColor;
    return themePalette(this.theme, accent);
  }

  private focusRing(): FocusBoxStyle {
    return {
      margin: LengthMetrics.vp(AppStroke.focus),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    };
  }

  private presetFill(hex: string): string {
    if (this.pressedHex === hex) { return appUiLayer('rgba(0,0,0,0)', this.pal().pressedOverlay); }
    if (this.hoveredHex === hex) { return appUiLayer('rgba(0,0,0,0)', this.pal().hoverOverlay); }
    return 'rgba(0,0,0,0)';
  }

  /** A typed colour: `#RRGGBB` or `RRGGBB`, any case; '' when it is not one. */
  private normalizedHex(text: string): string {
    const trimmed: string = text.trim();
    const bare: string = trimmed.startsWith('#') ? trimmed.substring(1) : trimmed;
    return /^[0-9a-fA-F]{6}$/.test(bare) ? '#' + bare.toUpperCase() : '';
  }

  /** Typing only edits the draft; the colour is applied and saved (and cloud-synced) once, on submit. */
  private onHexTyped(text: string): void {
    this.hexDraft = text;
    if (this.normalizedHex(text).length > 0) { this.hexError = ''; }
  }

  private onHexSubmitted(): void {
    const hex: string = this.normalizedHex(this.hexDraft);
    if (hex.length === 0) {
      this.hexError = t('common.colorpickersheet.2f879e', undefined, '请输入 6 位十六进制色值，例如 #007DFF', this.i18nRevision);
      return;
    }
    this.hexError = '';
    this.hexDraft = hex;
    if (hex !== this.selectedHex) { this.selectPreset(hex); }
  }

  private hexToRgb(hex: string): number[] {
    const r: number = parseInt(hex.substring(1, 3), 16);
    const g: number = parseInt(hex.substring(3, 5), 16);
    const b: number = parseInt(hex.substring(5, 7), 16);
    return [r, g, b];
  }

  private rgbToHex(r: number, g: number, b: number): string {
    return '#' + [r, g, b].map((v: number): string => {
      return Math.max(0, Math.min(255, Math.round(v))).toString(16).padStart(2, '0');
    }).join('').toUpperCase();
  }

  private rgbToHsv(r: number, g: number, b: number): number[] {
    const max: number = Math.max(r, g, b) / 255;
    const min: number = Math.min(r, g, b) / 255;
    const d: number = max - min;
    let h: number = 0;
    const s: number = max === 0 ? 0 : Math.round((d / max) * 100);
    const v: number = Math.round(max * 100);
    if (d !== 0) {
      if (max === r / 255) { h = ((g - b) / 255 / d + (g < b ? 6 : 0)) * 60; }
      else if (max === g / 255) { h = ((b - r) / 255 / d + 2) * 60; }
      else { h = ((r - g) / 255 / d + 4) * 60; }
    }
    return [Math.round(h), s, v];
  }

  private hsvToRgb(h: number, s: number, v: number): number[] {
    const pct: number = v / 100;
    const spct: number = s / 100;
    const c: number = pct * spct;
    const x: number = c * (1 - Math.abs((h / 60) % 2 - 1));
    const m: number = pct - c;
    let rgb: number[] = [0, 0, 0];
    if (h < 60) { rgb = [c, x, 0]; }
    else if (h < 120) { rgb = [x, c, 0]; }
    else if (h < 180) { rgb = [0, c, x]; }
    else if (h < 240) { rgb = [0, x, c]; }
    else if (h < 300) { rgb = [x, 0, c]; }
    else { rgb = [c, 0, x]; }
    return [Math.round((rgb[0] + m) * 255), Math.round((rgb[1] + m) * 255), Math.round((rgb[2] + m) * 255)];
  }

  private persistAccent(hex: string): void {
    try {
      const prefs = preferences.getPreferencesSync(getContext(this), { name: 'RemoteDesktopAppPrefs' });
      prefs.putSync('accentColor', hex);
      prefs.flushSync();
    } catch (_e) { /* ignore */ }
    CloudStore.getInstance().upsertUserSetting('accentColor', hex);
  }

  /** While a finger drags, the color previews live; it is saved (and cloud-synced) once, on release. */
  private applyHsvColor(h: number, s: number, b: number, persist: boolean = true): void {
    this.hue = h; this.sat = s; this.bri = b;
    const rgb: number[] = this.hsvToRgb(h, s, b);
    this.selectedHex = this.rgbToHex(rgb[0], rgb[1], rgb[2]);
    this.hexDraft = this.selectedHex; this.hexError = '';
    this.gray = Math.round((rgb[0] + rgb[1] + rgb[2]) / 3);
    this.accentColor = this.selectedHex;
    AppStorage.setOrCreate('accentColor', this.selectedHex);
    if (persist) { this.commitAccent(); }
  }

  private applyGray(persist: boolean = true): void {
    const hex: string = this.rgbToHex(this.gray, this.gray, this.gray);
    this.selectedHex = hex;
    this.hexDraft = hex; this.hexError = '';
    const rgb: number[] = this.hexToRgb(hex);
    const hsv: number[] = this.rgbToHsv(rgb[0], rgb[1], rgb[2]);
    this.hue = hsv[0]; this.sat = hsv[1]; this.bri = hsv[2];
    this.accentColor = hex;
    AppStorage.setOrCreate('accentColor', hex);
    if (persist) { this.commitAccent(); }
  }

  private commitAccent(): void {
    this.persistAccent(this.selectedHex);
    if (this.onColorChange) { this.onColorChange(this.selectedHex); }
  }

  private selectPreset(hex: string): void {
    this.selectedHex = hex;
    if (this.normalizedHex(this.hexDraft) !== hex) { this.hexDraft = hex; }
    this.hexError = '';
    const rgb: number[] = this.hexToRgb(hex);
    const hsv: number[] = this.rgbToHsv(rgb[0], rgb[1], rgb[2]);
    this.hue = hsv[0]; this.sat = hsv[1]; this.bri = hsv[2];
    this.gray = Math.round((rgb[0] + rgb[1] + rgb[2]) / 3);
    this.accentColor = hex;
    AppStorage.setOrCreate('accentColor', hex);
    this.persistAccent(hex);
    if (this.onColorChange) { this.onColorChange(hex); }
  }

  private getHueColor(): string {
    const rgb: number[] = this.hsvToRgb(this.hue, 100, 100);
    return this.rgbToHex(rgb[0], rgb[1], rgb[2]);
  }

  // 点击 2D 色板计算位置对应颜色
  private onSatBriTap(x: number, y: number, w: number, h: number, persist: boolean): void {
    if (!Number.isFinite(x) || !Number.isFinite(y) || !Number.isFinite(w) ||
      !Number.isFinite(h) || w <= 0 || h <= 0) { return; }
    const s: number = Math.round(Math.max(0, Math.min(100, (x / w) * 100)));
    const b: number = Math.round(Math.max(0, Math.min(100, 100 - (y / h) * 100)));
    this.applyHsvColor(this.hue, s, b, persist);
  }

  private onColorPlaneGesture(event: GestureEvent, persist: boolean = true): void {
    for (let index: number = 0; index < event.fingerList.length; index++) {
      const finger: FingerInfo | undefined = event.fingerList[index];
      if (finger !== undefined && finger !== null) {
        this.onSatBriTap(finger.localX, finger.localY, this.colorPlaneWidth, this.colorPlaneHeight, persist);
        return;
      }
    }
  }

  private onHueGesture(event: GestureEvent, persist: boolean = true): void {
    if (!Number.isFinite(this.hueTrackWidth) || this.hueTrackWidth <= 0) { return; }
    for (let index: number = 0; index < event.fingerList.length; index++) {
      const finger: FingerInfo | undefined = event.fingerList[index];
      if (finger !== undefined && finger !== null && Number.isFinite(finger.localX)) {
        const ratio: number = Math.max(0, Math.min(1, finger.localX / this.hueTrackWidth));
        this.applyHsvColor(Math.round(ratio * 360), this.sat, this.bri, persist);
        return;
      }
    }
  }

  build() {
    Column() {
      AppSheetHeader({ title: t('common.colorpickersheet.90b878', undefined, '主题色', this.i18nRevision), subtitle: t('common.colorpickersheet.209c4e', undefined, '拖动时实时预览，松手后保存并同步', this.i18nRevision),
        onClose: (): void => { this.onClose(); } })
      Row({ space: AppSpace.lg }) {
        Column()
          .width(AppSize.controlSm).height(AppSize.controlSm).borderRadius(AppRadius.lg)
          .backgroundColor(this.selectedHex)
          .border({ width: AppStroke.focus, color: this.pal().cardBorder, style: BorderStyle.Solid })
          .accessibilityLevel('no')
        Text(this.selectedHex).fontSize(AppType.body.size).fontFamily('monospace').fontColor(this.pal().text)
          .layoutWeight(1).accessibilityText(t('common.colorpickersheet.5b0e8c', undefined, '当前主题色 ', this.i18nRevision) + this.selectedHex)
        SlidingSegment({ labels: [t('common.colorpickersheet.593029', undefined, '预设色系', this.i18nRevision), t('common.colorpickersheet.c49333', undefined, '自定义', this.i18nRevision)], selected: this.activeTab, itemHeight: AppSize.controlSm,
          radius: AppRadius.sm, onSelect: (index: number): void => { this.activeTab = index; } })
          .width(TAB_SEGMENT_WIDTH)
      }.width('100%').padding({ left: AppSpace.xxxl, right: AppSpace.xxxl }).margin({ bottom: AppSpace.lg })

      if (this.activeTab === 0) {
        this.presetGrid()
      } else {
        this.customPicker()
      }
      Blank().height(AppSpace.xxxl)
    }.width('100%')
    .backgroundColor(this.pal().sheetBg).borderRadius(AppRadius.xxl)
  }

  @Builder presetGrid() {
    Grid() {
      // The key carries the chosen state so a swatch redraws its tick when the choice moves.
      ForEach(COLOR_PRESETS, (preset: ColorPreset) => {
        GridItem() {
          Column({ space: AppSpace.xs }) {
            Stack() {
              Column().width(AppSize.controlLg).height(AppSize.controlLg).borderRadius(AppRadius.xl)
                .backgroundColor(preset.hex)
                .border({ width: this.selectedHex === preset.hex ? AppStroke.focus + 1 : AppStroke.hairline,
                  color: this.selectedHex === preset.hex ? this.pal().text : this.pal().cardBorder })
              if (this.selectedHex === preset.hex) {
                SymbolGlyph($r('sys.symbol.checkmark')).fontSize(AppSize.iconMd)
                  .fontColor([appUiOnAccentText(preset.hex)]).accessibilityLevel('no')
                  .transition(AppMotion.fadeScaleTransition())
              }
            }
            .scale({ x: this.pressedHex === preset.hex ? 0.92 : 1, y: this.pressedHex === preset.hex ? 0.92 : 1 })
            .animation(AppMotion.spring(AppMotion.springSnappy()))
            Text(preset.pantone).fontSize(AppType.caption.size).fontColor(this.pal().text2).maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis }).accessibilityLevel('no')
          }
          .alignItems(HorizontalAlign.Center).width('100%')
          .padding({ top: AppSpace.xs, bottom: AppSpace.xs })
          .constraintSize({ minHeight: AppSize.minTouchTarget })
          .borderRadius(AppRadius.lg).backgroundColor(this.presetFill(preset.hex))
          .focusable(true).focusBox(this.focusRing())
          .accessibilityGroup(true)
          .accessibilityRole(AccessibilityRoleType.RADIO)
          .accessibilityChecked(this.selectedHex === preset.hex)
          .accessibilityText(preset.name + ' ' + preset.hex)
          .onHover((isHover: boolean): void => {
            if (isHover) { this.hoveredHex = preset.hex; } else if (this.hoveredHex === preset.hex) { this.hoveredHex = '-'; }
          })
          .onTouch((event: TouchEvent): void => {
            if (event.type === TouchType.Down) { this.pressedHex = preset.hex; }
            if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressedHex = '-'; }
          })
          .onClick(() => { this.selectPreset(preset.hex); })
        }
      }, (preset: ColorPreset): string => preset.hex + (this.selectedHex === preset.hex ? ':on' : ''))
    }
    .columnsTemplate('1fr 1fr 1fr 1fr').rowsGap(AppSpace.md).columnsGap(AppSpace.md)
    .width('100%').padding({ left: AppSpace.xxxl, right: AppSpace.xxxl }).height(PRESET_GRID_HEIGHT)
  }

  @Builder pickerLabel(text: string) {
    Text(text).fontSize(AppType.caption.size).fontColor(this.pal().text2).fontWeight(AppWeight.medium)
  }

  @Builder customPicker() {
    Column() {
      // ===== 二维色板 (Saturation × Brightness) =====
      Row() { this.pickerLabel(t('common.colorpickersheet.37df44', undefined, '色板', this.i18nRevision)) }.width('100%').margin({ bottom: AppSpace.sm })
      Stack() {
        // 背景：纯色 hue
        Column()
          .width('100%').height('100%')
          .borderRadius(AppRadius.lg)
          .backgroundColor(this.getHueColor())
        // 白→透明 水平渐变 (饱和度)
        Column()
          .width('100%').height('100%')
          .borderRadius(AppRadius.lg)
          .linearGradient({ direction: GradientDirection.Right, colors: [['#FFFFFF', 0], ['rgba(255,255,255,0)', 1]] })
        // 透明→黑 垂直渐变 (亮度)
        Column()
          .width('100%').height('100%')
          .borderRadius(AppRadius.lg)
          .linearGradient({ direction: GradientDirection.Bottom, colors: [['rgba(0,0,0,0)', 0], ['#000000', 1]] })
        // 选取指示点：白圈在任何底色上都看得见
        Column()
          .width(PICK_DOT).height(PICK_DOT).borderRadius(PICK_DOT / 2)
          .backgroundColor(this.selectedHex)
          .border({ width: AppStroke.focus + 1, color: '#FFFFFF', style: BorderStyle.Solid })
          .shadow({ radius: 4, color: 'rgba(0,0,0,0.3)' })
          .position({ x: `${this.sat}%`.toString(), y: `${100 - this.bri}%` })
          .translate({ x: '-50%', y: '-50%' })
          .hitTestBehavior(HitTestMode.Transparent)
      }
      .width('100%').height(PLANE_HEIGHT).borderRadius(AppRadius.lg)
      .accessibilityText(t('common.colorpickersheet.1e92b9', undefined, '色板，饱和度 ', this.i18nRevision) + this.sat + t('common.colorpickersheet.902874', undefined, '%，亮度 ', this.i18nRevision) + this.bri + '%')
      .onAreaChange((_oldArea: Area, newArea: Area): void => {
        this.colorPlaneWidth = Number(newArea.width);
        this.colorPlaneHeight = Number(newArea.height);
      })
      .gesture(
        GestureGroup(GestureMode.Parallel,
          PanGesture({ direction: PanDirection.All, distance: 5 })
            .onActionStart((event: GestureEvent) => {
              this.onColorPlaneGesture(event, false);
            })
            .onActionUpdate((event: GestureEvent) => {
              this.onColorPlaneGesture(event, false);
            })
            .onActionEnd((): void => { this.commitAccent(); })
            .onActionCancel((): void => { this.commitAccent(); }),
          TapGesture({ count: 1 })
            .onAction((event: GestureEvent) => {
              this.onColorPlaneGesture(event);
            })
        )
      )
      .margin({ bottom: AppSpace.xl })

      // ===== 色相滑块 (彩虹条 + 把手) =====
      Row() {
        Row() { this.pickerLabel(t('common.colorpickersheet.59b009', undefined, '色相', this.i18nRevision)) }.width(AppSize.controlMd)
        Stack({ alignContent: Alignment.Start }) {
          Column()
            .width('100%').height(HUE_TRACK).borderRadius(HUE_TRACK / 2)
            .linearGradient({
              direction: GradientDirection.Right,
              colors: [
                ['#FF0000',0], ['#FFFF00',0.17], ['#00FF00',0.33],
                ['#00FFFF',0.5], ['#0000FF',0.67], ['#FF00FF',0.83], ['#FF0000',1]
              ]
            })
          Column()
            .width(PICK_DOT + AppSpace.xs).height(PICK_DOT + AppSpace.xs).borderRadius((PICK_DOT + AppSpace.xs) / 2)
            .backgroundColor(this.getHueColor())
            .border({ width: AppStroke.focus + 1, color: '#FFFFFF', style: BorderStyle.Solid })
            .shadow({ radius: 4, color: 'rgba(0,0,0,0.3)' })
            .position({ x: `${Math.round(this.hue / 360 * 100)}%`, y: '50%' })
            .translate({ x: '-50%', y: '-50%' })
            .hitTestBehavior(HitTestMode.Transparent)
        }
        .layoutWeight(1).height(AppSize.minTouchTarget)
        .margin({ left: AppSpace.md, right: AppSpace.md })
        .accessibilityText(t('common.colorpickersheet.d2d601', undefined, '色相 ', this.i18nRevision) + this.hue + '°')
        .onAreaChange((_oldArea: Area, newArea: Area): void => {
          this.hueTrackWidth = Number(newArea.width);
        })
        .gesture(
          GestureGroup(GestureMode.Parallel,
            PanGesture({ direction: PanDirection.Horizontal, distance: 5 })
              .onActionStart((event: GestureEvent) => {
                this.onHueGesture(event, false);
              })
              .onActionUpdate((event: GestureEvent) => {
                this.onHueGesture(event, false);
              })
              .onActionEnd((): void => { this.commitAccent(); })
              .onActionCancel((): void => { this.commitAccent(); }),
            TapGesture({ count: 1 })
              .onAction((event: GestureEvent) => {
                this.onHueGesture(event);
              })
          )
        )
      }.width('100%').margin({ bottom: AppSpace.md })

      // ===== 灰阶滑块 (不重置 RGB) =====
      Row() {
        Row() { this.pickerLabel(t('common.colorpickersheet.c5cd77', undefined, '灰阶', this.i18nRevision)) }.width(AppSize.controlMd)
        Slider({ style: SliderStyle.OutSet, value: this.gray, min: 0, max: 255, step: 1 })
          .layoutWeight(1).margin({ left: AppSpace.md, right: AppSpace.md })
          .contentModifier(liquidSlider(this.selectedHex))
          .accessibilityText(t('common.colorpickersheet.c5cd77', undefined, '灰阶', this.i18nRevision))
          .onChange((value: number, mode: SliderChangeMode) => {
            this.gray = value;
            this.applyGray(mode === SliderChangeMode.End || mode === SliderChangeMode.Click);
          })
      }.width('100%').height(AppSize.minTouchTarget).margin({ bottom: AppSpace.lg })

      // 色值：可直接输入 HEX
      Row({ space: AppSpace.lg }) {
        Column() {
          AppFormField({ label: 'HEX', value: this.hexDraft, placeholder: '#007DFF', error: this.hexError,
            maxLength: 7, onChange: (text: string): void => { this.onHexTyped(text); },
            onSubmit: (): void => { this.onHexSubmitted(); } })
        }.layoutWeight(1)
        Text(`H:${this.hue}° S:${this.sat}% B:${this.bri}%`)
          .fontSize(AppType.caption.size).fontColor(this.pal().text2).margin({ top: AppSpace.xxl })
      }.width('100%').alignItems(VerticalAlign.Top)
    }.width('100%').padding({ left: AppSpace.xxxl, right: AppSpace.xxxl })
  }
}
