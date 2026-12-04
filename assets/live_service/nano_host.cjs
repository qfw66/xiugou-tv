'use strict';

const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const http = require('node:http');
const https = require('node:https');
const crypto = require('node:crypto');
const zlib = require('node:zlib');
const net = require('node:net');

const MAX_SCRIPT = 2 * 1024 * 1024;
const MAX_DOCUMENT = 4 * 1024 * 1024;
const MAX_STORAGE = 1024 * 1024;
const MAX_WAIT = 45000;
const FORMATS = new Set(['utf8', 'hex', 'base64']);
const CAPABILITIES = new Set(['http', 'crypto', 'storage', 'scheduler', 'media.hls']);

function fail(message, status = 400) {
  const error = new Error(message);
  error.status = status;
  return error;
}

function declarationOf(script) {
  if (typeof script !== 'string' || Buffer.byteLength(script) > MAX_SCRIPT) {
    throw fail('脚本正文无效或超过大小限制');
  }
  const match = /^\s*\/\*\s*nanoTV-declaration\s+([\s\S]*?)\*\//.exec(script);
  let declaration;
  try { declaration = JSON.parse(match?.[1]); } catch (_) {
    throw fail('脚本缺少有效的 nanoTV 声明');
  }
  const manifest = declaration.manifest;
  if (declaration.declarationVersion !== 1 || manifest?.apiVersion !== 3 ||
      declaration.requires?.hostSDK !== '2.2' ||
      typeof manifest.id !== 'string' || !/^[a-zA-Z0-9._-]{1,100}$/.test(manifest.id) ||
      typeof manifest.name !== 'string' || typeof manifest.version !== 'string' ||
      !Array.isArray(manifest.networkHosts) || !Array.isArray(manifest.capabilities) ||
      manifest.capabilities.some((name) => !CAPABILITIES.has(name))) {
    throw fail('此 nanoTV 声明版本或能力不受支持');
  }
  for (const host of manifest.networkHosts) {
    if (typeof host !== 'string' || !/^\.?[a-zA-Z0-9](?:[a-zA-Z0-9.-]*[a-zA-Z0-9])?$/.test(host)) {
      throw fail('脚本的网络域名声明无效');
    }
  }
  return declaration;
}

function bytes(value, encoding) {
  if (typeof value !== 'string' || !FORMATS.has(encoding)) throw fail('无效的字节编码参数');
  if (encoding === 'hex' && (!/^[a-f0-9]*$/i.test(value) || value.length % 2)) {
    throw fail('无效的十六进制内容');
  }
  if (encoding === 'base64' && (!/^[a-zA-Z0-9+/_-]*={0,2}$/.test(value) || value.replace(/=+$/, '').length % 4 === 1)) {
    throw fail('无效的 Base64 内容');
  }
  const result = Buffer.from(value, encoding);
  if (result.length > MAX_DOCUMENT) throw fail('字节内容超过大小限制');
  return result;
}

function boundedInteger(value, minimum, maximum, label) {
  if (!Number.isSafeInteger(value) || value < minimum || value > maximum) throw fail(label);
  return value;
}

function copyJSON(value) {
  const text = JSON.stringify(value);
  if (typeof text !== 'string' || Buffer.byteLength(text) > MAX_STORAGE) throw fail('存储数据无效或过大');
  return JSON.parse(text);
}

function createStorage(directory) {
  if (typeof directory !== 'string' || !path.isAbsolute(directory)) throw fail('脚本存储目录无效');
  const root = path.resolve(directory);
  fs.mkdirSync(root, { recursive: true });
  if (!fs.lstatSync(root).isDirectory() || fs.lstatSync(root).isSymbolicLink()) throw fail('脚本存储目录无效');
  const file = path.join(root, 'state.json');
  let values = Object.create(null);
  if (fs.existsSync(file)) {
    if (!fs.lstatSync(file).isFile() || fs.lstatSync(file).isSymbolicLink() || fs.statSync(file).size > MAX_STORAGE) {
      throw fail('脚本存储文件无效');
    }
    const restored = JSON.parse(fs.readFileSync(file, 'utf8'));
    if (!restored || typeof restored !== 'object' || Array.isArray(restored)) throw fail('脚本存储文件无效');
    Object.assign(values, restored);
  }
  function keyOf(key) {
    if (typeof key !== 'string' || !/^[a-zA-Z0-9._:-]{1,128}$/.test(key)) throw fail('脚本存储键无效');
    return key;
  }
  return Object.freeze({
    get(key) {
      const value = values[keyOf(key)];
      return value === undefined ? null : copyJSON(value);
    },
    set(key, value) {
      key = keyOf(key);
      const next = Object.assign(Object.create(null), values, { [key]: copyJSON(value) });
      const text = JSON.stringify(next);
      if (Buffer.byteLength(text) > MAX_STORAGE) throw fail('脚本存储空间不足');
      const pending = path.join(root, '.state-' + crypto.randomBytes(8).toString('hex') + '.tmp');
      try {
        fs.writeFileSync(pending, text, { encoding: 'utf8', flag: 'wx' });
        fs.renameSync(pending, file);
        values = next;
      } finally {
        if (fs.existsSync(pending)) fs.unlinkSync(pending);
      }
    },
  });
}

function hostMatches(hostname, patterns) {
  const hostnameLower = hostname.toLowerCase();
  return patterns.some((pattern) => {
    const p = pattern.toLowerCase();
    return p.startsWith('.') ? hostnameLower === p.slice(1) || hostnameLower.endsWith(p) : hostnameLower === p;
  });
}

function validateURL(raw, patterns) {
  let url;
  try { url = new URL(raw); } catch (_) { throw fail('网络请求地址无效'); }
  if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password || url.hash ||
      net.isIP(url.hostname.replace(/^\[|\]$/g, '')) ||
      url.hostname === 'localhost' || url.hostname.endsWith('.localhost') ||
      !hostMatches(url.hostname, patterns)) {
    throw fail('网络请求不在脚本声明的域名内', 403);
  }
  return url;
}

// HTTP 字节传输与插件编码分开，便于核对两种网络接口的一致性。
function createTransport(activeRequests) {
  return function transport(request) {
    return new Promise((resolve, reject) => {
      const parsed = new URL(request.url);
      const client = parsed.protocol === 'https:' ? https : http;
      const outgoing = client.request(parsed, {
        method: request.method,
        headers: request.headers,
        timeout: request.timeoutSeconds * 1000,
      }, (incoming) => {
        const chunks = [];
        let size = 0;
        incoming.on('data', (block) => {
          size += block.length;
          if (size > MAX_DOCUMENT) {
            outgoing.destroy(fail('网络响应超过大小限制'));
          } else chunks.push(block);
        });
        incoming.on('end', () => resolve({
          status: incoming.statusCode,
          headers: incoming.headers,
          body: Buffer.concat(chunks),
        }));
        incoming.on('error', reject);
        incoming.on('aborted', () => reject(fail('网络响应提前结束')));
      });
      const deadline = setTimeout(() => outgoing.destroy(fail('脚本网络请求超时', 504)), request.timeoutSeconds * 1000);
      activeRequests.add(outgoing);
      outgoing.on('timeout', () => outgoing.destroy(fail('脚本网络请求超时', 504)));
      outgoing.on('error', reject);
      outgoing.on('close', () => { clearTimeout(deadline); activeRequests.delete(outgoing); });
      outgoing.end(request.body);
    });
  };
}

function createHTTP(declaration, transport, isClosed) {
  const patterns = declaration.manifest.networkHosts;
  const credentialPatterns = Array.isArray(declaration.permissions?.credentialHosts)
    ? declaration.permissions.credentialHosts : [];
  return async function request(input) {
    if (isClosed()) throw fail('脚本服务已关闭');
    if (!input || typeof input !== 'object') throw fail('脚本网络参数无效');
    let url = validateURL(input.url, patterns);
    let method = String(input.method || 'GET').toUpperCase();
    if (!['GET', 'HEAD', 'POST'].includes(method)) throw fail('不支持的脚本请求方法');
    let body = input.body === undefined ? undefined : bytes(input.body, input.bodyEncoding || 'utf8');
    if (body && method !== 'POST') throw fail('此请求方法不能携带正文');
    const responseEncoding = input.responseEncoding || 'utf8';
    if (!FORMATS.has(responseEncoding)) throw fail('无效的响应编码');
    const seconds = Number(input.timeoutSeconds ?? 15);
    if (!Number.isFinite(seconds) || seconds <= 0 || seconds > 30) throw fail('无效的脚本请求超时');
    let headers = Object.create(null);
    for (const [name, value] of Object.entries(input.headers || {})) {
      if (typeof value !== 'string' || /[\r\n\0]/.test(value) ||
          !/^[A-Za-z0-9!#$%&'*+.^_|~-]+$/.test(name) ||
          ['host', 'connection', 'content-length', 'transfer-encoding'].includes(name.toLowerCase())) {
        throw fail('脚本请求头无效');
      }
      headers[name.toLowerCase()] = value;
    }
    // 控制响应只取明文传输，避免 Node 原生 HTTP 返回未解压内容。
    headers['accept-encoding'] = 'identity';
    const deadline = Date.now() + seconds * 1000;
    for (let redirects = 0; ; redirects++) {
      if (isClosed()) throw fail('脚本服务已关闭');
      const remaining = (deadline - Date.now()) / 1000;
      if (remaining <= 0) throw fail('脚本网络请求超时', 504);
      const reply = await transport({ url: url.href, method, headers, body, timeoutSeconds: remaining });
      if (isClosed()) throw fail('脚本服务已关闭');
      const responseHeaders = Object.fromEntries(Object.entries(reply.headers || {}).map(([k, v]) => [k.toLowerCase(), v]));
      const data = Buffer.isBuffer(reply.body) ? reply.body : Buffer.from(reply.body || '');
      if (data.length > MAX_DOCUMENT) throw fail('网络响应超过大小限制');
      if (![301, 302, 303, 307, 308].includes(reply.status)) {
        const encoding = String(responseHeaders['content-encoding'] || '').toLowerCase();
        let content = data;
        if (encoding === 'gzip') content = zlib.gunzipSync(data, { maxOutputLength: MAX_DOCUMENT });
        else if (encoding === 'deflate') content = zlib.inflateSync(data, { maxOutputLength: MAX_DOCUMENT });
        else if (encoding === 'br') content = zlib.brotliDecompressSync(data, { maxOutputLength: MAX_DOCUMENT });
        else if (encoding && encoding !== 'identity') throw fail('不支持的网络响应压缩');
        return { ok: true, status: reply.status, headers: responseHeaders, body: content.toString(responseEncoding) };
      }
      if (redirects >= 3 || typeof responseHeaders.location !== 'string') throw fail('脚本网络重定向失败');
      const next = validateURL(new URL(responseHeaders.location, url).href, patterns);
      if (next.origin !== url.origin && !hostMatches(next.hostname, credentialPatterns)) {
        headers = Object.fromEntries(Object.entries(headers).filter(([key]) =>
          ['user-agent', 'referer', 'accept', 'accept-language', 'content-type', 'accept-encoding'].includes(key)));
      }
      if (reply.status === 303 || ((reply.status === 301 || reply.status === 302) && method === 'POST')) {
        method = 'GET';
        body = undefined;
      }
      url = next;
    }
  };
}

async function createNanoHost(envelope, options = {}) {
  if (!envelope || envelope.mode !== 'nano') throw fail('无效的 nanoTV 宿主启动模式');
  const declaration = declarationOf(envelope.script);
  const port = boundedInteger(envelope.port, 1024, 65535, '本机服务端口无效');
  const route = envelope.route || '/live.m3u';
  if (typeof route !== 'string' || !/^\/(?!\/)[a-zA-Z0-9_./-]{0,190}$/.test(route) ||
      route.split('/').includes('..') || route.startsWith('/_nano_')) throw fail('本机订阅路径无效');
  const query = envelope.query === undefined ? { source: 'bk' } : copyJSON(envelope.query);
  if (!query || typeof query !== 'object' || Array.isArray(query) ||
      (query.source !== undefined && !['auto', 'device', 'bk', 'jce'].includes(query.source))) {
    throw fail('脚本播放参数无效');
  }
  const origin = 'http://127.0.0.1:' + port;
  const activeRequests = new Set();
  const intervals = new Map();
  const sleeps = new Map();
  let closed = false;
  let started = false;
  let context;
  let service;
  let server;
  let rows = [];
  const transport = options.request || createTransport(activeRequests);
  const request = createHTTP(declaration, transport, () => closed);
  const HlsSessions = options.HlsSessions || require('./nano_hls.cjs').HlsSessions;
  function invoke(method, args = []) {
    if (typeof service?.[method] !== 'function') return undefined;
    context.__nanoCallMethod = method;
    context.__nanoCallArgs = args;
    try {
      return vm.runInContext('nanoService[__nanoCallMethod](...__nanoCallArgs)', context, { timeout: 1000 });
    } finally {
      delete context.__nanoCallMethod;
      delete context.__nanoCallArgs;
    }
  }
  let sessions;
  function allowedPatterns(requested, permitted) {
    if (!Array.isArray(requested) || requested.some((name) => typeof name !== 'string' ||
        !permitted.some((limit) => name.toLowerCase() === limit.toLowerCase() ||
          limit.startsWith('.') && hostMatches(name.replace(/^\./, '').toLowerCase(), [limit])))) {
      throw fail('媒体主机超出脚本声明范围', 403);
    }
    return [...requested];
  }
  function checkedMedia(value) {
    if (!value || typeof value !== 'object') throw fail('媒体会话参数无效');
    const networkHosts = declaration.manifest.networkHosts;
    const mediaHosts = declaration.permissions?.mediaHosts || networkHosts;
    const credentialHosts = declaration.permissions?.mediaCredentialHosts || [];
    const result = { ...value,
      allowedHosts: allowedPatterns(value.allowedHosts || mediaHosts, mediaHosts),
      credentialHosts: allowedPatterns(value.credentialHosts || [], credentialHosts),
    };
    if (typeof value.refresh === 'function') {
      result.refresh = async () => checkedMedia(await value.refresh());
    }
    return result;
  }
  const unsupportedCrypto = () => { throw fail('当前宿主未实现此设备加密契约，请使用 BK 线路', 422); };
  const storage = createStorage(envelope.storageDir);
  const host = Object.freeze({
    now: () => Date.now(),
    randomHex(count) {
      return crypto.randomBytes(boundedInteger(count, 0, 4096, '随机字节长度无效')).toString('hex');
    },
    log() {},
    http: Object.freeze({ request }),
    bytes: Object.freeze({
      convert(value, from, to) {
        if (!FORMATS.has(to)) throw fail('无效的目标编码');
        return bytes(value, from).toString(to);
      },
    }),
    crypto: Object.freeze({
      digest(algorithm, value) {
        if (!['md5', 'sha1', 'sha256'].includes(algorithm)) throw fail('不支持的摘要算法');
        return crypto.createHash(algorithm).update(bytes(value, 'utf8')).digest('hex');
      },
      gzip(value) { return zlib.gzipSync(bytes(value, 'base64')).toString('base64'); },
      gunzip(value) { return zlib.gunzipSync(bytes(value, 'base64'), { maxOutputLength: MAX_DOCUMENT }).toString('base64'); },
      seal: unsupportedCrypto,
      open: unsupportedCrypto,
      rsaEncrypt: unsupportedCrypto,
    }),
    storage,
    scheduler: Object.freeze({
      every(name, ms, callback) {
        if (closed || typeof name !== 'string' || name.length > 128 || typeof callback !== 'function') {
          throw fail('无效的脚本计时任务');
        }
        boundedInteger(ms, 10, 86400000, '脚本计时间隔无效');
        if (!intervals.has(name) && intervals.size >= 64) throw fail('脚本计时任务过多');
        clearInterval(intervals.get(name));
        intervals.set(name, setInterval(() => {
          if (closed) return;
          try { Promise.resolve(callback()).catch(() => {}); } catch (_) {}
        }, ms));
      },
      cancel(name) { clearInterval(intervals.get(name)); intervals.delete(name); },
      sleep(ms) {
        boundedInteger(ms, 0, 30000, '脚本等待时间无效');
        if (closed) return Promise.reject(fail('脚本服务已关闭'));
        if (sleeps.size >= 64) return Promise.reject(fail('脚本等待任务过多'));
        return new Promise((resolve, reject) => {
          const timer = setTimeout(() => { sleeps.delete(timer); resolve(); }, ms);
          sleeps.set(timer, reject);
        });
      },
    }),
    media: Object.freeze({
      openHLS(value) { if (closed) throw fail('脚本服务已关闭'); return sessions.openHLS(checkedMedia(value)); },
      isOpen: (id) => !closed && sessions.isOpen(id),
    }),
  });
  const native = Object.freeze({
    randomHex: host.randomHex,
    log() {},
    http(serialized, callback) {
      if (typeof callback !== 'function') throw fail('网络回调无效');
      let value;
      try { value = JSON.parse(serialized); } catch (_) { throw fail('网络参数不是 JSON'); }
      request(value).then((response) => callback(JSON.stringify(response)), () =>
        callback(JSON.stringify({ ok: false, error: '脚本网络请求失败' }))).catch(() => {});
    },
  });
  context = vm.createContext({ native, console: Object.freeze({ log() {}, warn() {}, error() {} }) }, {
    name: 'approved-nano-service', codeGeneration: { strings: false, wasm: false },
  });
  new vm.Script(envelope.script, { filename: 'approved-nano-service.js' }).runInContext(context, { timeout: 1000 });
  service = context.nanoService;
  for (const key of ['id', 'name', 'version', 'apiVersion']) {
    if (service?.manifest?.[key] !== declaration.manifest[key]) throw fail('脚本运行清单与声明不一致');
  }
  for (const key of ['networkHosts', 'capabilities']) {
    if (JSON.stringify(service?.manifest?.[key]) !== JSON.stringify(declaration.manifest[key])) {
      throw fail('脚本运行清单与声明不一致');
    }
  }
  if (typeof service?.channels !== 'function' || typeof service?.resolve !== 'function') {
    throw fail('脚本缺少频道或解析入口');
  }
  sessions = new HlsSessions({
    origin,
    onEvent(event) {
      if (closed) return;
      try { Promise.resolve(invoke('mediaActivity', [copyJSON(event), host])).catch(() => {}); } catch (_) {}
    },
  });
  function m3uValue(value) { return String(value || '').replace(/[\x00-\x1f\x7f"]/g, ' ').slice(0, 500); }
  function playlist() {
    return '#EXTM3U\n' + rows.map((row) =>
      '#EXTINF:-1 tvg-id="' + m3uValue(row.tvgID || row.id) + '" tvg-logo="' + m3uValue(row.logo) +
      '" group-title="' + m3uValue(row.group) + '",' + m3uValue(row.name) + '\n' +
      origin + '/_nano_channel/' + encodeURIComponent(row.id) + '.m3u8\n').join('');
  }
  async function resolveChannel(channelID) {
    if (closed || !rows.some((row) => row.id === channelID)) throw fail('频道不存在', 404);
    let timeout;
    try {
      const result = await Promise.race([
        Promise.resolve(invoke('resolve', [{ channelID, query: copyJSON(query) }, host])),
        new Promise((_, reject) => { timeout = setTimeout(() => reject(fail('频道解析超时', 504)), MAX_WAIT); }),
      ]);
      const url = new URL(result?.url);
      if (url.origin !== origin || !url.pathname.startsWith('/_nano_hls/') ||
          !result.sessionID || !sessions.isOpen(result.sessionID)) throw fail('脚本没有创建有效的本机媒体会话', 502);
      return result;
    } finally { clearTimeout(timeout); }
  }
  async function serve(req, res) {
    try {
      if (closed || req.headers.host !== '127.0.0.1:' + port ||
          !['GET', 'HEAD'].includes(req.method) || req.headers['transfer-encoding'] ||
          (req.headers['content-length'] && req.headers['content-length'] !== '0')) throw fail('无效的本机请求');
      if (await sessions.handle(req, res)) return;
      const url = new URL(req.url, origin);
      if (url.origin !== origin || url.search || url.hash) throw fail('无效的频道请求');
      if (url.pathname === route) {
        const body = playlist();
        res.writeHead(200, { 'Content-Type': 'audio/x-mpegurl; charset=utf-8', 'Cache-Control': 'no-store', 'Content-Length': Buffer.byteLength(body) });
        res.end(req.method === 'HEAD' ? undefined : body);
        return;
      }
      const match = /^\/_nano_channel\/([^/]+)\.m3u8$/.exec(url.pathname);
      if (!match) throw fail('请求路径不存在', 404);
      const result = await resolveChannel(decodeURIComponent(match[1]));
      res.writeHead(302, { Location: result.url, 'Cache-Control': 'no-store' });
      res.end();
    } catch (error) {
      if (!res.headersSent) {
        res.writeHead([400, 403, 404, 422, 504].includes(error?.status) ? error.status : 502,
          { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' });
      }
      res.end(req.method === 'HEAD' ? undefined : '频道服务暂不可用');
    }
  }
  async function start() {
    if (closed) throw fail('脚本服务已关闭');
    if (started) return { origin, route, channels: rows.length };
    try {
      await invoke('start', [host]);
      const channels = await invoke('channels', [host]);
      if (!Array.isArray(channels) || channels.length === 0 || channels.length > 4096) throw fail('脚本没有有效频道');
      const ids = new Set();
      rows = channels.map((channel) => {
        if (!channel || typeof channel.id !== 'string' || !channel.id || channel.id.length > 128 ||
            /[\x00-\x1f\x7f]/.test(channel.id) || ids.has(channel.id) || typeof channel.name !== 'string') {
          throw fail('脚本频道标识无效或重复');
        }
        ids.add(channel.id);
        return { id: channel.id, name: channel.name, group: channel.group, tvgID: channel.tvgID, logo: channel.logo };
      });
      server = http.createServer((req, res) => { void serve(req, res); });
      server.requestTimeout = 60000;
      server.headersTimeout = 10000;
      server.keepAliveTimeout = 3000;
      await new Promise((resolve, reject) => {
        server.once('error', reject);
        server.listen(port, '127.0.0.1', () => { server.removeListener('error', reject); resolve(); });
      });
      started = true;
      return { origin, route, channels: rows.length };
    } catch (error) {
      await close();
      throw error;
    }
  }
  async function close() {
    if (closed) return;
    try { await invoke('stop', [host]); } catch (_) {}
    closed = true;
    for (const timer of intervals.values()) clearInterval(timer);
    intervals.clear();
    for (const [timer, reject] of sleeps) { clearTimeout(timer); reject(fail('脚本服务已关闭')); }
    sleeps.clear();
    for (const active of activeRequests) active.destroy(fail('脚本服务已关闭'));
    activeRequests.clear();
    await sessions.close();
    if (server) {
      server.closeAllConnections();
      await new Promise((resolve) => server.close(resolve));
    }
  }
  return { start, close, resolveChannel, service, host, declaration };
}

async function main() {
  const blocks = [];
  let length = 0;
  for await (const block of process.stdin) {
    length += block.length;
    if (length > MAX_SCRIPT * 2) throw fail('启动输入过大');
    blocks.push(block);
  }
  const host = await createNanoHost(JSON.parse(Buffer.concat(blocks).toString('utf8')));
  const result = await host.start();
  process.stdout.write(JSON.stringify({ type: 'ready', mode: 'nano', port: new URL(result.origin).port, channels: result.channels }) + '\n');
  const stop = () => { void host.close().finally(() => { process.exitCode = 0; }); };
  process.once('SIGINT', stop);
  process.once('SIGTERM', stop);
}

module.exports = { createNanoHost };
if (require.main === module) {
  main().catch(() => {
    process.stderr.write('nanoTV 服务启动失败，请核对脚本声明、运行时或本机端口。\n');
    process.exitCode = 1;
  });
}
