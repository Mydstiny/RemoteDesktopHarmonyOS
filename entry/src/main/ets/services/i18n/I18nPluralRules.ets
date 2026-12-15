/**
 * I18nPluralRules.ets — Pure CLDR cardinal plural category resolver.
 * Zero platform dependencies; covers current zh/en and future European/Slavic/Arabic locales.
 */
import { PluralCategory, PluralRuleId } from './I18nTypes';

export function resolvePluralCategory(ruleId: PluralRuleId, count: number): PluralCategory {
  const absVal: number = Math.abs(Number.isFinite(count) ? count : 0);
  const intVal: number = Math.floor(absVal);
  const isInteger: boolean = absVal === intVal;

  if (ruleId === 'none') {
    return 'other';
  }
  if (ruleId === 'en_like') {
    return isInteger && intVal === 1 ? 'one' : 'other';
  }
  if (ruleId === 'fr_like') {
    return intVal === 0 || intVal === 1 ? 'one' : 'other';
  }
  if (ruleId === 'slavic') {
    if (!isInteger) {
      return 'other';
    }
    const mod10: number = intVal % 10;
    const mod100: number = intVal % 100;
    if (mod10 === 1 && mod100 !== 11) {
      return 'one';
    }
    if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) {
      return 'few';
    }
    if (mod10 === 0 || (mod10 >= 5 && mod10 <= 9) || (mod100 >= 11 && mod100 <= 14)) {
      return 'many';
    }
    return 'other';
  }
  // arabic
  if (!isInteger) {
    return 'other';
  }
  if (intVal === 0) {
    return 'zero';
  }
  if (intVal === 1) {
    return 'one';
  }
  if (intVal === 2) {
    return 'two';
  }
  const mod100: number = intVal % 100;
  if (mod100 >= 3 && mod100 <= 10) {
    return 'few';
  }
  if (mod100 >= 11 && mod100 <= 99) {
    return 'many';
  }
  return 'other';
}
