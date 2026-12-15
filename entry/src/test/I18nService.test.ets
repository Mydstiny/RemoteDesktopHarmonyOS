import { describe, it, expect, beforeEach } from '@ohos/hypium';
import {
  buildFallbackChain,
  matchSystemLanguage,
  resolveEffectiveLocale,
  sanitizeLanguagePreference
} from '../main/ets/services/i18n/I18nLocaleMatcher';
import { resolvePluralCategory } from '../main/ets/services/i18n/I18nPluralRules';
import { I18nService, t, tp, tr } from '../main/ets/services/i18n/I18nService';
import { localizeNativeMessage, localizeVncEncoding } from '../main/ets/services/i18n/NativeMessageLocalizer';
import { LANGUAGE_PREF_SYSTEM } from '../main/ets/services/i18n/I18nTypes';

export default function i18nServiceTest(): void {
  describe('I18nServiceTest', () => {
    beforeEach(() => {
      const svc: I18nService = I18nService.getInstance();
      svc.resetForTest();
      svc.loadCatalogJson('zh-CN', JSON.stringify({
        'common.action.confirm': '确认',
        'common.time.just_now': '刚刚',
        'common.time.minutes_ago.other': '{count} 分钟前',
        'native.rdp.auth_failed': 'Windows 认证失败：请检查用户名、域和密码',
        'native.vnc.encoding.tight_lossless': 'Tight 无损'
      }));
      svc.loadCatalogJson('en-US', JSON.stringify({
        'common.action.confirm': 'Confirm',
        'common.time.just_now': 'Just now',
        'common.time.minutes_ago.one': '{count} min ago',
        'common.time.minutes_ago.other': '{count} mins ago',
        'native.rdp.auth_failed': 'Windows authentication failed: check username, domain, and password',
        'native.vnc.encoding.tight_lossless': 'Tight Lossless'
      }));
    });

    it('matches system languages per D6 fallback policy', 0, () => {
      expect(matchSystemLanguage('zh-Hans-CN')).assertEqual('zh-CN');
      expect(matchSystemLanguage('zh_CN')).assertEqual('zh-CN');
      expect(matchSystemLanguage('zh-Hant-TW')).assertEqual('zh-CN');
      expect(matchSystemLanguage('zh-HK')).assertEqual('zh-CN');
      expect(matchSystemLanguage('en-GB')).assertEqual('en-US');
      expect(matchSystemLanguage('ja-JP')).assertEqual('en-US');
      expect(matchSystemLanguage('de-DE')).assertEqual('en-US');
    });

    it('resolves explicit preference and sanitizes invalid values', 0, () => {
      expect(resolveEffectiveLocale('en-US', 'zh-CN')).assertEqual('en-US');
      expect(resolveEffectiveLocale('zh-CN', 'en-US')).assertEqual('zh-CN');
      expect(resolveEffectiveLocale(LANGUAGE_PREF_SYSTEM, 'ja-JP')).assertEqual('en-US');
      expect(sanitizeLanguagePreference('invalid-xx')).assertEqual(LANGUAGE_PREF_SYSTEM);
    });

    it('builds complete fallback chains without duplicates', 0, () => {
      const enChain: string[] = buildFallbackChain('en-US');
      expect(enChain.length).assertEqual(2);
      expect(enChain[0]).assertEqual('en-US');
      expect(enChain[1]).assertEqual('zh-CN');
    });

    it('computes CLDR plural rules across all supported families', 0, () => {
      expect(resolvePluralCategory('none', 1)).assertEqual('other');
      expect(resolvePluralCategory('en_like', 1)).assertEqual('one');
      expect(resolvePluralCategory('en_like', 2)).assertEqual('other');
      expect(resolvePluralCategory('fr_like', 0)).assertEqual('one');
      expect(resolvePluralCategory('slavic', 2)).assertEqual('few');
      expect(resolvePluralCategory('slavic', 5)).assertEqual('many');
      expect(resolvePluralCategory('arabic', 0)).assertEqual('zero');
      expect(resolvePluralCategory('arabic', 2)).assertEqual('two');
    });

    it('switches locales live and localizes native codes', 0, () => {
      const svc: I18nService = I18nService.getInstance();
      svc.setActiveLocale('zh-CN', 'zh-CN');
      expect(t('common.action.confirm')).assertEqual('确认');
      expect(tp('common.time.minutes_ago', 5)).assertEqual('5 分钟前');
      expect(localizeVncEncoding('tight_lossless')).assertEqual('Tight 无损');

      svc.setActiveLocale('en-US', 'en-US');
      expect(t('common.action.confirm')).assertEqual('Confirm');
      expect(tp('common.time.minutes_ago', 1)).assertEqual('1 min ago');
      expect(tp('common.time.minutes_ago', 5)).assertEqual('5 mins ago');
      expect(localizeVncEncoding('tight_lossless')).assertEqual('Tight Lossless');
      expect(localizeNativeMessage('[E-RDP-AUTH-FAILED]').indexOf('Windows authentication failed') >= 0)
        .assertTrue();
      expect(tr('确认')).assertEqual('Confirm');
    });
  });
}
