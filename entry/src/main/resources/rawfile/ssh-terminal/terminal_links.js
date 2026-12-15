/* Original RemoteDesktop code. Web addresses in terminal output, as xterm links: Ctrl (or Cmd) and click opens one. */
(function (root) {
  'use strict';
  var MAX_LINE_CHARS = 4096;
  var MAX_URL_CHARS = 2048;
  // Stops at spaces, quotes, angle brackets and CJK text or punctuation, which never belong to an address as printed.
  var URL = /https?:\/\/[^\s"'<>`{}|\\^‘-”…　-〿一-鿿＀-￯]+/gi;

  /** Drops the sentence's punctuation after an address; a closing bracket stays when the address opened it. */
  function trimAddress(text) {
    var url = text;
    for (;;) {
      var last = url.charAt(url.length - 1);
      if (/[.,;:!?*]/.test(last)) { url = url.slice(0, -1); continue; }
      if ((last === ')' && url.split('(').length <= url.split(')').length - 1) ||
          (last === ']' && url.split('[').length <= url.split(']').length - 1)) {
        url = url.slice(0, -1);
        continue;
      }
      return url;
    }
  }

  function addressOf(text) {
    if (typeof text !== 'string' || text.length > MAX_URL_CHARS || !/^https?:\/\/[^\s/]+/i.test(text)) return '';
    return text;
  }

  /** The wrapped line a row belongs to: its text, and the cell behind every character of it. */
  function wrappedLine(buffer, row) {
    var first = row;
    while (first > 0 && buffer.getLine(first) && buffer.getLine(first).isWrapped) first--;
    var text = '';
    var cells = [];
    for (var y = first; text.length < MAX_LINE_CHARS; y++) {
      var line = buffer.getLine(y);
      if (!line || (y > first && !line.isWrapped)) break;
      for (var x = 0; x < line.length; x++) {
        var cell = line.getCell(x);
        if (!cell || cell.getWidth() === 0) continue;
        var chars = cell.getChars() || ' ';
        for (var index = 0; index < chars.length; index++) cells.push({ x: x + 1, y: y + 1 });
        text += chars;
      }
    }
    return { text: text, cells: cells };
  }

  function find(buffer, row) {
    var line = wrappedLine(buffer, row);
    var found = [];
    var match;
    URL.lastIndex = 0;
    while ((match = URL.exec(line.text)) !== null) {
      var url = trimAddress(match[0]);
      var start = line.cells[match.index];
      var end = line.cells[match.index + url.length - 1];
      if (addressOf(url).length === 0 || !start || !end || start.y > row + 1 || end.y < row + 1) continue;
      found.push({ url: url, range: { start: start, end: end } });
    }
    return found;
  }

  /** `enabled()` and `open(url)` come from the page; opening is always asked for with Ctrl or Cmd held. */
  function install(terminal, enabled, open) {
    function activate(event, text) {
      if (!event || (event.ctrlKey !== true && event.metaKey !== true) || !enabled()) return;
      var url = addressOf(text);
      if (url.length > 0) open(url);
    }
    terminal.options.linkHandler = { activate: activate, allowNonHttpProtocols: false };
    terminal.registerLinkProvider({
      provideLinks: function (lineNumber, callback) {
        if (!enabled()) { callback(undefined); return; }
        var links = find(terminal.buffer.active, lineNumber - 1).map(function (item) {
          return { text: item.url, range: item.range, activate: activate };
        });
        callback(links.length > 0 ? links : undefined);
      }
    });
  }

  var api = { install: install, find: find, trimAddress: trimAddress };
  root.RemoteDeskTerminalLinks = api;
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
})(typeof window !== 'undefined' ? window : globalThis);
