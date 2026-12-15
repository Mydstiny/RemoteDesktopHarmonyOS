import { SessionTrafficView, formatTrafficBytes, trafficScopeLabel } from '../services/SessionTrafficSampler';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

@Component
export struct SessionTrafficHud {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Prop traffic: SessionTrafficView = new SessionTrafficView();
  @Prop expanded: boolean = false;
  /** On the light session glass instead of a dark HUD. */
  @Prop light: boolean = false;

  private ink(): string { return this.light ? '#1C1C1E' : '#FFFFFF'; }
  private muted(): string { return this.light ? 'rgba(38,40,46,0.66)' : '#BAC3D1'; }

  private rate(received: boolean): string {
    return this.traffic.rateAvailable ? formatTrafficBytes(received ?
      this.traffic.receivedPerSecond : this.traffic.sentPerSecond) + '/s' : '—';
  }
  private points(received: boolean): Array<Array<number>> {
    const history = this.traffic.points;
    if (history.length < 2) { return []; }
    const last: number = history[history.length - 1].atMs;
    let max: number = 1;
    for (const item of history) { max = Math.max(max, item.received, item.sent); }
    return history.map((item): Array<number> => [180 * (1 - (last - item.atMs) / 60000),
      30 - 28 * (received ? item.received : item.sent) / max]);
  }
  build() {
    Column({ space: 3 }) {
      Row() {
        Text(t('common.sessiontraffichud.4c9ce7', undefined, '网速 ↓ / ↑', this.i18nRevision)).fontSize(10).fontColor(this.muted())
        Blank()
        Text(this.rate(true) + ' / ' + this.rate(false)).fontSize(10).fontColor(this.ink())
      }.width('100%')
      if (this.expanded) {
        Text(t('common.sessiontraffichud.d2603d', undefined, '累计 ↓ ', this.i18nRevision) + (this.traffic.available ? formatTrafficBytes(this.traffic.receivedTotal) : '—') +
          '  ↑ ' + (this.traffic.available ? formatTrafficBytes(this.traffic.sentTotal) : '—'))
          .fontSize(9).fontColor(this.muted()).width('100%')
        if (this.traffic.points.length >= 2) {
          Stack() {
            Polyline().points(this.points(true)).stroke(this.light ? '#0A84FF' : '#66D9EF').strokeWidth(1.5).fill('none')
            Polyline().points(this.points(false)).stroke(this.light ? '#E5A000' : '#F8C970').strokeWidth(1.5).fill('none')
          }.width(180).height(32)
        }
        Text(trafficScopeLabel(this.traffic.scope) + t('common.sessiontraffichud.96b4af', undefined, ' · 60 秒趋势', this.i18nRevision)).fontSize(9).fontColor(this.muted()).width('100%')
        Text(t('common.sessiontraffichud.b5a2c1', undefined, '不含 IP/TCP 头；RustDesk 不含独立文件通道与信令', this.i18nRevision)).fontSize(8).fontColor(this.light ? 'rgba(38,40,46,0.56)' : '#8E99AA').width('100%')
      }
    }.width('100%').hitTestBehavior(HitTestMode.Transparent)
  }
}
