/**
 * Toasts, confirm dialogs and sheet options, so every page reports and asks the same way.
 */
import { promptAction, UIContext } from '@kit.ArkUI';
import { Palette, currentPalette, getAccentColor } from '../../common/Theme';
import { appUiAccentInk } from '../../common/AppUiColorPolicy';
import { AppToastDuration } from '../../common/AppTokens';
import { t, tr } from '../../services/i18n/I18nService';

// ==================== Toast ====================
export enum AppToastKind {
  /** A neutral notice. */
  INFO = 0,
  /** Something the user asked for is done: 已复制, 已保存. */
  SUCCESS = 1,
  /** Something failed; the message should say why and what to do. */
  ERROR = 2
}

/**
 * How long a toast stays: a short success goes quickly, a failure stays long enough to read, and a long message
 * (over 24 characters) always gets the long duration. Latin letters count half: English says the same in about twice
 * the letters, and would otherwise hold every toast for the long duration.
 */
function toastTextWidth(message: string): number {
  let width: number = 0;
  for (let index: number = 0; index < message.length; index++) {
    width += message.charCodeAt(index) < 0x0250 ? 0.5 : 1;
  }
  return width;
}

export function appToastDuration(kind: AppToastKind, message: string): number {
  const width: number = toastTextWidth(message);
  if (kind === AppToastKind.ERROR || width > 24) { return AppToastDuration.long; }
  if (kind === AppToastKind.SUCCESS && !(width > 12)) { return AppToastDuration.short; }
  return AppToastDuration.normal;
}

/**
 * Shows a toast. Never throws: a toast that cannot show (no window yet) is dropped. `minDurationMs` keeps a long,
 * one-off warning up longer than the kind's duration (a notice that is shown once and must not be missed).
 */
export function appToast(message: string, kind: AppToastKind = AppToastKind.INFO, minDurationMs: number = 0): void {
  const localized: string = tr(message);
  if (localized.trim().length === 0) { return; }
  try {
    promptAction.showToast({ message: localized, duration: Math.max(appToastDuration(kind, localized), minDurationMs) });
  } catch (error) {
    // No window to show it in; nothing else to do.
  }
}

// ==================== Dialog ====================
export interface AppConfirmOptions {
  title: string;
  message: string;
  /** Default 确定. */
  confirmLabel?: string;
  /** Default 取消. */
  cancelLabel?: string;
  /** The confirm button is red: deletes, disconnects, overwrites. */
  destructive?: boolean;
  /**
   * The window to ask in. Pass the page's `this.getUIContext()` from a page that can run in its own window (a PC
   * session window): the global dialog opens in whichever window has focus, which may not be the one the user is in.
   */
  uiContext?: UIContext;
}

/** A dialog button drawn in the accent: text, so a dark accent is lifted to 4.5:1 in the dark theme. */
function dialogAccentText(pal: Palette): string {
  return appUiAccentInk(getAccentColor(), pal.text);
}

/** Resolves true only when the user picks the confirm button; cancel, back and tapping outside all give false. */
export function appConfirm(options: AppConfirmOptions): Promise<boolean> {
  const pal: Palette = currentPalette();
  return new Promise<boolean>((resolve: (value: boolean) => void): void => {
    try {
      const dialog: promptAction.ShowDialogOptions = {
        title: tr(options.title),
        message: tr(options.message),
        buttons: [
          { text: options.cancelLabel !== undefined ? tr(options.cancelLabel) : t('legal_about.appfeedback.4d0b46', undefined, '取消'), color: pal.text2 },
          {
            text: options.confirmLabel !== undefined ? tr(options.confirmLabel) : t('legal_about.appfeedback.f526c8', undefined, '确定'),
            color: options.destructive === true ? pal.danger : dialogAccentText(pal)
          }
        ]
      };
      const shown: Promise<promptAction.ShowDialogSuccessResponse> = options.uiContext !== undefined ?
        options.uiContext.getPromptAction().showDialog(dialog) : promptAction.showDialog(dialog);
      shown.then((result: promptAction.ShowDialogSuccessResponse): void => {
        resolve(result.index === 1);
      }).catch((): void => { resolve(false); });
    } catch (error) {
      resolve(false);
    }
  });
}

export interface AppChoiceButton {
  label: string;
  destructive?: boolean;
  /** The recommended choice, drawn in the accent. */
  primary?: boolean;
}

/**
 * A dialog with up to three choices. Resolves the index of the picked choice, or -1 when dismissed. Put the safe choice
 * (取消) first; promptAction draws buttons left to right.
 */
export function appChoose(title: string, message: string, choices: AppChoiceButton[],
  uiContext?: UIContext): Promise<number> {
  const pal: Palette = currentPalette();
  const buttons: promptAction.Button[] = choices.slice(0, 3).map((choice: AppChoiceButton): promptAction.Button => {
    const color: string = choice.destructive === true ? pal.danger :
      (choice.primary === true ? dialogAccentText(pal) : pal.text2);
    const button: promptAction.Button = { text: tr(choice.label), color: color };
    return button;
  });
  return new Promise<number>((resolve: (value: number) => void): void => {
    try {
      // A PC session window asks in its own window (see AppConfirmOptions.uiContext).
      const dialog: promptAction.ShowDialogOptions = { title: tr(title), message: tr(message), buttons: buttons };
      const shown: Promise<promptAction.ShowDialogSuccessResponse> = uiContext !== undefined ?
        uiContext.getPromptAction().showDialog(dialog) : promptAction.showDialog(dialog);
      shown.then((result: promptAction.ShowDialogSuccessResponse): void => { resolve(result.index); })
        .catch((): void => { resolve(-1); });
    } catch (error) {
      resolve(-1);
    }
  });
}

// ==================== Sheet ====================
export interface AppSheetExtras {
  /** Default LARGE. */
  height?: SheetSize | Length;
  /** A centred sheet's width on Pad/PC; default 480. */
  width?: Dimension;
  keyboardAvoidMode?: SheetKeyboardAvoidMode;
  onAppear?: () => void;
  onDisappear?: () => void;
  onWillDismiss?: (action: DismissSheetAction) => void;
}

/**
 * Options for every bindSheet: a bottom sheet with a drag bar on phones, a centred card on Pad/PC, the theme's sheet
 * colour and scrim, and no system close button (the sheet draws AppSheetHeader itself).
 */
export function appSheetOptions(pal: Palette, breakpoint: string, extras?: AppSheetExtras): SheetOptions {
  const phone: boolean = breakpoint === 'sm';
  const options: SheetOptions = {
    height: extras?.height ?? SheetSize.LARGE,
    preferType: phone ? SheetType.BOTTOM : SheetType.CENTER,
    dragBar: phone,
    showClose: false,
    backgroundColor: pal.sheetBg,
    blurStyle: BlurStyle.NONE,
    maskColor: pal.scrim
  };
  if (!phone) { options.width = extras?.width ?? 480; }
  if (extras?.keyboardAvoidMode !== undefined) { options.keyboardAvoidMode = extras.keyboardAvoidMode; }
  if (extras?.onAppear !== undefined) { options.onAppear = extras.onAppear; }
  if (extras?.onDisappear !== undefined) { options.onDisappear = extras.onDisappear; }
  if (extras?.onWillDismiss !== undefined) { options.onWillDismiss = extras.onWillDismiss; }
  return options;
}
