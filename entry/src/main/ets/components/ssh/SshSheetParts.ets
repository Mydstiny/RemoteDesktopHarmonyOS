import { AppMotion, Palette, themePalette } from '../../common/Theme';
import { AppSize, AppSpace, AppType, AppWeight } from '../../common/AppTokens';
import { SEARCH_CAPSULE_HEIGHT, SEARCH_CAPSULE_RADIUS, SEARCH_CAPSULE_TEXT, searchGlassShadow, searchGlassSheen } from '../../common/SearchBarSurface';
import { AppIconButton } from '../ui/AppIconButton';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

/** Pointer tips on SSH chrome: they wait for a resting pointer and go at once, so a sweep across the bar shows none. */
export const SSH_TIP_TIMING: TipsOptions = {
  appearingTime: 600,
  disappearingTime: 0,
  appearingTimeWithContinuousOperation: 150,
  disappearingTimeWithContinuousOperation: 0
};

@Builder
function emptyHeaderTrailing() {
}

/** The head of every SSH sheet: title, one line of context, the sheet's own actions, close. */
@Component
export struct SshSheetHeader {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop title: string = '';
  @Prop subtitle: string = '';
  @BuilderParam trailing: () => void = emptyHeaderTrailing;
  onClose: () => void = (): void => {};

  private pal(): Palette { return themePalette(this.theme, this.accent); }

  build() {
    Row({ space: AppSpace.md }) {
      Column({ space: AppSpace.xxs }) {
        Text(this.title).fontSize(AppType.title3.size).fontWeight(AppWeight.semibold).fontColor(this.pal().text)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.subtitle.length > 0) {
          Text(this.subtitle).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
            .fontColor(this.pal().text2).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      this.trailing()
      AppIconButton({ symbol: $r('sys.symbol.xmark'),
        label: t('ssh.sshconnectionpreflightsheet.6c14bd', undefined, '关闭', this.i18nRevision),
        onTap: (): void => { this.onClose(); } })
    }
    .width('100%').constraintSize({ minHeight: AppSize.sheetHeaderMinHeight })
  }
}

/** The search capsule of an SSH sheet. */
@Component
export struct SshSheetSearch {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop text: string = '';
  @Prop placeholder: string = '';
  onChange: (value: string) => void = (_value: string): void => {};

  private pal(): Palette { return themePalette(this.theme, this.accent); }

  build() {
    Row({ space: AppSpace.sm }) {
      SymbolGlyph($r('sys.symbol.magnifyingglass')).fontSize(AppSize.iconSm).fontColor([this.pal().text3])
        .accessibilityLevel('no')
      TextInput({ text: this.text, placeholder: this.placeholder })
        .layoutWeight(1).height(SEARCH_CAPSULE_HEIGHT).fontSize(SEARCH_CAPSULE_TEXT)
        .placeholderFont({ size: SEARCH_CAPSULE_TEXT }).padding(0)
        .fontColor(this.pal().text).placeholderColor(this.pal().text3).caretColor(this.accent)
        .backgroundColor(Color.Transparent).enableAutoFill(false)
        .onChange((value: string): void => { this.onChange(value.slice(0, 256)); })
    }
    .width('100%').height(SEARCH_CAPSULE_HEIGHT)
    .padding({ left: AppSpace.lg, right: AppSpace.lg })
    .borderRadius(SEARCH_CAPSULE_RADIUS).backgroundColor(this.pal().surface)
    .linearGradient(searchGlassSheen(this.theme === 'dark')).shadow(searchGlassShadow(this.theme === 'dark'))
  }
}

/** Nothing to show: a quiet glyph and one sentence. */
@Component
export struct SshSheetEmpty {
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop symbol: Resource = $r('sys.symbol.doc');
  @Prop message: string = '';

  private pal(): Palette { return themePalette(this.theme, this.accent); }

  build() {
    Column({ space: AppSpace.md }) {
      SymbolGlyph(this.symbol).fontSize(AppSize.iconXl).fontColor([this.pal().text3]).accessibilityLevel('no')
      Text(this.message).fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
        .fontColor(this.pal().text2).textAlign(TextAlign.Center)
    }
    .width('100%').padding({ left: AppSpace.xl, right: AppSpace.xl, top: AppSpace.xxl, bottom: AppSpace.xxl })
    .transition(AppMotion.fadeTransition())
  }
}
