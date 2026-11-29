#ifndef RUNNER_SITE_DETAIL_WEBVIEW_PROBE_H_
#define RUNNER_SITE_DETAIL_WEBVIEW_PROBE_H_

// Host-owned, read-only script; only the top-level detail document is sampled.
// Project a subset of the DOM, not page source, request headers or form fields.
inline constexpr wchar_t kSiteDetailWebProbe[] = LR"XGJS(
(() => {
  'use strict';
  const state = state => ({state});
  if (!/^https?:$/.test(location.protocol) || !document.documentElement) return state('loading');
  const visible = el => el && el.getClientRects().length && getComputedStyle(el).visibility !== 'hidden';
  const gate = document.querySelector('#challenge-form,#challenge-running,#cf-challenge-running,#cf-browser-verification');
  const widget = [...document.querySelectorAll('iframe[src*="challenges.cloudflare.com/"],.cf-turnstile')].some(visible);
  const challengeTitle = /^(just a moment[.\s…]*|attention required.*cloudflare|请稍候[.\s…]*)$/i.test(document.title.trim());
  if (visible(gate) || challengeTitle || (widget && !document.querySelector('a[href*="/s/"],[data-share-url],[data-clipboard-text]'))) return state('challenge');
  if (document.readyState === 'loading' || !document.body) return state('loading');

  const hosts = new Set('pan.quark.cn alipan.com aliyundrive.com pan.baidu.com drive.uc.cn fast.uc.cn cloud.189.cn 115.com 115cdn.com anxia.com 123pan.com 123pan.cn 123684.com 123865.com 123912.com 123592.com pan.xunlei.com caiyun.139.com yun.139.com'.split(' '));
  const shareCode = /^[A-Za-z0-9_-]{1,128}$/;
  const accessCode = /^[A-Za-z0-9_-]{1,12}$/;
  function share(raw) {
    if (!raw || raw.length > 2048) return '';
    try {
      let value = raw.trim();
      if (!/^(?:https?:)?\/\//i.test(value)) {
        if (!/^(?:[\w-]+\.)+[a-z]{2,}\//i.test(value)) return '';
        value = 'https://' + value;
      }
      const u = new URL(value, location.href);
      if (!/^https?:$/.test(u.protocol) || u.port || u.username || u.password || !hosts.has(u.hostname.replace(/^www\./,''))) return '';
      const path = u.pathname;
      if (!/^\/(?:s|t)\/[\w-]{1,128}(?:\.html|\/folder\/[\w-]{1,128})?\/?$/.test(path) &&
          !['/share/init','/wap/init','/share/link','/web/share','/m/i','/shareweb/'].includes(path)) return '';
      const clean = new URL('https://' + u.host + path);
      for (const key of ['surl','shareid','uk','code','pwd','password','passcode','accessCode']) {
        const v = u.searchParams.get(key);
        if (v && (['surl','shareid','uk','code'].includes(key) ? shareCode : accessCode).test(v)) clean.searchParams.set(key, v);
      }
      if (path === '/m/i' && shareCode.test(u.search.slice(1).split('&')[0])) {
        clean.search = '?' + u.search.slice(1).split('&')[0] + (clean.search ? '&' + clean.search.slice(1) : '');
      }
      if (path === '/shareweb/' && /^#\/[wm]\/i\/[\w-]{1,128}\/?(?:\?(?:pwd|passcode)=[\w-]{1,12})?$/.test(u.hash)) clean.hash = u.hash;
      return clean.href;
    } catch (_) { return ''; }
  }
  const detailPath = /^\/(?:index\.php\/)?(?:voddetail\/|(?:vod\/)?detail\/(?:id\/)?)[a-z0-9][a-z0-9_-]{0,127}\.s?html?$/i;
  function reference(raw, identity = false) {
    try {
      const u = new URL(raw, document.baseURI);
      if (!raw || (identity && (u.search || u.hash))) return '';
      if (!/^https?:$/.test(u.protocol) || u.username || u.password || !detailPath.test(u.pathname)) return '';
      return u.origin + u.pathname;
    } catch (_) { return ''; }
  }
  const urls = /(?:https?:\/\/|\/\/|\b(?:[\w-]+\.)+[a-z]{2,}\/)[^\s"'<>，。；、！？：（）【】「」《》]+/gi;
  function label(str) {
    if (!str || str.length > 8192) return '';
    const trimmed = str.replace(urls, u => share(u) || ' ');
    if (/(?:authorization|set-cookie|cookie|cf_clearance|__cf_chl[^\s:]*|access_token)\s*[:=]/i.test(trimmed)) return '';
    return trimmed.slice(0, 512);
  }
  const esc = s => s.replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
  const copies = ['data-clipboard-text','data-copy-text','data-copy','data-copy-url','data-share-url','data-clipboard','copy-text','data-url'];
  const markup = [];
  let chars = 0, nodes = 0;
  function emit(s) { if ((chars += s.length) > 384 * 1024) throw RangeError(); markup.push(s); }
  function visit(n, depth, captureText) {
    if (++nodes > 24000 || depth > 76) throw RangeError();
    if (n.nodeType === Node.TEXT_NODE) {
      const t = n.nodeValue;
      if (captureText || (t.length < 8192 && /网盘|云盘|下载|分享|推荐|广告|赞助|《|https?:|\/\/|netdisk|share|downloads?/i.test(t))) emit(esc(label(t)));
      return;
    }
    if (n.nodeType !== Node.ELEMENT_NODE) return;
    let tag = n.localName;
    if (tag === 'input' && n.type === 'button' && copies.some(key => n.hasAttribute(key))) tag = 'button';
    if (['script','style','iframe','form','textarea','select','noscript','template','object','embed','svg','math','canvas','dialog','pre','code','aside','nav','footer','input','audio','video','source','img','base'].includes(tag) || n.hidden || n.isContentEditable || n.hasAttribute('inert') || n.getAttribute('aria-hidden') === 'true') return;
    const style = n.style;
    if (style && (style.display === 'none' || style.visibility === 'hidden')) return;
    let attrs = '';
    function add(name, value) { if (value) attrs += ' ' + name + '="' + esc(value) + '"'; }
    if (tag === 'meta' || tag === 'link') {
      const field = (n.getAttribute('property') || n.getAttribute('name') || '').toLowerCase();
      if (tag === 'meta' && field === 'og:title') { add('property',field); add('content',label(n.content)); }
      else if (tag === 'meta' && field === 'og:url') { add('property',field); add('content',reference(n.content, true) || 'about:blank'); }
      else if (tag === 'link' && n.relList.contains('canonical')) { add('rel','canonical'); add('href',reference(n.getAttribute('href'), true) || 'about:blank'); }
      else if (tag === 'meta' && /^refresh$/i.test(n.httpEquiv)) add('http-equiv','refresh');
      else return;
      emit('<' + tag + attrs + '>'); return;
    }
    for (const key of ['id','class','role']) {
      const v = n.getAttribute(key);
      if (v && v.length <= 256 && /^[\w\s-]+$/.test(v)) add(key,v);
    }
    for (const key of ['title','aria-label','data-vod-name','data-movie-title']) add(key,label(n.getAttribute(key)));
    for (const key of ['data-vod-id','data-movie-id']) {
      const v = n.getAttribute(key);
      if (v) add(key,/^[\w-]{1,128}$/.test(v) ? v : reference(v) || 'about:blank');
    }
    for (const key of copies) {
      const raw = n.getAttribute(key);
      if (raw) add(key,share(raw));
    }
    if (tag === 'a' && n.hasAttribute('href')) {
      const v = n.getAttribute('href').trim();
      add('href', /^(?:#|javascript:\s*(?:;|void\(0\);?)?)?$/i.test(v) ? '#' : share(v) || reference(v) || 'about:blank');
    }
    if (!/^(?:html|head|title|body|main|article|section|div|ul|ol|li|p|h[1-6]|span|strong|b|em|label|a|button|table|thead|tbody|tr|th|td)$/.test(tag)) tag = 'span';
    emit('<' + tag + attrs + '>');
    const keep = captureText || /^(?:h[1-6]|title|a|button|label|strong|b)$/.test(tag);
    for (const child of n.childNodes) visit(child, depth + 1, keep);
    emit('</' + tag + '>');
  }
  try {
    visit(document.documentElement, 0, false);
    return {state:'document',origin:location.origin,path:location.pathname,html:markup.join('')};
  } catch (_) { return state('unavailable'); }
})()
)XGJS";

#endif  // RUNNER_SITE_DETAIL_WEBVIEW_PROBE_H_
