import { describe, it, expect } from '@ohos/hypium';
import {
  decodeSshShortcutSettings,
  defaultSshShortcutSettings,
  encodeSshShortcutSettings,
  filterSshShortcuts,
  findSshShortcutConflict,
  formatSshChord,
  isSshShortcutOverridden,
  normalizeSshChord,
  parseSshChord,
  resolveSshShortcutBindings,
  routeSshKey,
  routeSshSearchKey,
  SSH_SHORTCUT_DEFINITIONS,
  sshChordLabel,
  sshKeyBelongsToTextInput,
  sshKeyName,
  SshKeyChord,
  SshKeyContext,
  SshKeyDecision,
  SshKeyEventTracker,
  SshKeyInput,
  SshShortcutBindings,
  SshShortcutDefinition,
  sshShortcutDuplicates,
  sshShortcutOwner,
  sshShortcutPrimaryLabel,
  SshShortcutSettings,
  withoutSshShortcutOverride,
  withSshShortcutChords
} from '../main/ets/services/ssh/shortcut/SshShortcutPolicy';

const DEFAULTS: SshShortcutBindings = resolveSshShortcutBindings(defaultSshShortcutSettings());

function context(): SshKeyContext {
  return {
    modalOpen: false, searchOpen: false, terminalFocused: true, connected: true, composing: false, imeMode: false,
    fullScreenProgram: false, hasSelection: false, searchAvailable: true, paletteAvailable: true, paneWorkspace: true,
    paneCount: 2, tabCount: 3, fullscreenAvailable: true, fileTransferAvailable: true, snippetsAvailable: true,
    appearanceAvailable: true, legacyCapture: false, smartCopy: true, smartPaste: true
  };
}

function input(chord: string, repeat: boolean = false, imeStage: boolean = false): SshKeyInput {
  const parsed: SshKeyChord | null = parseSshChord(chord);
  if (parsed === null) { throw new Error('bad chord ' + chord); }
  return { code: parsed.code, ctrl: parsed.ctrl, alt: parsed.alt, shift: parsed.shift, meta: parsed.meta, repeat,
    source: 'hardware', imeStage };
}

function route(chord: string, ctx: SshKeyContext = context(), repeat: boolean = false): SshKeyDecision {
  return routeSshKey(input(chord, repeat), ctx, DEFAULTS);
}

function kindOf(chord: string, ctx: SshKeyContext = context()): string { return route(chord, ctx).kind; }
function actionOf(chord: string, ctx: SshKeyContext = context()): string {
  const decision: SshKeyDecision = route(chord, ctx);
  return decision.kind === 'action' ? decision.actionId : decision.kind;
}

export default function sshShortcutPolicyTest(): void {
  describe('SshShortcutPolicy', (): void => {
    it('every_default_key_runs_its_action_and_belongs_to_one_action', 0, (): void => {
      expect(sshShortcutDuplicates(DEFAULTS).length).assertEqual(0);
      SSH_SHORTCUT_DEFINITIONS.forEach((definition: SshShortcutDefinition): void => {
        definition.defaults.forEach((chord: string): void => {
          expect(normalizeSshChord(chord)).assertEqual(chord);
          expect(actionOf(chord)).assertEqual(definition.id);
        });
      });
    });

    it('leaves_every_shell_and_full_screen_program_key_to_the_terminal', 0, (): void => {
      const letters: string = 'ABDEFGHIJKLMNOPQRSTUWXYZ';
      for (let index: number = 0; index < letters.length; index++) {
        expect(kindOf('Ctrl+' + letters.charAt(index))).assertEqual('terminal');
        expect(kindOf('Alt+' + letters.charAt(index))).assertEqual('terminal');
      }
      ['Ctrl+C', 'Escape', 'Tab', 'Shift+Tab', 'Enter', 'Shift+Enter', 'Alt+Enter', 'Ctrl+Space', 'Backspace',
        'Alt+Backspace', 'Ctrl+Backspace', 'Up', 'Ctrl+Left', 'Alt+Left', 'Shift+Left', 'Home', 'End', 'PageUp',
        'Ctrl+PageUp', 'Alt+1', 'Ctrl+2', 'Ctrl+Slash', 'Ctrl+Backslash', 'Ctrl+BracketLeft', 'F1', 'F2', 'F3', 'F4',
        'F5', 'F6', 'Shift+F6', 'F7', 'F8', 'F9', 'F10', 'F12', 'Insert', 'Delete', 'A', 'Shift+A', 'Space']
        .forEach((chord: string): void => { expect(kindOf(chord)).assertEqual('terminal'); });
    });

    it('f11_is_full_screen_only_where_there_is_a_window_of_its_own', 0, (): void => {
      const ctx: SshKeyContext = context();
      expect(actionOf('F11', ctx)).assertEqual('view.fullscreen');
      ctx.fullscreenAvailable = false;
      expect(kindOf('F11', ctx)).assertEqual('terminal');
    });

    it('smart_copy_and_paste_keep_interrupt_and_literal_next', 0, (): void => {
      const ctx: SshKeyContext = context();
      expect(kindOf('Ctrl+C', ctx)).assertEqual('terminal');
      ctx.hasSelection = true;
      expect(actionOf('Ctrl+C', ctx)).assertEqual('clipboard.copy');
      expect(actionOf('Ctrl+V', ctx)).assertEqual('clipboard.paste');
      ctx.fullScreenProgram = true;
      expect(kindOf('Ctrl+V', ctx)).assertEqual('terminal');
      expect(actionOf('Ctrl+Shift+V', ctx)).assertEqual('clipboard.paste');
      ctx.fullScreenProgram = false;
      ctx.smartCopy = false;
      ctx.smartPaste = false;
      expect(kindOf('Ctrl+C', ctx)).assertEqual('terminal');
      expect(kindOf('Ctrl+V', ctx)).assertEqual('terminal');
      ctx.smartCopy = true;
      ctx.connected = false;
      expect(kindOf('Ctrl+C', ctx)).assertEqual('terminal');
    });

    it('scroll_keys_yield_to_full_screen_programs', 0, (): void => {
      const ctx: SshKeyContext = context();
      expect(actionOf('Shift+PageUp', ctx)).assertEqual('scroll.pageUp');
      ctx.fullScreenProgram = true;
      expect(kindOf('Shift+PageUp', ctx)).assertEqual('terminal');
      expect(kindOf('Ctrl+Shift+End', ctx)).assertEqual('terminal');
    });

    it('an_app_key_that_cannot_run_is_swallowed_with_a_reason_never_sent', 0, (): void => {
      const ctx: SshKeyContext = context();
      ctx.paneWorkspace = false;
      const split: SshKeyDecision = route('Ctrl+Shift+D', ctx);
      expect(split.kind).assertEqual('swallow');
      expect(split.reason.length > 0).assertTrue();
      ctx.tabCount = 1;
      expect(kindOf('Ctrl+Tab', ctx)).assertEqual('swallow');
      ctx.connected = false;
      ctx.fileTransferAvailable = false;
      expect(kindOf('Ctrl+Shift+S', ctx)).assertEqual('swallow');
      expect(kindOf('Ctrl+Shift+L', ctx)).assertEqual('swallow');
    });

    it('holding_a_key_repeats_only_actions_that_repeat', 0, (): void => {
      expect(route('Ctrl+Equal', context(), true).kind).assertEqual('action');
      expect(route('Ctrl+Tab', context(), true).kind).assertEqual('action');
      expect(route('Ctrl+Shift+W', context(), true).kind).assertEqual('swallow');
      expect(route('Ctrl+Shift+P', context(), true).kind).assertEqual('swallow');
      expect(route('A', context(), true).kind).assertEqual('terminal');
    });

    it('ctrl_alt_digits_select_tabs_and_alt_digits_stay_with_the_shell', 0, (): void => {
      const third: SshKeyDecision = route('Ctrl+Alt+3');
      expect(third.actionId).assertEqual('tab.select');
      expect(third.tabIndex).assertEqual(2);
      expect(kindOf('Ctrl+Alt+4')).assertEqual('swallow');
      const keypad: SshKeyInput = input('Ctrl+Alt+2');
      keypad.code = 2105;
      expect(routeSshKey(keypad, context(), DEFAULTS).tabIndex).assertEqual(1);
    });

    it('meta_never_types_into_the_shell', 0, (): void => {
      expect(actionOf('Meta+C')).assertEqual('clipboard.copy');
      expect(actionOf('Meta+V')).assertEqual('clipboard.paste');
      expect(kindOf('Meta+A')).assertEqual('swallow');
      expect(kindOf('Meta+Shift+S')).assertEqual('swallow');
    });

    it('modal_editors_and_modifier_keys_come_first', 0, (): void => {
      const ctx: SshKeyContext = context();
      ctx.modalOpen = true;
      expect(kindOf('Ctrl+Shift+F', ctx)).assertEqual('pass');
      [2045, 2047, 2072, 2074, 2076].forEach((code: number): void => {
        const modifier: SshKeyInput = input('A');
        modifier.code = code;
        expect(routeSshKey(modifier, context(), DEFAULTS).kind).assertEqual('pass');
      });
      const away: SshKeyContext = context();
      away.terminalFocused = false;
      expect(kindOf('A', away)).assertEqual('pass');
      expect(actionOf('Ctrl+Shift+P', away)).assertEqual('palette.open');
    });

    it('input_method_mode_offers_plain_keys_to_the_input_method_first', 0, (): void => {
      const ctx: SshKeyContext = context();
      ctx.imeMode = true;
      expect(routeSshKey(input('N', false, true), ctx, DEFAULTS).kind).assertEqual('pass');
      expect(routeSshKey(input('Enter', false, true), ctx, DEFAULTS).kind).assertEqual('pass');
      expect(routeSshKey(input('Backspace', false, true), ctx, DEFAULTS).kind).assertEqual('pass');
      expect(routeSshKey(input('Ctrl+Space', false, true), ctx, DEFAULTS).kind).assertEqual('pass');
      // What the input method left: text goes into the editor, the other keys to the terminal.
      expect(routeSshKey(input('N'), ctx, DEFAULTS).kind).assertEqual('pass');
      expect(routeSshKey(input('Enter'), ctx, DEFAULTS).kind).assertEqual('terminal');
      expect(routeSshKey(input('Up'), ctx, DEFAULTS).kind).assertEqual('terminal');
      expect(routeSshKey(input('Ctrl+C', false, true), ctx, DEFAULTS).kind).assertEqual('terminal');
      expect(routeSshKey(input('Ctrl+Shift+F', false, true), ctx, DEFAULTS).actionId).assertEqual('search.open');
      ctx.composing = true;
      expect(routeSshKey(input('Ctrl+C', false, true), ctx, DEFAULTS).kind).assertEqual('pass');
      const captured: SshKeyInput = input('N');
      captured.source = 'capture';
      expect(routeSshKey(captured, ctx, DEFAULTS).kind).assertEqual('terminal');
    });

    it('only_typing_keys_stay_with_the_hidden_editor_on_the_input_method_path', 0, (): void => {
      [2017, 2000, 2050, 2054, 2055, 2064, 2047, 2103, 2119].forEach((code: number): void => {
        expect(sshKeyBelongsToTextInput(code)).assertTrue();
      });
      expect(sshKeyBelongsToTextInput(2054, true)).assertFalse();
      [2049, 2070, 2012, 2068, 2071, 2081, 2083, 2090, 2101].forEach((code: number): void => {
        expect(sshKeyBelongsToTextInput(code)).assertFalse();
      });
    });

    it('legacy_keys_work_outside_the_terminal_or_with_the_profile_option', 0, (): void => {
      const away: SshKeyContext = context();
      away.terminalFocused = false;
      expect(actionOf('Ctrl+J', away)).assertEqual('palette.open');
      expect(actionOf('Ctrl+T', away)).assertEqual('tab.new');
      expect(actionOf('F6', away)).assertEqual('focus.next');
      expect(actionOf('Shift+F6', away)).assertEqual('focus.previous');
      const captured: SshKeyContext = context();
      captured.legacyCapture = true;
      expect(actionOf('Ctrl+F', captured)).assertEqual('search.open');
      expect(actionOf('Ctrl+W', captured)).assertEqual('tab.close');
      const second: SshKeyDecision = route('Alt+2', captured);
      expect(second.tabIndex).assertEqual(1);
    });

    it('search_bar_keeps_text_keys_and_runs_the_rest', 0, (): void => {
      const ctx: SshKeyContext = context();
      ctx.searchOpen = true;
      const search = (chord: string): SshKeyDecision => routeSshSearchKey(input(chord), ctx, DEFAULTS);
      expect(search('Escape').actionId).assertEqual('search.close');
      expect(search('Enter').actionId).assertEqual('search.next');
      expect(search('Shift+Enter').actionId).assertEqual('search.previous');
      expect(search('Ctrl+Shift+F').actionId).assertEqual('search.focus');
      expect(search('Ctrl+F').actionId).assertEqual('search.focus');
      expect(search('Ctrl+Tab').actionId).assertEqual('tab.next');
      expect(search('A').kind).assertEqual('pass');
      expect(search('Ctrl+V').kind).assertEqual('pass');
      expect(search('Ctrl+Shift+V').kind).assertEqual('pass');
      ctx.composing = true;
      expect(search('Enter').kind).assertEqual('pass');
    });

    it('chords_round_trip_and_use_the_main_block_for_keypad_keys', 0, (): void => {
      expect(formatSshChord({ code: 2116, ctrl: true, alt: false, shift: false, meta: false })).assertEqual('Ctrl+Equal');
      expect(formatSshChord({ code: 2119, ctrl: true, alt: false, shift: true, meta: false }))
        .assertEqual('Ctrl+Shift+Enter');
      expect(sshKeyName(2017)).assertEqual('A');
      expect(sshKeyName(2101)).assertEqual('F12');
      expect(sshChordLabel('Ctrl+Shift+BracketLeft')).assertEqual('Ctrl+Shift+[');
      expect(normalizeSshChord('Shift+Ctrl+F')).assertEqual('Ctrl+Shift+F');
      expect(normalizeSshChord('Ctrl+Nope')).assertEqual('');
      expect(normalizeSshChord('Hyper+F')).assertEqual('');
      expect(sshShortcutPrimaryLabel(DEFAULTS, 'search.open')).assertEqual('Ctrl+Shift+F');
      expect(sshShortcutPrimaryLabel(DEFAULTS, 'pane.merge')).assertEqual('');
    });

    it('conflicts_tell_apart_unusable_taken_system_and_terminal_keys', 0, (): void => {
      expect(findSshShortcutConflict(DEFAULTS, 'search.open', 'A').level).assertEqual('invalid');
      expect(findSshShortcutConflict(DEFAULTS, 'search.open', 'Shift+A').level).assertEqual('invalid');
      expect(findSshShortcutConflict(DEFAULTS, 'search.open', 'Enter').level).assertEqual('invalid');
      expect(findSshShortcutConflict(DEFAULTS, 'search.open', '').level).assertEqual('invalid');
      expect(findSshShortcutConflict(DEFAULTS, 'search.open', 'Ctrl+Alt+3').level).assertEqual('invalid');
      const taken = findSshShortcutConflict(DEFAULTS, 'search.open', 'Ctrl+Shift+P');
      expect(taken.level).assertEqual('action');
      expect(taken.ownerId).assertEqual('palette.open');
      expect(findSshShortcutConflict(DEFAULTS, 'search.open', 'Ctrl+Shift+F').level).assertEqual('none');
      expect(findSshShortcutConflict(DEFAULTS, 'search.open', 'Alt+Tab').level).assertEqual('system');
      expect(findSshShortcutConflict(DEFAULTS, 'search.open', 'Meta+F').level).assertEqual('system');
      expect(findSshShortcutConflict(DEFAULTS, 'search.open', 'Ctrl+F').level).assertEqual('terminal');
      expect(findSshShortcutConflict(DEFAULTS, 'search.open', 'F5').level).assertEqual('terminal');
      expect(findSshShortcutConflict(DEFAULTS, 'search.open', 'Alt+F').level).assertEqual('terminal');
      expect(findSshShortcutConflict(DEFAULTS, 'search.open', 'Ctrl+Shift+G').level).assertEqual('none');
    });

    it('taking_a_key_moves_it_and_restoring_gives_it_back', 0, (): void => {
      const start: SshShortcutSettings = defaultSshShortcutSettings();
      const taken: SshShortcutSettings = withSshShortcutChords(start, 'search.open', ['Ctrl+Shift+P']);
      const bindings: SshShortcutBindings = resolveSshShortcutBindings(taken);
      expect(sshShortcutOwner(bindings, 'Ctrl+Shift+P')).assertEqual('search.open');
      expect(sshShortcutOwner(bindings, 'Ctrl+Shift+F')).assertEqual('');
      expect(sshShortcutDuplicates(bindings).length).assertEqual(0);
      expect(isSshShortcutOverridden(taken, 'palette.open')).assertTrue();
      const back: SshShortcutSettings = withSshShortcutChords(taken, 'search.open', ['Ctrl+Shift+F']);
      expect(isSshShortcutOverridden(back, 'search.open')).assertFalse();
      const restored: SshShortcutSettings = withoutSshShortcutOverride(back, 'palette.open');
      expect(restored.overrides.length).assertEqual(0);
      // Restoring a default another action holds must not give one key to two actions.
      const contested: SshShortcutBindings =
        resolveSshShortcutBindings(withoutSshShortcutOverride(taken, 'palette.open'));
      expect(sshShortcutDuplicates(contested).length).assertEqual(0);
      const none: SshShortcutSettings = withSshShortcutChords(start, 'search.open', []);
      expect(sshShortcutOwner(resolveSshShortcutBindings(none), 'Ctrl+Shift+F')).assertEqual('');
    });

    it('stored_settings_survive_damage_one_entry_at_a_time', 0, (): void => {
      const saved: SshShortcutSettings =
        withSshShortcutChords(defaultSshShortcutSettings(), 'search.open', ['Ctrl+Shift+G']);
      saved.smartPaste = false;
      const loaded: SshShortcutSettings = decodeSshShortcutSettings(encodeSshShortcutSettings(saved));
      expect(loaded.overrides.length).assertEqual(1);
      expect(loaded.smartPaste).assertFalse();
      expect(decodeSshShortcutSettings('').overrides.length).assertEqual(0);
      expect(decodeSshShortcutSettings('{broken').overrides.length).assertEqual(0);
      const partial: SshShortcutSettings = decodeSshShortcutSettings(
        '{"overrides":[{"id":"nope","chords":["Ctrl+A"]},{"id":"tab.new","chords":["Ctrl+Shift+O","bad",3]},null]}');
      expect(partial.overrides.length).assertEqual(1);
      expect(partial.overrides[0].chords.join(' ')).assertEqual('Ctrl+Shift+O');
    });

    it('search_finds_actions_by_key_or_word', 0, (): void => {
      expect(filterSshShortcuts(DEFAULTS, '').length).assertEqual(SSH_SHORTCUT_DEFINITIONS.length);
      expect(filterSshShortcuts(DEFAULTS, 'ctrl+tab').some((definition: SshShortcutDefinition): boolean =>
        definition.id === 'tab.next')).assertTrue();
      expect(filterSshShortcuts(DEFAULTS, 'pane.merge').length).assertEqual(1);
      expect(filterSshShortcuts(DEFAULTS, 'zzz').length).assertEqual(0);
    });

    it('tracker_tells_repeats_from_presses_and_counts_one_event_once', 0, (): void => {
      const tracker: SshKeyEventTracker = new SshKeyEventTracker();
      expect(tracker.repeatOf(2017, 10, 1000, 0)).assertFalse();
      // The same event at the next stage is not a repeat.
      expect(tracker.repeatOf(2017, 10, 1001, 1)).assertFalse();
      expect(tracker.handledBefore(2017, 10, 2)).assertFalse();
      tracker.markHandled();
      expect(tracker.handledBefore(2017, 10, 2)).assertTrue();
      expect(tracker.repeatOf(2017, 20, 1500, 0)).assertTrue();
      expect(tracker.handledBefore(2017, 20, 0)).assertFalse();
      tracker.release(2017);
      expect(tracker.repeatOf(2017, 30, 1600, 0)).assertFalse();
      // A release lost to another window does not leave the key stuck.
      expect(tracker.repeatOf(2017, 40, 9000, 0)).assertFalse();
      tracker.reset();
      expect(tracker.repeatOf(2017, 50, 9100, 0)).assertFalse();
      // Events without a timestamp are never taken for one another.
      tracker.markHandled();
      expect(tracker.handledBefore(2017, 0, 0)).assertFalse();
    });
    it('letsAHeldKeysRepeatsThroughThoughTheyCarryTheFirstPressTimestamp', 0, () => {
      const tracker: SshKeyEventTracker = new SshKeyEventTracker();
      expect(tracker.handledBefore(2014, 10, 0)).assertFalse();
      expect(tracker.repeatOf(2014, 10, 1000, 0)).assertFalse();
      tracker.markHandled();
      expect(tracker.handledBefore(2014, 10, 1)).assertTrue();
      expect(tracker.handledBefore(2014, 10, 3)).assertTrue();
      for (let index: number = 0; index < 3; index++) {
        // The next repeat starts over at the first stage, and its own later reports are duplicates again.
        expect(tracker.handledBefore(2014, 10, 0)).assertFalse();
        expect(tracker.repeatOf(2014, 10, 1500 + index * 50, 0)).assertTrue();
        tracker.markHandled();
        expect(tracker.handledBefore(2014, 10, 1)).assertTrue();
      }
      // A key only ever reported at one stage repeats too.
      expect(tracker.repeatOf(2015, 20, 3000, 1)).assertFalse();
      tracker.markHandled();
      expect(tracker.handledBefore(2015, 20, 1)).assertFalse();
      expect(tracker.repeatOf(2015, 20, 3500, 1)).assertTrue();
    });
  });
}
