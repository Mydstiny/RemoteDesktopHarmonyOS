import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { Palette, themePalette } from '../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { appUiButtonFill } from '../../common/AppUiColorPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

/**
 * A labelled text input: label above, helper or error below. An error replaces the helper, turns the outline red and is
 * read out with the label. The owner keeps the value: `value` in, `onChange` out.
 */
@Component
export struct AppFormField {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop label: string = '';
  @Prop value: string = '';
  @Prop placeholder: string = '';
  /** A quiet line under the field: format, example, what happens with the value. */
  @Prop helper: string = '';
  /** Non-empty marks the field invalid and says why. */
  @Prop error: string = '';
  @Prop secure: boolean = false;
  @Prop inputType: InputType = InputType.Normal;
  @Prop isEnabled: boolean = true;
  @Prop maxLength: number = 0;
  @Prop enterKey: EnterKeyType = EnterKeyType.Done;
  @State private focused: boolean = false;
  onChange: (value: string) => void = (_value: string): void => {};
  onSubmit: () => void = (): void => {};

  private pal(): Palette { return themePalette(this.theme, this.accent); }

  private edgeColor(): string {
    if (this.error.length > 0) { return this.pal().danger; }
    return this.focused ? appUiButtonFill(this.accent) : 'rgba(0,0,0,0)';
  }

  build() {
    Column({ space: AppSpace.sm }) {
      if (this.label.length > 0) {
        Text(this.label).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontColor(this.pal().text2)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          .accessibilityLevel('no')
      }
      TextInput({ text: this.value, placeholder: this.placeholder })
        .type(this.secure ? InputType.Password : this.inputType)
        .maxLength(this.maxLength > 0 ? this.maxLength : 100000)
        .enterKeyType(this.enterKey)
        .height(AppSize.minTouchTarget).width('100%')
        .fontSize(AppType.body.size).fontColor(this.pal().text).placeholderColor(this.pal().text3)
        .caretColor(appUiButtonFill(this.accent))
        .backgroundColor(this.pal().surface).borderRadius(AppRadius.md)
        .border({ width: AppStroke.thin, color: this.edgeColor() })
        .padding({ left: AppSpace.lg, right: AppSpace.lg })
        .enabled(this.isEnabled).opacity(this.isEnabled ? 1 : 0.5)
        .focusBox({
          margin: LengthMetrics.vp(0),
          strokeColor: ColorMetrics.resourceColor('rgba(0,0,0,0)'),
          strokeWidth: LengthMetrics.vp(0)
        })
        // A description, not accessibilityText: the reader still announces what is typed and the placeholder.
        .accessibilityDescription(this.label + (this.error.length > 0 ? t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + this.error : ''))
        .onFocus((): void => { this.focused = true; })
        .onBlur((): void => { this.focused = false; })
        // TextInput also reports text the owner wrote into `value` (a load, a reset): only a real edit, a text that
        // differs from `value`, reaches the owner, so loading a form does not mark it as changed.
        .onChange((text: string): void => { if (text !== this.value) { this.onChange(text); } })
        .onSubmit((): void => { this.onSubmit(); })
      if (this.error.length > 0) {
        Row({ space: AppSpace.xs }) {
          SymbolGlyph($r('sys.symbol.exclamationmark_circle')).fontSize(AppSize.iconXs)
            .fontColor([this.pal().danger]).accessibilityLevel('no')
          Text(this.error).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
            .fontColor(this.pal().danger).layoutWeight(1)
        }.width('100%').alignItems(VerticalAlign.Top)
      } else if (this.helper.length > 0) {
        Text(this.helper).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
          .fontColor(this.pal().text3).width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
