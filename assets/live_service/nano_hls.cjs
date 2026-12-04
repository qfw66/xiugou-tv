'use strict';

const { randomBytes } = require('node:crypto');
const { Readable } = require('node:stream');
const { pipeline } = require('node:stream/promises');

const PREFIX = '/_nano_hls/';
const SAFE_HEADERS = new Set(['accept', 'accept-language', 'user-agent']);
const BLOCKED_HEADERS = new Set(['host', 'connection', 'content-length', 'transfer-encoding', 'accept-encoding']);
const AUTH_QUERY = /^(token|ticket|auth|authorization|sign|signature|expires|expiry|exp|txsecret|txtime|wssecret|wstime)$/i;
const MAX_MANIFEST = 2 * 1024 * 1024;

function problem(message, status = 502) {
  return Object.assign(new Error(message), { status });
}

function hostMatches(hostname, patterns) {
  return patterns.some((pattern) => {
    const value = String(pattern).toLowerCase();
    return value.startsWith('.')
      ? hostname === value.slice(1) || hostname.endsWith(value)
      : hostname === value;
  });
}

function remoteURL(value, allowed) {
  if (typeof value !== 'string' || /[\s\x00-\x1f\x7f\\]/.test(value)) {
    throw problem('媒体地址格式无效');
  }
  let url;
  try { url = new URL(value); } catch (_) { throw problem('媒体地址格式无效'); }
  if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password ||
      url.hash || !hostMatches(url.hostname.toLowerCase(), allowed)) {
    throw problem('媒体地址不在此脚本声明的主机范围');
  }
  return url;
}

function resourceIdentity(value) {
  const url = new URL(value);
  for (const name of [...url.searchParams.keys()]) {
    if (AUTH_QUERY.test(name)) url.searchParams.delete(name);
  }
  // 只忽略明确的票据字段；其它查询参数可能本身就是分片编号。
  return url.pathname + url.search;
}

function checkedOptions(value, previous) {
  const options = { ...previous, ...value };
  if (!options.manifestURL && typeof options.url === 'string') options.manifestURL = options.url;
  let initial;
  try { initial = new URL(options.manifestURL); } catch (_) { throw problem('未提供有效的 HLS 清单地址'); }
  options.allowedHosts = Array.isArray(options.allowedHosts) ? [...options.allowedHosts] : [initial.hostname];
  options.credentialHosts = Array.isArray(options.credentialHosts) ? [...options.credentialHosts] : [initial.hostname];
  remoteURL(options.manifestURL, options.allowedHosts);
  options.headers = options.headers && typeof options.headers === 'object' ? { ...options.headers } : {};
  if (options.segmentBase) remoteURL(options.segmentBase, options.allowedHosts);
  if (options.liveWindow) {
    const live = options.liveWindow;
    options.liveWindow = {
      playlistSegments: Math.min(60, Math.max(1, Math.floor(Number(live.playlistSegments) || 6))),
      holdbackSegments: Math.min(30, Math.max(0, Math.floor(Number(live.holdbackSegments) || 0))),
      minPollSeconds: Math.min(60, Math.max(1, Number(live.minPollSeconds) || 6)),
    };
  }
  return options;
}

function parseMedia(text, resolve, base) {
  const global = [], segments = [];
  let pending = [], key = null, map = null, sequence = 0, discontinuitySequence = 0;
  let ended = false, duration = 6, rangeEnd = 0, rangeURL = null, programTime = null;
  for (const raw of text.split(/\r?\n/)) {
    const line = raw.trim();
    if (!line || line === '#EXTM3U') continue;
    if (line.startsWith('#EXT-X-MEDIA-SEQUENCE:')) sequence = Number(line.split(':')[1]) || 0;
    else if (line.startsWith('#EXT-X-DISCONTINUITY-SEQUENCE:')) discontinuitySequence = Number(line.split(':')[1]) || 0;
    else if (line.startsWith('#EXT-X-TARGETDURATION:')) {
      duration = Number(line.split(':')[1]) || 6;
      global.push(line);
    } else if (line === '#EXT-X-ENDLIST') ended = true;
    else if (line.startsWith('#EXT-X-KEY:')) key = line;
    else if (line.startsWith('#EXT-X-MAP:')) map = line;
    else if (/^#EXT-X-(VERSION|INDEPENDENT-SEGMENTS|PLAYLIST-TYPE|START|SERVER-CONTROL):?/.test(line)) global.push(line);
    else if (line.startsWith('#')) pending.push(line);
    else {
      const url = resolve(line, 'segment');
      let range = pending.find((tag) => tag.startsWith('#EXT-X-BYTERANGE:')) || '';
      if (range) {
        const match = /^#EXT-X-BYTERANGE:(\d+)(?:@(\d+))?$/.exec(range);
        if (!match || (!match[2] && rangeURL !== url)) throw problem('HLS 分片字节范围缺少有效偏移');
        const length = Number(match[1]), offset = match[2] ? Number(match[2]) : rangeEnd;
        if (!Number.isSafeInteger(length) || !Number.isSafeInteger(offset) || length <= 0 || offset < 0 ||
            !Number.isSafeInteger(offset + length)) throw problem('HLS 分片字节范围无效');
        const absolute = '#EXT-X-BYTERANGE:' + length + '@' + offset;
        pending = pending.map((tag) => tag === range ? absolute : tag);
        range = absolute;
        rangeURL = url;
        rangeEnd = offset + length;
      } else rangeURL = null;
      const date = pending.find((tag) => tag.startsWith('#EXT-X-PROGRAM-DATE-TIME:'));
      if (date) {
        const value = Date.parse(date.slice('#EXT-X-PROGRAM-DATE-TIME:'.length));
        programTime = Number.isFinite(value) ? value : null;
      }
      const sourceSequence = sequence + segments.length;
      const origin = new URL(url).origin;
      const referencePath = new URL(line, 'https://hls-reference.invalid/').pathname;
      const identity = programTime === null ? origin + resourceIdentity(url) + '|' + range
        : origin + referencePath + '|' + range + '|time:' + programTime;
      // 带播放时刻的相对引用标识内容；清单父路径与票据只决定本次下载地址。
      segments.push({ url, key, map, base, sourceSequence, tags: pending, identity });
      const lengthTag = pending.find((tag) => tag.startsWith('#EXTINF:'));
      const seconds = lengthTag ? Number(lengthTag.slice(8).split(',')[0]) : duration;
      if (programTime !== null) programTime += (Number.isFinite(seconds) ? seconds : duration) * 1000;
      pending = [];
    }
  }
  if (!segments.length) throw problem('HLS 清单没有可播放分片');
  return { global, segments, sequence, discontinuitySequence, ended, duration };
}

class HlsSessions {
  constructor({ origin, onEvent, now = Date.now, fetchImpl = globalThis.fetch,
                idleMs = 120000, requestTimeoutMs = 20000, maxSessions = 16 } = {}) {
    const url = new URL(origin);
    if (url.protocol !== 'http:' || url.hostname !== '127.0.0.1' || url.username || url.password ||
        url.pathname !== '/' || url.search || url.hash) throw new Error('HLS 宿主必须是本机回环地址');
    this.origin = url.origin;
    this.onEvent = typeof onEvent === 'function' ? onEvent : () => {};
    this.now = now;
    this.fetch = fetchImpl;
    this.idleMs = Math.max(1000, idleMs);
    this.timeout = requestTimeoutMs;
    this.maxSessions = Math.max(1, maxSessions);
    this.sessions = new Map();
    this.closed = false;
    this.timer = setInterval(() => this._sweep(), Math.min(10000, this.idleMs));
    this.timer.unref();
  }

  openHLS(value) {
    if (this.closed) throw problem('HLS 服务已停止', 503);
    const options = checkedOptions(value);
    this._sweep();
    if (this.sessions.size >= this.maxSessions) {
      const oldest = [...this.sessions.values()].sort((a, b) => a.lastAccess - b.lastAccess)[0];
      this._closeSession(oldest);
    }
    const id = randomBytes(16).toString('hex');
    const session = { id, options, lastAccess: this.now(), lastRefresh: this.now(),
      nextRefresh: 0, refreshTask: null, version: 0, closed: false, controllers: new Set(),
      resources: new Map(), identities: new Map(), lists: new Map(), pending: new Map() };
    session.resources.set('index.m3u8', { id: 'index.m3u8', kind: 'manifest', root: true, url: options.manifestURL });
    this.sessions.set(id, session);
    return { sessionID: id, url: this._local(session, 'index.m3u8') };
  }

  isOpen(id) {
    this._sweep();
    return this.sessions.has(id);
  }

  _event(session, kind) {
    // 插件回调异常不能打断 HTTP 清理。
    try { this.onEvent({ kind, sessionID: session.id, channelID: session.options.channelID, at: this.now() }); } catch (_) {}
  }

  _closeSession(session) {
    if (!session || session.closed) return;
    session.closed = true;
    this.sessions.delete(session.id);
    for (const controller of session.controllers) controller.abort();
    session.controllers.clear();
    session.resources.clear();
    session.identities.clear();
    session.lists.clear();
    this._event(session, 'closed');
  }

  _sweep() {
    for (const session of this.sessions.values()) {
      if (this.now() - session.lastAccess >= this.idleMs) this._closeSession(session);
    }
  }

  close() {
    if (this.closed) return;
    this.closed = true;
    clearInterval(this.timer);
    for (const session of [...this.sessions.values()]) this._closeSession(session);
  }

  _local(session, id) { return this.origin + PREFIX + session.id + '/' + id; }

  _register(session, url, kind, owner, contentIdentity) {
    remoteURL(url, session.options.allowedHosts);
    const identity = contentIdentity ?? (kind === 'key' || kind === 'map' ? url : new URL(url).origin + resourceIdentity(url));
    const key = kind + '|' + owner + '|' + identity;
    if (session.resources.size >= 2048) this._pruneResources(session);
    let id = session.identities.get(key);
    if (!id) {
      if (session.resources.size >= 4096) throw problem('HLS 会话资源超过限制');
      id = randomBytes(16).toString('hex') + (kind === 'manifest' ? '.m3u8' : '');
      session.identities.set(key, id);
    }
    session.resources.set(id, { id, url, kind, owner, key, lastSeen: this.now(), version: session.version });
    return this._local(session, id);
  }

  _pruneResources(session) {
    const cutoff = this.now() - this.idleMs;
    for (const [id, resource] of session.resources) {
      if (resource.kind === 'manifest' || resource.lastSeen >= cutoff) continue;
      session.resources.delete(id);
      session.identities.delete(resource.key);
      const list = session.lists.get(resource.owner);
      if (list) list.at = -Infinity;
    }
  }

  _headers(session, url, extra = {}) {
    const headers = {};
    const credentials = hostMatches(url.hostname.toLowerCase(), session.options.credentialHosts);
    for (const [key, value] of Object.entries(session.options.headers)) {
      const lower = key.toLowerCase();
      if (!BLOCKED_HEADERS.has(lower) && (credentials || SAFE_HEADERS.has(lower))) headers[key] = String(value);
    }
    return { ...headers, ...extra, 'Accept-Encoding': 'identity' };
  }

  async _request(session, address, { method = 'GET', extra = {}, signal } = {}) {
    const controller = new AbortController();
    session.controllers.add(controller);
    const abort = () => controller.abort();
    signal?.addEventListener('abort', abort, { once: true });
    if (signal?.aborted || session.closed) controller.abort();
    let timeout = setTimeout(abort, this.timeout);
    const release = () => {
      clearTimeout(timeout);
      session.controllers.delete(controller);
      signal?.removeEventListener('abort', abort);
    };
    try {
      let current = address;
      for (let redirect = 0; redirect <= 5; redirect++) {
        const url = remoteURL(current, session.options.allowedHosts);
        const response = await this.fetch(current, { method, headers: this._headers(session, url, extra),
          redirect: 'manual', signal: controller.signal });
        if ([301, 302, 303, 307, 308].includes(response.status)) {
          const location = response.headers.get('location');
          await response.body?.cancel();
          if (!location || redirect === 5) throw problem('HLS 上游重定向无效');
          const next = new URL(location, current);
          if (url.protocol === 'https:' && next.protocol !== 'https:') throw problem('HLS 上游拒绝降级重定向');
          remoteURL(next.href, session.options.allowedHosts);
          current = next.href;
          continue;
        }
        clearTimeout(timeout);
        return { response, url: current, controller, release,
          armIdle: () => { clearTimeout(timeout); timeout = setTimeout(abort, this.timeout); } };
      }
      throw problem('HLS 上游重定向过多');
    } catch (error) {
      release();
      if (error.status) throw error;
      throw problem(session.closed ? 'HLS 会话已关闭' : 'HLS 上游连接失败', session.closed ? 410 : 502);
    }
  }

  async _refresh(session) {
    const now = this.now();
    const expiry = Number(session.options.expiresAt) * 1000;
    const poll = session.options.liveWindow?.minPollSeconds * 1000;
    const due = (Number.isFinite(expiry) && expiry <= now + 1000) || (poll && now - session.lastRefresh >= poll);
    if (!due || typeof session.options.refresh !== 'function') return;
    if (now < session.nextRefresh) {
      if (Number.isFinite(expiry) && expiry <= now) throw problem('直播地址续期尚未成功');
      return;
    }
    if (session.refreshTask) return session.refreshTask;
    session.refreshTask = (async () => {
      try {
        const updated = await session.options.refresh();
        if (session.closed) throw problem('HLS 会话已关闭', 410);
        await Promise.allSettled([...session.pending.values()]);
        if (session.closed) throw problem('HLS 会话已关闭', 410);
        session.options = checkedOptions(updated, session.options);
        session.version++;
        session.resources.get('index.m3u8').url = session.options.manifestURL;
        session.lastRefresh = this.now();
        session.nextRefresh = 0;
      } catch (error) {
        session.nextRefresh = this.now() + (poll || 5000);
        if (error.status === 409) {
          this._event(session, 'reopenRequired');
          this._closeSession(session);
        }
        throw problem('直播地址续期失败', error.status === 409 ? 409 : 502);
      }
    })().finally(() => { session.refreshTask = null; });
    return session.refreshTask;
  }

  _resolve(session, address, base, kind) {
    const relativeMedia = kind !== 'manifest' && !/^[a-z][a-z0-9+.-]*:/i.test(address) && !address.startsWith('//');
    const target = new URL(address, relativeMedia && session.options.segmentBase ? session.options.segmentBase : base).href;
    remoteURL(target, session.options.allowedHosts);
    return target;
  }

  _tag(session, tag, base, owner) {
    const kind = /^#EXT-X-(MEDIA|I-FRAME-STREAM-INF|RENDITION-REPORT):/.test(tag) ? 'manifest'
      : /^#EXT-X-(KEY|SESSION-KEY):/.test(tag) ? 'key' : 'map';
    return tag.replace(/\bURI="([^"]+)"/g, (_, address) =>
      'URI="' + this._register(session, this._resolve(session, address, base, kind), kind, owner) + '"');
  }

  _rewrite(session, descriptor, text, base) {
    if (/^#EXT-X-(STREAM-INF|I-FRAME-STREAM-INF|MEDIA):/m.test(text)) {
      const rewritten = text.split(/\r?\n/).map((raw) => {
        const line = raw.trim();
        if (!line) return '';
        if (line.startsWith('#')) return this._tag(session, line, base, descriptor.id);
        return this._register(session, this._resolve(session, line, base, 'manifest'), 'manifest', descriptor.id);
      }).join('\n');
      return { body: rewritten + '\n', duration: 2, ended: false };
    }
    const parsed = parseMedia(text, (address, kind) => this._resolve(session, address, base, kind), base);
    const previous = session.lists.get(descriptor.id);
    const live = session.options.liveWindow;
    let chosen = parsed.segments.map((segment, index) => ({ ...segment, sequence: parsed.sequence + index }));
    let discontinuitySequence = parsed.discontinuitySequence;
    if (live) {
      const older = previous?.segments || [];
      const known = new Map(older.map((segment) => [segment.identity, segment.sequence]));
      const overlap = chosen.findIndex((segment) => known.has(segment.identity));
      const start = overlap >= 0 ? known.get(chosen[overlap].identity) - overlap
        : older.length ? older.at(-1).sequence + 1 : Math.max(0, parsed.sequence);
      chosen = chosen.map((segment, index) => ({ ...segment, sequence: start + index }));
      if (older.length && overlap < 0 && chosen[0].identity !== older[0].identity) {
        chosen[0].tags = ['#EXT-X-DISCONTINUITY', ...chosen[0].tags];
      }
      const merged = new Map(older.map((segment) => [segment.sequence, segment]));
      for (const segment of chosen) merged.set(segment.sequence, segment);
      const timeline = [...merged.values()].sort((a, b) => a.sequence - b.sequence);
      const end = Math.max(1, timeline.length - live.holdbackSegments);
      chosen = timeline.slice(Math.max(0, end - live.playlistSegments), end);
      const dropped = timeline.slice(0, Math.max(0, end - live.playlistSegments));
      discontinuitySequence = previous?.discontinuitySequence ?? parsed.discontinuitySequence;
      discontinuitySequence += dropped.filter((segment) => segment.tags.includes('#EXT-X-DISCONTINUITY')).length;
    }
    const header = parsed.global.filter((line) => !live || !/^#EXT-X-(PLAYLIST-TYPE|START|SERVER-CONTROL):/.test(line));
    const lines = ['#EXTM3U', ...header, '#EXT-X-MEDIA-SEQUENCE:' + chosen[0].sequence];
    if (discontinuitySequence) lines.push('#EXT-X-DISCONTINUITY-SEQUENCE:' + discontinuitySequence);
    let key = null, map = null;
    for (const segment of chosen) {
      const source = segment.base || base;
      let sourceKey = segment.key;
      if (live && sourceKey && /METHOD=AES-128(?:,|$)/.test(sourceKey) && !/\bIV=/.test(sourceKey)) {
        // AES-128 未声明 IV 时使用上游序号，不能受本机滚动重编号影响。
        sourceKey += ',IV=0x' + BigInt(segment.sourceSequence).toString(16).padStart(32, '0');
      }
      const segmentKey = sourceKey && this._tag(session, sourceKey, source, descriptor.id);
      const segmentMap = segment.map && this._tag(session, segment.map, source, descriptor.id);
      if (segmentKey !== key) { lines.push(segmentKey || '#EXT-X-KEY:METHOD=NONE'); key = segmentKey; }
      if (segmentMap && segmentMap !== map) { lines.push(segmentMap); map = segmentMap; }
      else if (!segmentMap && map) { lines.push('#EXT-X-DISCONTINUITY'); map = null; }
      lines.push(...segment.tags.map((tag) => this._tag(session, tag, source, descriptor.id)));
      lines.push(this._register(session, segment.url, 'segment', descriptor.id, segment.identity));
    }
    if (parsed.ended && !live) lines.push('#EXT-X-ENDLIST');
    return { body: lines.join('\n') + '\n', duration: parsed.duration,
      ended: parsed.ended && !live, segments: chosen, discontinuitySequence,
      firstSegment: chosen[0].url };
  }

  async _readManifest(session, descriptor, address) {
    const fetch = await this._request(session, address);
    const deadline = setTimeout(() => fetch.controller.abort(), this.timeout);
    try {
      if (!fetch.response.ok) { await fetch.response.body?.cancel(); throw problem('HLS 清单返回 HTTP ' + fetch.response.status); }
      const chunks = [];
      let bytes = 0;
      fetch.armIdle();
      for await (const chunk of fetch.response.body) {
        bytes += chunk.length;
        if (bytes > MAX_MANIFEST) { fetch.controller.abort(); throw problem('HLS 清单超过大小限制'); }
        chunks.push(chunk);
        fetch.armIdle();
      }
      const text = Buffer.concat(chunks).toString('utf8').replace(/^\uFEFF/, '');
      if (!text.startsWith('#EXTM3U')) throw problem('上游没有返回 HLS 清单');
      return this._rewrite(session, descriptor, text, fetch.url);
    } finally { clearTimeout(deadline); fetch.release(); }
  }

  async _playlist(session, descriptor) {
    const cached = session.lists.get(descriptor.id);
    const cacheMs = cached?.ended ? Infinity : Math.min(3000, Math.max(500, (cached?.duration || 2) * 500));
    if (cached && cached.version === session.version && this.now() - cached.at < cacheMs) return cached;
    if (session.pending.has(descriptor.id)) return session.pending.get(descriptor.id);
    const task = (async () => {
      const addresses = descriptor.root ? [...new Set([session.options.manifestURL, ...(session.options.manifestURLs || [])])] : [descriptor.url];
      let lastError;
      for (const address of addresses.slice(0, 6)) {
        try {
          const result = await this._readManifest(session, descriptor, address);
          if (session.options.validateFirstSegment && result.firstSegment && cached?.version !== session.version) {
            const probe = await this._request(session, result.firstSegment, { extra: { Range: 'bytes=0-0' } });
            try {
              if (!probe.response.ok) throw problem('HLS 首分片返回 HTTP ' + probe.response.status);
            } finally { await probe.response.body?.cancel(); probe.release(); }
          }
          if (session.closed) throw problem('HLS 会话已关闭', 410);
          const complete = { ...result, at: this.now(), version: session.version };
          session.lists.set(descriptor.id, complete);
          return complete;
        } catch (error) { lastError = error; }
      }
      throw lastError || problem('没有有效的 HLS 清单');
    })().finally(() => session.pending.delete(descriptor.id));
    session.pending.set(descriptor.id, task);
    return task;
  }

  async _resource(session, descriptor, req, res) {
    const abort = new AbortController();
    const onClose = () => { if (!res.writableFinished) abort.abort(); };
    res.once('close', onClose);
    let fetched;
    try {
      const extra = {};
      if (typeof req.headers.range === 'string') extra.Range = req.headers.range;
      if (typeof req.headers['if-range'] === 'string') extra['If-Range'] = req.headers['if-range'];
      fetched = await this._request(session, descriptor.url, { method: req.method, extra, signal: abort.signal });
      const upstream = fetched.response;
      if (!upstream.ok) {
        if (upstream.status === 416 && upstream.headers.get('content-range')) res.setHeader('Content-Range', upstream.headers.get('content-range'));
        await upstream.body?.cancel();
        throw problem('HLS 资源返回 HTTP ' + upstream.status, upstream.status);
      }
      res.statusCode = upstream.status;
      for (const name of ['content-type', 'content-range', 'accept-ranges', 'etag', 'last-modified']) {
        if (upstream.headers.has(name)) res.setHeader(name, upstream.headers.get(name));
      }
      if (!upstream.headers.get('content-encoding') && upstream.headers.has('content-length')) res.setHeader('Content-Length', upstream.headers.get('content-length'));
      res.setHeader('Cache-Control', 'no-store');
      if (req.method === 'HEAD' || !upstream.body) { await upstream.body?.cancel(); res.end(); return; }
      fetched.armIdle();
      const stream = Readable.fromWeb(upstream.body);
      stream.on('data', () => { fetched.armIdle(); session.lastAccess = this.now(); });
      await pipeline(stream, res);
    } finally { res.off('close', onClose); fetched?.release(); }
  }

  async handle(req, res) {
    let path;
    try { path = new URL(req.url, this.origin).pathname; } catch (_) { return false; }
    if (!path.startsWith(PREFIX)) return false;
    try {
      if (!['GET', 'HEAD'].includes(req.method)) throw problem('此媒体入口只接受 GET 或 HEAD', 405);
      const match = /^\/_nano_hls\/([a-f0-9]{32})\/(index\.m3u8|[a-f0-9]{32}(?:\.m3u8)?)$/.exec(path);
      if (!match) throw problem('媒体入口不存在', 404);
      this._sweep();
      const session = this.sessions.get(match[1]);
      const descriptor = session?.resources.get(match[2]);
      if (!session || !descriptor) throw problem('媒体会话已过期', 410);
      session.lastAccess = this.now();
      this._event(session, 'activity');
      await this._refresh(session);
      if (!descriptor.root && descriptor.version !== session.version) {
        // 播放器通常只轮询子清单，续期后仍要按根到叶顺序更新票据。
        const ancestors = [];
        let owner = descriptor.owner;
        while (owner) {
          if (ancestors.includes(owner) || ancestors.length >= 8) throw problem('HLS 清单嵌套超出限制');
          ancestors.unshift(owner);
          owner = session.resources.get(owner)?.owner;
        }
        for (const id of ancestors) {
          const parent = session.resources.get(id);
          if (parent) await this._playlist(session, parent);
        }
      }
      const current = session.resources.get(match[2]);
      if (!current || session.closed) throw problem('媒体会话已关闭', 410);
      current.lastSeen = this.now();
      if (current.kind === 'manifest') {
        const playlist = await this._playlist(session, current);
        res.writeHead(200, { 'Content-Type': 'application/vnd.apple.mpegurl; charset=utf-8',
          'Cache-Control': 'no-store', 'Content-Length': Buffer.byteLength(playlist.body) });
        res.end(req.method === 'HEAD' ? undefined : playlist.body);
      } else await this._resource(session, current, req, res);
    } catch (error) {
      if (!res.headersSent && !res.destroyed) {
        const status = Number.isInteger(error.status) && error.status >= 400 && error.status <= 599 ? error.status : 502;
        const message = error.status ? error.message : 'HLS 资源传输中断';
        res.writeHead(status, { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' });
        res.end(req.method === 'HEAD' ? undefined : message);
      } else if (!res.destroyed) res.destroy();
    }
    return true;
  }
}

module.exports = { HlsSessions };
