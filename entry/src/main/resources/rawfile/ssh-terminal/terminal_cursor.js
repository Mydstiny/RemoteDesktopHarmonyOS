/*
 * Original RemoteDesktop code. The terminal's cursor as an element of its own: it glides between cells on the
 * compositor instead of jumping, stays lit while it moves, and then breathes rather than blinks.
 */
(function (root) {
  'use strict';
  var GLIDE_MS = 90;
  var LINE_GLIDE_MS = 130;
  var FLOOD_WINDOW_MS = 160;
  var FLOOD_MOVES = 4;

  /** How long a move may take: 0 while output is pouring in, or for anything that is not typing-like. */
  function glideTime(from, to, recentRows) {
    if (!from || recentRows >= FLOOD_MOVES) return 0;
    if (from.x === to.x && from.y === to.y) return 0;
    return from.y === to.y ? GLIDE_MS : LINE_GLIDE_MS;
  }

  function create(options) {
    var terminal = options.terminal;
    var element = options.element;
    var node = document.createElement('div');
    var glyph = document.createElement('span');
    var last = null;
    var rowMoves = [];
    var shape = '';
    var placed = '';
    var still = 0;
    var frame = 0;
    node.className = 'rd-cursor';
    node.style.cssText = 'position:absolute;left:0;top:0;z-index:9;pointer-events:none;will-change:transform;' +
      'transform-origin:0 0;visibility:hidden;overflow:hidden';
    glyph.style.cssText = 'position:absolute;left:0;top:0;white-space:pre;display:none';
    node.appendChild(glyph);

    function place(now) {
      frame = 0;
      var xterm = element.querySelector('.xterm');
      var screen = element.querySelector('.xterm-screen');
      if (!xterm || !screen || !(screen.offsetHeight > 0)) return;
      if (node.parentNode !== options.holder()) options.holder().appendChild(node);
      var buffer = terminal.buffer.active;
      var cellHeight = screen.offsetHeight / terminal.rows;
      var cellWidth = screen.offsetWidth / terminal.cols;
      var column = Math.min(buffer.cursorX, terminal.cols - 1);
      var line = buffer.baseY + buffer.cursorY;
      var top = options.scrollTop();                            // in lines, fractional while scrolling
      var row = line - top;
      var hidden = false;
      try { hidden = terminal._core.coreService.isCursorHidden === true; } catch (_) {}
      if (hidden || row < -0.999 || row > terminal.rows - 0.001) { node.style.visibility = 'hidden'; last = null; placed = ''; return; }
      var cell = null;
      try { cell = buffer.getLine(line).getCell(column); } catch (_) {}
      var wide = cell && cell.getWidth() === 2 ? 2 : 1;
      var style = terminal.options.cursorStyle || 'bar';
      var to = { x: column, y: line, top: top };
      var scrolling = options.scrolling();
      if (last && last.y !== to.y) rowMoves.push(now);
      while (rowMoves.length && now - rowMoves[0] > FLOOD_WINDOW_MS) rowMoves.shift();
      // Scrolling moves the paper, not the pen.
      var time = scrolling || (last && last.top !== top && last.y === to.y) ? 0 : glideTime(last, to, rowMoves.length);
      var nextShape = style + ':' + wide + ':' + cellWidth + ':' + cellHeight + ':' + options.color();
      if (nextShape !== shape) {
        shape = nextShape;
        node.style.background = options.color();
        if (style === 'block') { node.style.width = cellWidth * wide + 'px'; node.style.height = cellHeight + 'px'; }
        else if (style === 'underline') { node.style.width = cellWidth * wide + 'px'; node.style.height = '2px'; }
        else { node.style.width = '2px'; node.style.height = cellHeight + 'px'; }
        node.style.borderRadius = style === 'block' ? '2px' : '1px';
      }
      var chars = style === 'block' && cell ? cell.getChars() : '';
      if (chars) {
        glyph.style.display = 'block';
        glyph.style.font = terminal.options.fontSize + 'px ' + terminal.options.fontFamily;
        glyph.style.lineHeight = cellHeight + 'px';
        glyph.style.color = options.background();
        if (glyph.textContent !== chars) glyph.textContent = chars;
      } else if (glyph.style.display !== 'none') glyph.style.display = 'none';
      var y = screen.offsetTop + row * cellHeight + (style === 'underline' ? cellHeight - 2 : 0);
      var place3d = 'translate3d(' + (screen.offsetLeft + column * cellWidth) + 'px,' + y + 'px,0)';
      // Several events report one move; only a new place may touch the motion that is under way.
      if (place3d !== placed) {
        placed = place3d;
        node.style.transition = time > 0 ? 'transform ' + time + 'ms cubic-bezier(.22,.8,.3,1)' : 'none';
        node.style.transform = place3d;
      }
      node.style.visibility = 'visible';
      if (!last || last.x !== to.x || last.y !== to.y) { light(); }
      last = to;
    }

    /** Lit while it moves or is typed at; breathing again after a moment of rest. */
    function light() {
      node.classList.remove('rd-cursor-rest');
      if (still) window.clearTimeout(still);
      still = window.setTimeout(function () {
        still = 0;
        if (terminal.options.cursorBlink !== false) node.classList.add('rd-cursor-rest');
      }, 480);
    }

    return {
      update: function () { if (!frame) frame = window.requestAnimationFrame(place); },
      /** In step with a scroll frame that is being drawn now. */
      follow: function () { if (frame) { window.cancelAnimationFrame(frame); frame = 0; } place(performance.now()); },
      remove: function () {
        if (frame) { window.cancelAnimationFrame(frame); frame = 0; }
        if (still) { window.clearTimeout(still); still = 0; }
        node.remove();
        element.classList.remove('rd-own-cursor');
      },
      restyle: function () { shape = ''; light(); if (!frame) frame = window.requestAnimationFrame(place); }
    };
  }

  var api = { create: create, glideTime: glideTime };
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else root.RemoteDeskTerminalCursor = api;
})(typeof window !== 'undefined' ? window : globalThis);
