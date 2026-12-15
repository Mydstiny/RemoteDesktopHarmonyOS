/*
 * Original RemoteDesktop code. Pixel-smooth scrolling for xterm's canvas renderer.
 *
 * xterm scrolls by whole lines. While a finger or wheel moves, this puts an opaque layer over the screen and draws the
 * lines at their pixel position, from pages of lines that xterm itself has rendered (so nothing changes shape when the
 * layer comes or goes). When the motion ends on a whole line, the terminal is scrolled there and the layer goes away.
 */
(function (root) {
  'use strict';
  var MAX_PAGES = 6;
  var FLOOD_MS = 120;                       // output closer together than this is a stream
  var MAX_FOLLOWED = 3;

  function create(options) {
    var terminal = options.terminal;
    var element = options.element;          // the terminal's container
    var motion = null;
    var layer = null;
    var context = null;
    var bar = null;
    var pages = new Map();                  // page index → { canvas, start }
    var order = [];
    var frame = 0;
    var showing = false;
    var pressed = false;
    var lastBase = 0;
    var panTimer = 0;
    var barTimer = 0;
    var geometry = null;
    var stopTrim = null;
    var trimmedBuffer = null;
    var following = false;                  // the motion follows new output, no finger or wheel is involved
    var lastGrowth = 0;
    var followed = 0;
    var idleBase = 0;

    function buffer() { return terminal.buffer.active; }
    function core() { return terminal._core; }
    function screen() { return element.querySelector('.xterm-screen'); }
    function textLayer() { return element.querySelector('.xterm-text-layer'); }

    function measure() {
      var box = screen();
      var text = textLayer();
      if (!box || !text || !(box.offsetHeight > 0) || !(text.width > 0) || terminal.rows < 1) return null;
      var cell = box.offsetHeight / terminal.rows;
      return { left: box.offsetLeft, top: box.offsetTop, width: box.offsetWidth, height: box.offsetHeight, cell: cell,
        deviceWidth: text.width, deviceHeight: text.height, deviceCell: text.height / terminal.rows,
        scale: text.height / box.offsetHeight };
    }

    function available() {
      try {
        return buffer().type === 'normal' && !!textLayer() && typeof core()._renderService._renderRows === 'function';
      } catch (_) { return false; }
    }

    motion = root.RemoteDeskTerminalMotion.create({
      max: function () { return buffer().baseY * (geometry ? geometry.cell : 20); },
      line: function () { return geometry ? geometry.cell : 20; },
      view: function () { return geometry ? geometry.height : 400; }
    });

    function dropPages(fromLine) {
      order = order.filter(function (key) {
        var page = pages.get(key);
        if (page.start + terminal.rows > fromLine) { pages.delete(key); return false; }
        return true;
      });
    }

    function renderAt(line) {
      var active = core().buffer;
      var kept = active.ydisp;
      active.ydisp = line;
      try { core()._renderService._renderRows(0, terminal.rows - 1); } finally { active.ydisp = kept; }
    }

    /** The page of lines that holds `line`; xterm renders it once, then it is only copied. */
    function page(line, make) {
      var rows = terminal.rows;
      var key = Math.floor(line / rows);
      var found = pages.get(key);
      if (found) return found;
      if (!make) return null;
      var start = Math.min(key * rows, buffer().baseY);
      var canvas = document.createElement('canvas');
      canvas.width = geometry.deviceWidth;
      canvas.height = geometry.deviceHeight;
      renderAt(start);
      var paint = canvas.getContext('2d', { alpha: false });
      paint.drawImage(textLayer(), 0, 0);
      var selection = element.querySelector('.xterm-selection-layer');
      if (selection) { try { paint.drawImage(selection, 0, 0, canvas.width, canvas.height); } catch (_) {} }
      found = { canvas: canvas, start: start };
      pages.set(key, found);
      order.push(key);
      while (order.length > MAX_PAGES) pages.delete(order.shift());
      return found;
    }

    function ensureLayer() {
      if (!layer) {
        layer = document.createElement('canvas');
        layer.style.cssText = 'position:absolute;z-index:8;pointer-events:none;display:none';
        options.holder().appendChild(layer);
        context = layer.getContext('2d', { alpha: false });
        bar = document.createElement('div');
        bar.style.cssText = 'position:absolute;z-index:10;right:3px;top:0;width:3px;border-radius:2px;pointer-events:none;' +
          'background:currentColor;opacity:0;transition:opacity .25s';
        options.holder().appendChild(bar);
      }
      if (layer.width !== geometry.deviceWidth) layer.width = geometry.deviceWidth;
      if (layer.height !== geometry.deviceHeight) layer.height = geometry.deviceHeight;
      layer.style.left = geometry.left + 'px';
      layer.style.top = geometry.top + 'px';
      layer.style.width = geometry.width + 'px';
      layer.style.height = geometry.height + 'px';
    }

    function begin(quiet) {
      if (showing) { following = quiet === true && following; return true; }
      following = quiet === true;
      geometry = measure();
      if (!geometry || !available()) { geometry = null; return false; }
      motion.reset(buffer().viewportY * geometry.cell);
      lastBase = buffer().baseY;
      pages.clear(); order = [];
      ensureLayer();
      var active = core().buffer;
      if (trimmedBuffer !== active) {
        if (stopTrim) { try { stopTrim.dispose(); } catch (_) {} }
        trimmedBuffer = active;
        stopTrim = active.lines.onTrim(function (amount) {
          if (!showing) return;
          motion.shift(amount * geometry.cell);
          pages.clear(); order = [];
        });
      }
      showing = true;
      return true;
    }

    function draw() {
      var rows = terminal.rows;
      var position = motion.position();
      var top = Math.round(position * geometry.scale);           // device pixels
      var cell = geometry.deviceCell;
      var first = Math.max(0, Math.floor(top / cell));
      var lastLine = Math.min(buffer().baseY + rows - 1, Math.floor((top + geometry.deviceHeight - 1) / cell));
      context.fillStyle = options.background();
      context.fillRect(0, 0, layer.width, layer.height);
      for (var line = first; line <= lastLine;) {
        var source = page(line, true);
        var row = line - source.start;
        var count = Math.max(1, Math.min(rows - row, lastLine - line + 1));
        context.drawImage(source.canvas, 0, row * cell, geometry.deviceWidth, count * cell,
          0, line * cell - top, geometry.deviceWidth, count * cell);
        line += count;
      }
      if (layer.style.display === 'none') layer.style.display = 'block';
      var total = (buffer().baseY + rows) * geometry.cell;
      if (!following && total > geometry.height + 1) {
        var length = Math.max(28, geometry.height * geometry.height / total);
        var room = geometry.height - length;
        var ratio = Math.max(0, Math.min(1, position / Math.max(1, buffer().baseY * geometry.cell)));
        bar.style.height = length + 'px';
        bar.style.transform = 'translateY(' + (geometry.top + room * ratio) + 'px)';
        bar.style.color = options.foreground();
        bar.style.opacity = '0.45';
      }
      if (options.onMove) options.onMove(position);
    }

    function prefetch() {
      if (!showing || following) return;
      var rows = terminal.rows;
      var line = Math.floor(motion.position() / geometry.cell);
      var candidates = [line + rows * 2 - 1, line - rows];
      for (var i = 0; i < candidates.length; i++) {
        var wanted = Math.max(0, Math.min(buffer().baseY, candidates[i]));
        if (!page(wanted, false)) { page(wanted, true); return; }
      }
    }

    function finish() {
      if (!showing) return;
      showing = false;
      idleBase = buffer().baseY;
      var line = Math.max(0, Math.min(buffer().baseY, Math.round(motion.position() / geometry.cell)));
      // Scroll there for real, draw it at once, then uncover it: the same pixels under the layer.
      terminal.scrollLines(line - buffer().viewportY);
      try { core()._renderService._renderRows(0, terminal.rows - 1); } catch (_) {}
      layer.style.display = 'none';
      pages.clear(); order = [];
      motion.reset(line * geometry.cell);
      if (barTimer) window.clearTimeout(barTimer);
      barTimer = window.setTimeout(function () { barTimer = 0; if (!showing) bar.style.opacity = '0'; }, 500);
      if (options.onEnd) options.onEnd();
    }

    function tick(now) {
      frame = 0;
      if (!showing) return;
      motion.step(now);
      draw();
      if (motion.active()) {
        frame = window.requestAnimationFrame(tick);
        window.setTimeout(prefetch, 0);
      } else if (!pressed) { finish(); }
    }

    /** Give up a motion that new output has overtaken. */
    function stopAt(base) {
      motion.reset(base * geometry.cell);
      if (frame) { window.cancelAnimationFrame(frame); frame = 0; }
      finish();
    }

    function run() { if (!frame) frame = window.requestAnimationFrame(tick); }

    return {
      available: available,
      scrolling: function () { return showing; },
      /** The scroll position in lines, fractional while moving. */
      position: function () { return showing ? motion.position() / geometry.cell : buffer().viewportY; },
      press: function (y, now) {
        pressed = true;
        if (showing && following) { stopAt(buffer().baseY); }
        if (!showing) { geometry = measure(); if (geometry) motion.reset(buffer().viewportY * geometry.cell); return false; }
        return motion.press(y, now);
      },
      drag: function (y, now, from) {
        if (!showing) {
          if (!begin()) return false;
          motion.press(from, now);
        }
        motion.drag(y, now);
        run();
        return true;
      },
      release: function (now) {
        pressed = false;
        if (!showing) return;
        motion.release(now);
        run();
      },
      pan: function (pixels, now) {
        if (!begin()) return false;
        motion.pan(pixels, now);
        run();
        if (panTimer) window.clearTimeout(panTimer);
        panTimer = window.setTimeout(function () {
          panTimer = 0;
          if (showing) { motion.settleNow(performance.now()); run(); }
        }, 120);
        return true;
      },
      wheel: function (pixels, now) {
        if (!begin()) return false;
        motion.wheel(pixels, now);
        run();
        return true;
      },
      /** New output: the lines of the live screen may have changed; everything above it has not. */
      contentChanged: function (now) {
        var base = buffer().baseY;
        var grown = base - (showing ? lastBase : idleBase);
        if (grown > 0) {
          var flood = now - lastGrowth < FLOOD_MS;
          lastGrowth = now;
          if (showing && following) {
            // More of it already: this is a stream, not a line. Show it as it comes.
            if (flood && grown > 0 && ++followed > MAX_FOLLOWED) { stopAt(base); return; }
            dropPages(lastBase);
            lastBase = base;
            motion.glide(0, base * geometry.cell, now);
            run();
            return;
          }
          if (!showing) {
            idleBase = base;
            if (!flood && grown < terminal.rows && buffer().viewportY === base && available() &&
                !terminal.hasSelection() && begin(true)) {
              followed = 0;
              lastBase = base;
              motion.glide((base - grown) * geometry.cell, base * geometry.cell, now);
              run();
            }
            return;
          }
        }
        if (!showing) { idleBase = base; return; }
        dropPages(Math.min(lastBase, base));
        lastBase = base;
        run();
      },
      /** Resize, theme, another buffer: the pages are of another picture. */
      cancel: function () {
        if (!showing) return;
        pressed = false;
        if (frame) { window.cancelAnimationFrame(frame); frame = 0; }
        finish();
      }
    };
  }

  root.RemoteDeskTerminalSmooth = { create: create };
})(window);
