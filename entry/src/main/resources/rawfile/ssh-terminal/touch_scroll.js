/* Original RemoteDesktop code. One-finger terminal scrolling with a fling, in whole lines. */
(function (root) {
  'use strict';
  var DECAY_MS = 325;        // time constant of the fling's exponential slow-down
  var MIN_FLING = 0.12;      // px/ms below which a release just stops
  var MAX_FLING = 6;
  var SAMPLE_WINDOW_MS = 90; // the release speed is the movement of the last moments, not of the whole drag

  function create(options) {
    var raf = options.requestFrame || function (body) { return window.requestAnimationFrame(body); };
    var cancel = options.cancelFrame || function (id) { window.cancelAnimationFrame(id); };
    var samples = [];
    var remainder = 0;
    var frame = 0;
    var x = 0;
    var y = 0;

    function apply(pixels) {
      var cell = Math.max(8, options.cellHeight());
      remainder += pixels;
      var lines = remainder < 0 ? Math.ceil(remainder / cell) : Math.floor(remainder / cell);
      if (lines === 0) return true;
      remainder -= lines * cell;
      return options.scroll(lines, x, y);
    }

    function stop() {
      var running = frame !== 0;
      if (running) cancel(frame);
      frame = 0;
      return running;
    }

    return {
      /** True when this touch stopped a running fling. */
      begin: function (touchX, touchY, now) {
        var stopped = stop();
        x = touchX; y = touchY;
        remainder = 0;
        samples = [{ y: touchY, at: now }];
        return stopped;
      },
      move: function (touchX, touchY, now) {
        var delta = y - touchY;
        x = touchX; y = touchY;
        samples.push({ y: touchY, at: now });
        while (samples.length > 2 && now - samples[0].at > SAMPLE_WINDOW_MS) samples.shift();
        apply(delta);
      },
      end: function (now) {
        var first = samples[0];
        var last = samples[samples.length - 1];
        var elapsed = last && first ? last.at - first.at : 0;
        // A finger that rested before lifting does not fling.
        if (!last || elapsed <= 0 || now - last.at > SAMPLE_WINDOW_MS) return;
        var speed = (first.y - last.y) / elapsed;
        if (Math.abs(speed) < MIN_FLING) return;
        speed = Math.max(-MAX_FLING, Math.min(MAX_FLING, speed));
        var previous = now;
        function step(at) {
          frame = 0;
          var time = Math.max(0, Math.min(64, at - previous));
          previous = at;
          var distance = speed * time;
          speed *= Math.exp(-time / DECAY_MS);
          if (!apply(distance) || Math.abs(speed) < 0.02) return;
          frame = raf(step);
        }
        frame = raf(step);
      },
      stop: stop
    };
  }
  var api = { create: create };
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else root.RemoteDeskTouchScroll = api;
})(typeof window !== 'undefined' ? window : globalThis);
