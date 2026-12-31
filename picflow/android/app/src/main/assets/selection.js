(function (mode) {
  'use strict';
  // No JavaScript/native bridge. Marks live only in the visible top document.
  const key = Symbol.for('picflow.selection');
  if (!window[key]) {
    const marks = new Map();
    const state = { mode: 'browse', kind: 'link', marks: marks, serial: 0, issue: 0 };
    // Native UI receives only a counter, a reason code and four counts.
    state.summary = function () {
      let works = 0, media = 0, rejected = 0, changed = 0;
      for (const [node,saved] of marks) {
        if (!state.unchanged(node,saved)) ++changed;
        else if (saved.mark === 'exclude') ++rejected;
        else if (saved.kind === 'link') ++works;
        else ++media;
      }
      return [state.serial,state.issue,works,media,rejected,changed];
    };
    // A virtual scroller can reuse the very same Element for another work.
    // Re-read only the declared target, never mutable labels or form values.
    const identity = function (node, kind) {
      const keys = kind === 'link' ?
        ['href','data-href','data-link','data-url'] :
        ['data-video-src','data-video-url','data-full','data-original','data-src','data-zoom-image','data-full-src',
         'data-lazy-src','data-bg','data-background','data-image','href','srcset','src'];
      for (const key of keys) {
        const value = node.getAttribute(key);
        if (value && value.length <= 8192 && !/^(?:data|blob|javascript):/i.test(value.trim())) {
          return key + ':' + value;
        }
      }
      if (kind === 'link') return '';
      const source = node.querySelector('source[src],source[srcset]');
      if (source) return (source.getAttribute('src') || source.getAttribute('srcset') || '').slice(0,8192);
      return (node.currentSrc || getComputedStyle(node).backgroundImage || '').slice(0,8192);
    };
    state.unchanged = function (node, saved) {
      return node.isConnected && saved.base === document.baseURI &&
             saved.target === identity(node, saved.kind);
    };
    const reset = function (node) {
      const before = marks.get(node);
      if (!before) return;
      node.style.outline = before.outline;
      node.style.outlineOffset = before.offset;
      marks.delete(node);
    };
    state.clear = function () {
      for (const node of Array.from(marks.keys())) reset(node);
    };
    const tap = function (event) {
      if (state.mode === 'browse' || !event.isTrusted) return;
      const path = typeof event.composedPath === 'function' ?
        event.composedPath().filter(function (item) { return item instanceof Element; }) : [];
      if (!path.length) {
        for (let el=event.target; el instanceof Element; el=el.parentElement) path.push(el);
      }
      if (!path.length) return;
      ++state.serial;
      state.issue = 0;
      event.preventDefault();
      event.stopImmediatePropagation();
      const anchor = path.find(function (el) {
        return el.matches('a[href],area[href],[data-href],[data-link],[role="link"][data-url],article[data-url],li[data-url]');
      });
      let media = path.find(function (el) {
        return el.matches('img,video,[data-video-src],[data-video-url],[data-bg],[data-background],[data-background-image],[style*="url("]');
      });
      if (!media && anchor) media = anchor.querySelector('img,video');
      if (!media && state.kind === 'media') {
        for (const current of path.slice(0,5)) {
          if (current===document.body) break;
          if (/^(?:url\(["']?https:\/\/|(?:-webkit-)?image-set\()/i.test(getComputedStyle(current).backgroundImage)) {
            media=current;
            break;
          }
          if (current===anchor) break;
        }
      }
      if (!media && anchor && /\.(?:jpg|jpeg|gif|webp|png|avif|mp4|m3u8|mpd|webm|m4v|mov)(?:[?#]|$)/i.test(anchor.href)) {
        media = anchor;
      }
      const node = state.kind === 'link' ? anchor : media;
      if (!node) { state.issue = 1; return; }
      const value = identity(node, state.kind);
      if (!value || value === 'none') { state.issue = 2; return; }
      const mark = state.mode === 'exclude' ? 'exclude' : 'include';
      const before = marks.get(node);
      reset(node);
      if (before && before.mark === mark && state.unchanged(node,before)) return;
      if (marks.size >= 128) { state.issue = 3; return; }
      marks.set(node, { mark: mark, kind: state.kind, target: value,
        base: document.baseURI, outline: node.style.outline, offset: node.style.outlineOffset });
      node.style.outline = mark === 'include' ? '4px solid #15c7a0' : '4px dashed #fb5279';
      node.style.outlineOffset = '-4px';
    };
    window.addEventListener('click', tap, true);
    window.addEventListener('pagehide', function () {
      state.clear();
      state.mode = 'browse';
    });
    window[key] = state;
  }
  const state = window[key];
  state.issue = 0;
  if (mode === 'clear') {
    state.clear();
    state.kind = 'link';
    state.mode = 'browse';
  } else {
    state.mode = mode;
    if (mode === 'media' || mode === 'link') state.kind = mode;
  }
  return state.mode;
})
