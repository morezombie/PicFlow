(function () {
  'use strict';
  if (!document.body || document.readyState === 'loading') return null;
  const capturedAt = location.href;
  const state = window[Symbol.for('picflow.selection')];
  const skip = new Set(['SCRIPT','STYLE','INPUT','TEXTAREA','BUTTON','SELECT','OPTION',
    'OBJECT','EMBED','SVG','TEMPLATE','NOSCRIPT','CANVAS','IFRAME','AUDIO']);
  const allowed = ['class','id','role','alt','title','aria-label','aria-current','aria-disabled',
    'rel','width','height','href','src','srcset','type','media','poster','sizes','data-original','data-src',
    'data-lazy-src','data-image','data-full','data-large-file','data-zoom-image','data-full-src',
    'data-lazy-srcset','data-srcset','data-hires','data-width','data-height','data-href','data-link','data-bg',
    'data-background','data-background-image','data-original-src','data-lazy','data-url','data-poster','itemprop','data-res','size','label','data-actualsrc','data-src-original','data-orig-file','data-fullsize','data-large_image','data-fallback-src','data-lazyload','data-image-src',
    'aria-controls','aria-labelledby','data-target','data-controls','data-media-type','data-type',
    'data-video-src','data-video-url','data-mime','autoplay','muted','loop','controls','itemscope','itemtype','data-pswp-src','data-pswp-width','data-pswp-height','data-fancybox','data-lightbox','data-gallery','data-full-url','data-zoom-src'];
  const inert = document.implementation.createHTMLDocument('');
  inert.title = document.title.slice(0, 240);
  const base = inert.createElement('base');
  base.setAttribute('href', document.baseURI);
  inert.head.appendChild(base);
  for (const el of document.querySelectorAll('head link[rel][href]')) {
    if (!/^(up|collection|index|contents)$/i.test(el.rel)) continue;
    if (!pageAddress(el.href)) continue;
    const parent = inert.createElement('link');
    parent.rel = el.rel;
    parent.href = el.href;
    parent.title = el.title.slice(0,160);
    inert.head.appendChild(parent);
  }
  for (const el of document.querySelectorAll('head link[rel="next"][href]')) {
    const next = inert.createElement('link');
    next.setAttribute('rel','next');
    next.setAttribute('href',el.href);
    inert.head.appendChild(next);
  }
  for (const el of document.querySelectorAll('head link[rel~="alternate"][type][href]')) {
    if (!/^application\/(?:rss\+xml|atom\+xml|feed\+json|rdf\+xml)$/i.test(el.type)) continue;
    const item=inert.createElement('link');
    item.rel='alternate';
    item.type=el.type;
    item.href=el.href;
    item.title=el.title.slice(0,160);
    inert.head.appendChild(item);
  }
  for (const el of document.querySelectorAll('head meta[property],head meta[name]')) {
    const key=el.getAttribute('property') || el.name;
    if (!/^(?:og:image(?::(?:url|secure_url|width))?|twitter:image(?::src)?|og:video(?::(?:url|secure_url|height|type))?)$/.test(key)) continue;
    if (el.content.length>8192) continue;
    const item=inert.createElement('meta');
    item.setAttribute('property',key);
    item.content=el.content;
    inert.head.appendChild(item);
  }
  // A chapter menu may provide actual public links. Ignore form fields,
  // selected state, numeric IDs and handlers that would require executing code.
  function pageAddress(raw) {
    if (!raw || raw.length > 8192 || !/^(?:https:\/\/|#!?\/|\/|\.\.?\/|\?[^#\s]+=|[\w-]+\/|[\w.-]+\.(?:s?html?|php|asp[x]?)(?:\?|$))/i.test(raw.trim())) return '';
    try {
      const address = new URL(raw,document.baseURI);
      if (address.origin !== location.origin || address.username || address.password ||
          address.protocol !== 'https:') return '';
      return address.href;
    } catch (_) { return ''; }
  }
  function nextAddress(source) {
    if (source.hasAttribute('disabled') || source.getAttribute('aria-disabled') === 'true' ||
        (source.getAttribute('data-method') || 'GET').toUpperCase() !== 'GET') return '';
    for (const field of ['data-next-url','data-next-page-url','data-next-page','data-load-more-url','data-next-href']) {
      const url = pageAddress(source.getAttribute(field));
      if (url && !source.closest('form')) return url;
    }
    return '';
  }
  function navigationControl(source,parent) {
    if (source.form || source.disabled || source.closest('form') || source.isContentEditable) return;
    if (source.tagName === 'BUTTON') {
      const href = nextAddress(source);
      if (href) {
        const link=inert.createElement('button');
        link.setAttribute('data-next-url',href);
        for(const attr of ['class','id','aria-label','aria-controls','data-target']) {
          const value=source.getAttribute(attr);
          if(value && value.length<=128) link.setAttribute(attr,value);
        }
        copied+=href.length;
        parent.appendChild(link);
      }
      return;
    }
    const label = [source.id, source.className, source.getAttribute('title'),
      source.getAttribute('aria-label')].join(' ').slice(0,200);
    if (source.multiple || !/(?:chapter|episode|volume|page|reader|jump|section|categor|章节|章節|目录|目錄|页码|頁碼|选择页|選擇頁|分页|分頁|ページ|페이지|话数|話數|巻)/i.test(label)) return;
    const menu=inert.createElement('select');
    menu.setAttribute('class',label);
    const described = source.getAttribute('aria-label') || source.getAttribute('title');
    if (described) menu.setAttribute('aria-label', described.slice(0,200));
    for (const item of source.options) {
      if (--budget < 0 || copied > 5000000) break;
      if (item.hidden || item.disabled || item.closest('optgroup[disabled]')) continue;
      const url = pageAddress(item.getAttribute('data-href')) ||
        pageAddress(item.getAttribute('data-url')) ||
        pageAddress(item.getAttribute('value'));
      if (!url) continue;
      const option = inert.createElement('option');
      option.setAttribute('value',url);
      option.textContent = item.label.slice(0,140);
      copied += option.textContent.length + url.length;
      menu.appendChild(option);
    }
    if (menu.childElementCount) parent.appendChild(menu);
  }
  const stack = [[document.body, inert.body, 0]];
  const visited = new WeakSet();
  let seenMarks = 0;
  let budget = 80000;
  let copied = 0;
  let backgroundBudget = 600;
  while (stack.length) {
    const [source,parent,depth] = stack.pop();
    if (--budget < 0 || depth > 100 || copied > 5000000) return 'tooLarge';
    if (visited.has(source)) continue;
    visited.add(source);
    if (source.nodeType === 3) {
      if (!/^(A|H[1-6]|TITLE|SPAN|EM|B|STRONG|FIGCAPTION|SMALL|DIV|P|I|LI|TD|LABEL)$/.test(parent.tagName)) continue;
      const value = source.nodeValue.replace(/\s+/g, ' ').slice(0,180);
      if (value.trim()) {
        parent.appendChild(inert.createTextNode(value));
        copied += value.length;
      }
      continue;
    }
    if (source.nodeType !== 1 || source.isContentEditable ||
        source.hidden || source.getAttribute('aria-hidden') === 'true' ||
        source.style.display === 'none' || source.style.visibility === 'hidden') continue;
    if (source.tagName === 'SELECT' || source.tagName === 'BUTTON') {
      navigationControl(source,parent);
      continue;
    }
    if (source.tagName==='IFRAME' && !source.hasAttribute('srcdoc')) {
      // Describe only the public same-site target on the outer document.
      // Never look inside a frame or insert a live browsing context.
      const href=pageAddress(source.getAttribute('src')||source.getAttribute('data-src'));
      if(href) {
        const frame=inert.createElement('div');
        frame.setAttribute('data-pf-frame',href);
        copied+=href.length;
        for(const attr of ['id','class','allow','allowfullscreen','title','width','height']) {
          const value=source.getAttribute(attr);
          if(value!==null && value.length<=192) frame.setAttribute(attr,value);
        }
        parent.appendChild(frame);
      }
      continue;
    }
    if (skip.has(source.tagName)) continue;
    if (source.tagName==='META') {
      const prop = source.getAttribute('itemprop') || '';
      if (!/^(?:url|contentUrl|embedUrl|image|video|thumbnailUrl|width|height|encodingFormat|name|headline|caption)$/.test(prop) ||
          source.content.length>8192 || source.closest('form')) continue;
      const info = inert.createElement('meta');
      info.setAttribute('itemprop',prop);
      info.content=source.content;
      copied+=source.content.length;
      parent.appendChild(info);
      continue;
    }
    let clone = parent;
    if (source !== document.body && source.tagName !== 'FORM') {
      const tag = /^[A-Z][A-Z0-9]*$/.test(source.tagName) ? source.tagName.toLowerCase() : 'div';
      clone = inert.createElement(tag);
      if (/^(div|section|article|main|ul|ol|tbody)$/.test(tag)) {
        const next = nextAddress(source);
        if (next) {
          clone.setAttribute('data-next-url',next);
          copied += next.length;
        }
      }
      for (const attr of source.attributes) {
        const name = attr.name.toLowerCase();
        if (allowed.indexOf(name) < 0 || attr.value.length > 8192 ||
            /^(?:blob|file|data|content|javascript):/i.test(attr.value.trim())) continue;
        clone.setAttribute(name, attr.value);
        copied += attr.value.length;
      }
      if ((tag === 'img' || tag === 'video') && /^https:\/\//i.test(source.currentSrc || '')) {
        if (tag==='img') {
          clone.setAttribute('data-pf-current',source.currentSrc);
          clone.setAttribute('data-pf-natural-width',String(source.naturalWidth || 0));
        } else {
          clone.setAttribute('src',source.currentSrc);
        }
        copied+=source.currentSrc.length;
      }
      const selected = state && state.marks && state.marks.get(source);
      let background=source.style.backgroundImage;
      if (!background && (selected || backgroundBudget>0 &&
          source.matches('a[href],[role="img"],[data-link],[data-href],.cover,.thumb,.poster,.thumbnail'))) {
        --backgroundBudget;
        background=getComputedStyle(source).backgroundImage;
      }
      if (background && background.length<=4096 && /^(?:url\(["']?https:\/\/|(?:-webkit-)?image-set\()/i.test(background) &&
          !/data:|blob:|javascript:|file:/i.test(background)) {
        clone.style.backgroundImage=background;
        copied+=background.length;
      } else if (source.style.backgroundImage && !/data:|blob:|javascript:|file:/i.test(source.style.backgroundImage)){
        clone.style.backgroundImage=source.style.backgroundImage.slice(0,4096);
      }
      if(tag==='img' && source.naturalWidth>42 && source.naturalHeight>42 &&
          (!source.hasAttribute('width')||!source.hasAttribute('height'))){
        clone.setAttribute('width',String(source.naturalWidth));
        clone.setAttribute('height',String(source.naturalHeight));
      }
      if (selected) {
        if (!state.unchanged(source,selected)) return 'changedMarks';
        ++seenMarks;
        clone.setAttribute('data-pf-mark', selected.mark);
        const role = selected.kind === 'link' ? 'link' :
          tag === 'video' || source.hasAttribute('data-video-src') ||
          source.hasAttribute('data-video-url') ? 'video' :
          tag === 'img' ? 'image' : 'media';
        clone.setAttribute('data-pf-role', role);
      }
      parent.appendChild(clone);
    }
    // Match the composed click path. Project open components through their
    // slots once, without inspecting closed roots or frame documents.
    let children = source.shadowRoot ? source.shadowRoot.childNodes : source.childNodes;
    if (source.tagName === 'SLOT' && typeof source.assignedNodes === 'function') {
      const assigned = source.assignedNodes();
      if (assigned.length) children = assigned;
    }
    if (children.length > budget - stack.length) return 'tooLarge';
    for (let i=children.length-1; i>=0; --i) {
      stack.push([children[i],clone,depth+1]);
    }
  }
  if (state && state.marks && seenMarks !== state.marks.size) return 'changedMarks';
  if (budget < 0 || copied > 5000000) return 'tooLarge';
  const text = inert.documentElement.outerHTML;
  if (text.length > 5000000) return 'tooLarge';
  if (location.href !== capturedAt) return null;
  return { page: capturedAt, html: text };
})()
