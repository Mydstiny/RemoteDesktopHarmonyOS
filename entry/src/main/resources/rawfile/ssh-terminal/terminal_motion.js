/* Original RemoteDesktop code. Scroll physics for the terminal: drag, fling, rubber band, spring back, line snap. */
(function (root) {
  'use strict';
  var SAMPLE_WINDOW_MS = 80;   // the release speed is the movement of the last moments, not of the whole drag
  var MIN_FLING = 0.05;        // px/ms below which a release does not fling
  var MAX_FLING = 9;
  var DECAY_MS = 480;          // time constant of the fling's slow-down
  var SETTLE_MS = 110;         // time constant of easing onto a whole line
  var FOLLOW_MS = 42;          // time constant of following new output at the bottom
  var WHEEL_MS = 70;           // time constant of catching up with a mouse wheel
  var BAND = 0.5;              // how much of the finger's movement is kept just past an end
  var SPRING_MS = 95;          // time constant of springing back from past an end

  /** Finger distance past an end → how far the content really moves past it, never more than the view. */
  function rubber(distance, view) {
    if (distance <= 0) return 0;
    return (1 - 1 / (distance * BAND / view + 1)) * view;
  }

  /**
   * One scroll position in pixels over [0, max()], in fractional pixels. The caller feeds it a finger or wheel and
   * asks for the position every frame; it ends on a whole line.
   */
  function create(limits) {
    var position = 0;
    var mode = 'idle';         // idle | drag | fling | spring | settle | wheel
    var samples = [];
    var dragOrigin = 0;
    var fingerOrigin = 0;
    var target = 0;
    var start = 0;
    var startAt = 0;
    var tau = DECAY_MS;
    var last = 0;

    function clamp(value) { return Math.max(0, Math.min(limits.max(), value)); }
    function toLine(value) { var line = limits.line(); return clamp(Math.round(value / line) * line); }
    function easeTo(goal, now, constant, next) {
      target = goal; start = position; startAt = now; last = now; tau = constant; mode = next;
    }

    function settle(now) {
      var goal = toLine(position);
      if (Math.abs(goal - position) < 0.25) { position = goal; mode = 'idle'; return; }
      easeTo(goal, now, position < 0 || position > limits.max() ? SPRING_MS : SETTLE_MS, 'settle');
    }

    function step(now) {
      var elapsed = Math.max(0, now - startAt);
      if (mode === 'fling') {
        position = target + (start - target) * Math.exp(-elapsed / tau);
        var max = limits.max();
        if (position < 0 || position > max) {
          // Past an end at speed: a short overshoot, then spring back.
          var speed = (target - position) / tau;
          var end = position < 0 ? 0 : max;
          position = end + Math.sign(speed) * Math.min(limits.view() * 0.12, Math.abs(speed) * 14);
          easeTo(end, now, SPRING_MS, 'spring');
        } else if (Math.abs(target - position) < 0.4) { position = target; mode = 'idle'; }
        return;
      }
      if (mode === 'spring' || mode === 'settle') {
        position = target + (start - target) * Math.exp(-elapsed / tau);
        if (Math.abs(target - position) < 0.3) { position = clamp(target); mode = 'idle'; }
        return;
      }
      if (mode === 'wheel') {
        var dt = Math.max(0, Math.min(64, now - last));
        last = now;
        position += (target - position) * (1 - Math.exp(-dt / tau));
        if (Math.abs(target - position) < 0.4) { position = target; settle(now); }
      }
    }

    return {
      position: function () { return position; },
      mode: function () { return mode; },
      active: function () { return mode !== 'idle'; },
      /** Start from a position without motion (the terminal scrolled by other means). */
      reset: function (value) { position = value; mode = 'idle'; samples = []; },
      /** The buffer lost lines at its top: everything moves up by that much. */
      shift: function (pixels) { position -= pixels; target -= pixels; start -= pixels; dragOrigin -= pixels; },
      /** True when this touch stopped a running motion. */
      press: function (y, now) {
        var stopped = mode === 'fling' || mode === 'wheel';
        mode = 'drag'; dragOrigin = position; fingerOrigin = y; samples = [{ y: y, at: now }];
        return stopped;
      },
      drag: function (y, now) {
        if (mode !== 'drag') return;
        samples.push({ y: y, at: now });
        while (samples.length > 2 && now - samples[0].at > SAMPLE_WINDOW_MS) samples.shift();
        var wanted = dragOrigin + fingerOrigin - y;
        var max = limits.max();
        if (wanted < 0) position = -rubber(-wanted, limits.view());
        else if (wanted > max) position = max + rubber(wanted - max, limits.view());
        else position = wanted;
      },
      release: function (now) {
        if (mode !== 'drag') return;
        var first = samples[0];
        var latest = samples[samples.length - 1];
        var elapsed = latest && first ? latest.at - first.at : 0;
        var speed = elapsed > 0 && now - latest.at <= SAMPLE_WINDOW_MS ? (first.y - latest.y) / elapsed : 0;
        speed = Math.max(-MAX_FLING, Math.min(MAX_FLING, speed));
        if (position < 0 || position > limits.max()) { easeTo(clamp(position), now, SPRING_MS, 'spring'); return; }
        if (Math.abs(speed) < MIN_FLING) { settle(now); return; }
        // End on a whole line: the distance is adjusted, not cut off at the end.
        var line = limits.line();
        easeTo(Math.round((position + speed * DECAY_MS) / line) * line, now, DECAY_MS, 'fling');
        if (target === position) settle(now);
      },
      /** A trackpad moves the content directly; `settleNow` follows when its stream of events ends. */
      pan: function (pixels, now) {
        position = clamp(position + pixels);
        mode = 'drag'; samples = []; dragOrigin = position; last = now;
      },
      settleNow: function (now) { settle(now); },
      /** Output moved the bottom: ease there. Further output while under way moves the goal. */
      glide: function (from, to, now) {
        if (mode === 'idle') position = from;
        easeTo(to, now, FOLLOW_MS, 'settle');
      },
      /** A mouse wheel notch: ease towards it, further notches add up. */
      wheel: function (pixels, now) {
        if (mode !== 'wheel') { easeTo(position, now, WHEEL_MS, 'wheel'); }
        target = clamp(target + pixels);
      },
      step: step
    };
  }

  var api = { create: create, rubber: rubber };
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else root.RemoteDeskTerminalMotion = api;
})(typeof window !== 'undefined' ? window : globalThis);
