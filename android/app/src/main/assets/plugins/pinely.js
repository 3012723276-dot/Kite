/*!
 * @name Pinely
 * @description 内置音源插件
 * @version 1.0.0
 * @author Pinely
 * @homepage https://musicfreepluginshub.2020818.xyz/plugins.json
 */

'use strict';

const { EVENT_NAMES, request, on, send } = globalThis.lx;

const PLUGINS_JSON_URL = 'https://musicfreepluginshub.2020818.xyz/plugins.json';
const QUALITYS = ['128k', '320k', 'flac', 'flac24bit'];
const LX_TO_MF_QUALITY = { '128k': 'low', '192k': 'standard', '320k': 'standard', flac: 'high', flac24bit: 'super', '24bit': 'super', hires: 'super' };
const ATTEMPT_TIMEOUT_MS = 6000;
const TOTAL_BUDGET_MS = 13000;

// 内嵌兜底列表（2026-12-26 抓取 plugins.json，仅 https；http 的网易/酷我/酷我_1/qq/mg 已剔除，
// 沙箱 HTTPS only 拉不到）。运行时会再拉 plugins.json 刷新，拉不到就用这份。
// 顺序即搜索优先级：音乐类在前，歌词/电台/需自备服务器的靠后。
const EMBEDDED_PLUGINS = [
  { name: '酷狗', url: 'https://gitee.com/kevinr/tvbox/raw/master/musicfree/plugins/kugou.js' },
  { name: 'W音乐', url: 'https://raw.githubusercontent.com/ThomasBy2025/musicfree/refs/heads/main/plugins/wy.js' },
  { name: '小秋音乐', url: 'https://gitee.com/kevinr/tvbox/raw/master/musicfree/plugins/xiaoqiu.js' },
  { name: '小枸音乐', url: 'https://gitee.com/kevinr/tvbox/raw/master/musicfree/plugins/xiaogou.js' },
  { name: '小芸音乐', url: 'https://gitee.com/kevinr/tvbox/raw/master/musicfree/plugins/xiaoyun.js' },
  { name: '小蜜音乐', url: 'https://gitee.com/kevinr/tvbox/raw/master/musicfree/plugins/xiaomi.js' },
  { name: '小蜗音乐', url: 'https://gitee.com/kevinr/tvbox/raw/master/musicfree/plugins/xiaowo.js' },
  { name: '歌曲宝', url: 'https://gitee.com/kevinr/tvbox/raw/master/musicfree/plugins/gequbao.js' },
  { name: '果核音乐', url: 'https://gitee.com/kevinr/tvbox/raw/master/musicfree/plugins/ghyinyue.js' },
  { name: '5sing', url: 'https://gitee.com/kevinr/tvbox/raw/master/musicfree/plugins/5sing.js' },
  { name: '爱听', url: 'https://gitee.com/kevinr/tvbox/raw/master/musicfree/plugins/at.js' },
  { name: '种子', url: 'https://gitee.com/kevinr/tvbox/raw/master/musicfree/plugins/zz.js' },
  { name: '好听轻音乐', url: 'https://gitee.com/kevinr/tvbox/raw/master/musicfree/plugins/htqyy.js' },
  { name: 'bilibili', url: 'https://gitee.com/maotoumao/MusicFreePlugins/raw/v0.1/dist/bilibili/index.js' },
  { name: '猫耳FM', url: 'https://gitee.com/maotoumao/MusicFreePlugins/raw/v0.1/dist/maoerfm/index.js' },
  { name: 'Audiomack', url: 'https://gitee.com/maotoumao/MusicFreePlugins/raw/v0.1/dist/audiomack/index.js' },
  { name: '快手', url: 'https://gitee.com/maotoumao/MusicFreePlugins/raw/v0.1/dist/kuaishou/index.js' },
  { name: '音悦台', url: 'https://gitee.com/maotoumao/MusicFreePlugins/raw/v0.1/dist/yinyuetai/index.js' },
  { name: 'Youtube', url: 'https://gitee.com/maotoumao/MusicFreePlugins/raw/v0.1/dist/youtube/index.js' },
  { name: '书音FM', url: 'https://gitee.com/kevinr/tvbox/raw/master/musicfree/plugins/shuyinfm.js' },
  { name: '六月听书', url: 'https://gitee.com/kevinr/tvbox/raw/master/musicfree/plugins/6yueting.js' },
  { name: 'W电台', url: 'https://cdn.jsdelivr.net/gh/GuGuMur/MusicFreePlugin-NeteaseRadio@master/dist/plugin.js' },
  { name: 'suno', url: 'https://gitee.com/maotoumao/MusicFreePlugins/raw/v0.1/dist/suno/index.js' },
  { name: 'udio', url: 'https://gitee.com/maotoumao/MusicFreePlugins/raw/v0.1/dist/udio/index.js' },
  { name: '歌词网', url: 'https://gitee.com/maotoumao/MusicFreePlugins/raw/v0.1/dist/geciwang/index.js' },
  { name: '歌词千寻', url: 'https://gitee.com/maotoumao/MusicFreePlugins/raw/v0.1/dist/geciqianxun/index.js' },
  { name: 'Navidrome', url: 'https://gitee.com/maotoumao/MusicFreePlugins/raw/v0.1/dist/navidrome/index.js' },
  { name: 'WebDAV', url: 'https://gitee.com/maotoumao/MusicFreePlugins/raw/v0.1/dist/webdav/index.js' },
];

let pluginList = EMBEDDED_PLUGINS.slice();
const loadedPlugins = new Map(); // url -> Promise<exports|null>
const deadPlugins = new Set(); // 本次运行加载/搜索失败的 url，不再重试

// ---------- lx.request 封装 ----------
function lxRequest(url, options) {
  return new Promise((resolve, reject) => {
    if (!/^https:\/\//i.test(url)) return reject(new Error('沙箱只允许 https: ' + url));
    request(url, options || {}, (err, resp) => {
      if (err) return reject(err instanceof Error ? err : new Error(String(err)));
      resolve(resp || {});
    });
  });
}

function withTimeout(promise, ms, label) {
  return Promise.race([
    promise,
    new Promise((_, reject) => setTimeout(() => reject(new Error((label || '操作') + '超时')), ms)),
  ]);
}

// ---------- MusicFree 插件依赖垫片 ----------
function makeAxios() {
  async function call(config) {
    config = config || {};
    let url = String(config.url || '');
    if (config.params && typeof config.params === 'object') {
      const qs = Object.keys(config.params)
        .filter(k => config.params[k] !== undefined && config.params[k] !== null)
        .map(k => encodeURIComponent(k) + '=' + encodeURIComponent(config.params[k]))
        .join('&');
      if (qs) url += (url.includes('?') ? '&' : '?') + qs;
    }
    const method = String(config.method || 'get').toUpperCase();
    const headers = Object.assign({}, axios.defaults.headers && axios.defaults.headers.common, config.headers || {});
    let body;
    if (config.data !== undefined && config.data !== null) {
      if (typeof config.data === 'string') body = config.data;
      else if (headers['Content-Type'] && /form-urlencoded/i.test(headers['Content-Type'])) {
        body = Object.keys(config.data).map(k => encodeURIComponent(k) + '=' + encodeURIComponent(config.data[k])).join('&');
      } else body = JSON.stringify(config.data);
    }
    const resp = await lxRequest(url, { method, headers, body });
    let data = resp.body;
    if (typeof data === 'string' && config.responseType !== 'text') {
      try { data = JSON.parse(data); } catch (e) { /* 保持文本 */ }
    }
    const result = { data, status: resp.statusCode, statusText: '', headers: resp.headers || {}, config };
    if (resp.statusCode >= 400 && !(config.validateStatus && config.validateStatus(resp.statusCode))) {
      const err = new Error('Request failed with status code ' + resp.statusCode);
      err.response = result;
      throw err;
    }
    return result;
  }
  function axios(config) { return call(config); }
  axios.get = (url, config) => call(Object.assign({}, config, { url, method: 'get' }));
  axios.post = (url, data, config) => call(Object.assign({}, config, { url, data, method: 'post' }));
  axios.put = (url, data, config) => call(Object.assign({}, config, { url, data, method: 'put' }));
  axios.delete = (url, config) => call(Object.assign({}, config, { url, method: 'delete' }));
  axios.head = (url, config) => call(Object.assign({}, config, { url, method: 'head' }));
  axios.create = (defaults) => {
    const inst = (config) => call(Object.assign({}, defaults, config));
    inst.get = (url, config) => call(Object.assign({}, defaults, config, { url, method: 'get' }));
    inst.post = (url, data, config) => call(Object.assign({}, defaults, config, { url, data, method: 'post' }));
    inst.defaults = defaults || {};
    inst.interceptors = { request: { use() {} }, response: { use() {} } };
    return inst;
  };
  axios.defaults = { headers: { common: {} } };
  axios.interceptors = { request: { use() {} }, response: { use() {} } };
  return axios;
}

// CryptoJS 子集：MD5 / AES(ECB,CBC + Pkcs7) / enc.Utf8,Hex,Base64，底层走 lx.utils.crypto
function makeCryptoJS() {
  const buffer = globalThis.lx.utils && globalThis.lx.utils.buffer;
  const crypto = globalThis.lx.utils && globalThis.lx.utils.crypto;
  function wordArray(bytes) {
    return {
      __bytes: bytes,
      sigBytes: bytes.length,
      toString(enc) {
        const buf = buffer.from(bytes);
        if (enc === CryptoJS.enc.Hex) return buffer.bufToString(buf, 'hex');
        if (enc === CryptoJS.enc.Base64) return buffer.bufToString(buf, 'base64');
        return buffer.bufToString(buf, 'utf-8');
      },
    };
  }
  function toBytes(input) {
    if (input && Array.isArray(input.__bytes)) return input.__bytes;
    if (typeof input === 'string') return Array.from(buffer.from(input, 'utf-8').__bytes || []);
    return [];
  }
  const CryptoJS = {
    enc: {
      Utf8: {
        parse: (s) => wordArray(toBytes(String(s))),
        stringify: (wa) => wa.toString(CryptoJS.enc.Utf8),
      },
      Hex: {
        parse: (s) => wordArray(Array.from(buffer.from(String(s), 'hex').__bytes || [])),
        stringify: (wa) => wa.toString(CryptoJS.enc.Hex),
      },
      Base64: {
        parse: (s) => wordArray(Array.from(buffer.from(String(s), 'base64').__bytes || [])),
        stringify: (wa) => wa.toString(CryptoJS.enc.Base64),
      },
    },
    mode: { ECB: 'ecb', CBC: 'cbc' },
    pad: { Pkcs7: 'pkcs7', NoPadding: 'nopadding' },
    MD5(data) {
      const text = typeof data === 'string' ? data : data.toString(CryptoJS.enc.Utf8);
      const hex = crypto.md5(text);
      return wordArray(Array.from(buffer.from(hex, 'hex').__bytes || []));
    },
    SHA1() { throw new Error('CryptoJS.SHA1 垫片未实现'); },
    SHA256() { throw new Error('CryptoJS.SHA256 垫片未实现'); },
    AES: {
      encrypt(data, key, cfg) {
        cfg = cfg || {};
        const mode = cfg.mode === 'cbc' ? 'cbc' : 'ecb';
        const buf = crypto.aesEncrypt(
          buffer.from(toBytes(data)), mode,
          buffer.from(toBytes(key)),
          cfg.iv ? buffer.from(toBytes(cfg.iv)) : buffer.from([]),
        );
        const bytes = Array.from(buf.__bytes || []);
        return { ciphertext: wordArray(bytes), toString: (enc) => wordArray(bytes).toString(enc || CryptoJS.enc.Base64) };
      },
      decrypt() { throw new Error('CryptoJS.AES.decrypt 垫片未实现'); },
    },
  };
  return CryptoJS;
}

function makeDayjs() {
  function dayjs(input) {
    const d = input === undefined ? new Date() : new Date(typeof input === 'number' && input < 1e12 ? input * 1000 : input);
    return {
      format(fmt) {
        const p = (n) => String(n).padStart(2, '0');
        return String(fmt || 'YYYY-MM-DD HH:mm:ss')
          .replace('YYYY', d.getFullYear()).replace('MM', p(d.getMonth() + 1)).replace('DD', p(d.getDate()))
          .replace('HH', p(d.getHours())).replace('mm', p(d.getMinutes())).replace('ss', p(d.getSeconds()));
      },
      unix: () => Math.floor(d.getTime() / 1000),
      valueOf: () => d.getTime(),
    };
  }
  dayjs.unix = (s) => dayjs(s * 1000);
  return dayjs;
}

const SHIMS = {
  axios: () => makeAxios(),
  'crypto-js': () => makeCryptoJS(),
  dayjs: () => makeDayjs(),
  qs: () => ({
    stringify: (o) => Object.keys(o || {}).map(k => encodeURIComponent(k) + '=' + encodeURIComponent(o[k])).join('&'),
    parse: (s) => Object.fromEntries(String(s).split('&').filter(Boolean).map(p => {
      const i = p.indexOf('=');
      return [decodeURIComponent(p.slice(0, i)), decodeURIComponent(p.slice(i + 1))];
    })),
  }),
  he: () => ({ decode: (s) => String(s), encode: (s) => String(s) }),
};

function mfRequire(name) {
  const factory = SHIMS[name];
  if (!factory) throw new Error('MusicFree 插件依赖未垫片: ' + name);
  const mod = factory();
  // 兼容 esModuleInterop 的 .default 取法
  if (mod && typeof mod === 'object' || typeof mod === 'function') {
    try { if (!mod.default) mod.default = mod; } catch (e) { /* 忽略 */ }
  }
  return mod;
}

const MF_ENV = {
  os: 'android',
  appVersion: '0.6.0',
  lang: 'zh-CN',
  getUserVariables: () => ({}),
};
globalThis.env = MF_ENV;

// ---------- 加载单个 MusicFree 插件 ----------
function loadPlugin(entry) {
  if (loadedPlugins.has(entry.url)) return loadedPlugins.get(entry.url);
  const promise = (async () => {
    const resp = await lxRequest(entry.url, { method: 'GET' });
    if (resp.statusCode !== 200 || typeof resp.body !== 'string' || resp.body.length < 10) {
      throw new Error(entry.name + ' 插件下载失败 HTTP ' + resp.statusCode);
    }
    const moduleObj = { exports: {} };
    const factory = eval(
      '(function (module, exports, require, env) {\n' + resp.body + '\n})'
    );
    factory(moduleObj, moduleObj.exports, mfRequire, MF_ENV);
    const plugin = moduleObj.exports && moduleObj.exports.default
      ? Object.assign({}, moduleObj.exports.default, moduleObj.exports)
      : moduleObj.exports;
    if (!plugin || (typeof plugin.search !== 'function' && typeof plugin.getMediaSource !== 'function')) {
      throw new Error(entry.name + ' 不是有效的 MusicFree 插件');
    }
    return plugin;
  })();
  loadedPlugins.set(entry.url, promise);
  promise.catch(() => { deadPlugins.add(entry.url); loadedPlugins.delete(entry.url); });
  return promise;
}

// ---------- 匹配 ----------
function normalize(s) {
  return String(s || '').toLowerCase()
    .replace(/[（(【\[][^）)】\]]*[）)】\]]/g, '')
    .replace(/[\s\-_·・,，.。'’"“”!！?？:：;；/\\|&＆+＋]/g, '');
}

function scoreItem(item, name, singer, intervalSec) {
  const title = normalize(item.title || item.name);
  const artist = normalize(item.artist || item.singer);
  const wantTitle = normalize(name);
  const wantArtist = normalize(singer);
  if (!title || !wantTitle) return -1;
  let score = 0;
  if (title === wantTitle) score += 100;
  else if (title.includes(wantTitle) || wantTitle.includes(title)) score += 60;
  else return -1;
  if (wantArtist) {
    if (artist && (artist.includes(wantArtist) || wantArtist.includes(artist))) score += 50;
    else if (artist) score -= 30;
  }
  const dur = Number(item.duration) || 0;
  const durSec = dur > 10000 ? dur / 1000 : dur;
  if (intervalSec && durSec) {
    const diff = Math.abs(durSec - intervalSec);
    if (diff <= 3) score += 20;
    else if (diff > 15) score -= 40;
  }
  return score;
}

async function tryPlugin(entry, musicInfo, mfQuality, wantLyric) {
  const plugin = await withTimeout(loadPlugin(entry), ATTEMPT_TIMEOUT_MS, entry.name + ' 加载');
  if (typeof plugin.search !== 'function') throw new Error(entry.name + ' 无 search');
  const query = (musicInfo.name || '') + ' ' + (musicInfo.singer || '');
  const result = await withTimeout(
    Promise.resolve(plugin.search(query.trim(), 1, 'music')),
    ATTEMPT_TIMEOUT_MS, entry.name + ' 搜索',
  );
  const list = (result && (result.data || result.list)) || [];
  if (!Array.isArray(list) || !list.length) throw new Error(entry.name + ' 无搜索结果');
  let best = null;
  let bestScore = 0;
  for (const item of list.slice(0, 20)) {
    const s = scoreItem(item, musicInfo.name, musicInfo.singer, Number(musicInfo.interval) || 0);
    if (s > bestScore) { bestScore = s; best = item; }
  }
  if (!best || bestScore < 60) throw new Error(entry.name + ' 无匹配歌曲');

  if (wantLyric) {
    if (typeof plugin.getLyric !== 'function') throw new Error(entry.name + ' 无 getLyric');
    const lyric = await withTimeout(
      Promise.resolve(plugin.getLyric(best)), ATTEMPT_TIMEOUT_MS, entry.name + ' 歌词',
    );
    const text = typeof lyric === 'string' ? lyric : (lyric && (lyric.rawLrc || lyric.lyric));
    if (!text) throw new Error(entry.name + ' 歌词为空');
    return { lyric: text, tlyric: (lyric && lyric.translation) || '' };
  }

  if (typeof plugin.getMediaSource !== 'function') throw new Error(entry.name + ' 无 getMediaSource');
  const media = await withTimeout(
    Promise.resolve(plugin.getMediaSource(best, mfQuality)),
    ATTEMPT_TIMEOUT_MS, entry.name + ' 取流',
  );
  let url = media && (media.url || (media.data && media.data.url));
  if (!url && best.url) url = best.url;
  if (!url || typeof url !== 'string') throw new Error(entry.name + ' 未返回播放链接');
  if (url.startsWith('http://')) url = 'https://' + url.slice(7);
  if (!url.startsWith('https://')) throw new Error(entry.name + ' 返回非 https 链接');
  return url;
}

async function aggregate(musicInfo, lxQuality, wantLyric) {
  const mfQuality = LX_TO_MF_QUALITY[lxQuality] || 'standard';
  const deadline = Date.now() + TOTAL_BUDGET_MS;
  const errors = [];
  for (const entry of pluginList) {
    if (deadPlugins.has(entry.url)) continue;
    if (Date.now() > deadline) break;
    try {
      return await tryPlugin(entry, musicInfo, mfQuality, wantLyric);
    } catch (e) {
      errors.push(entry.name + ': ' + (e && e.message || e));
      // 加载失败的插件本轮不再试（loadPlugin 已标记 dead）；搜索无结果不拉黑
    }
  }
  throw new Error('MusicFree 聚合无可用音源（' + errors.slice(0, 5).join('；') + '）');
}

// ---------- 运行时刷新插件列表 ----------
async function refreshPluginList() {
  try {
    const resp = await lxRequest(PLUGINS_JSON_URL, { method: 'GET' });
    const body = typeof resp.body === 'string' ? JSON.parse(resp.body) : resp.body;
    const remote = (body && body.plugins) || [];
    const httpsOnly = remote.filter(p => p && p.url && /^https:\/\//i.test(p.url));
    if (!httpsOnly.length) return;
    const known = new Map(pluginList.map(p => [p.url, p]));
    const merged = pluginList.slice();
    for (const p of httpsOnly) {
      if (!known.has(p.url)) merged.push({ name: p.name || p.url, url: p.url });
    }
    pluginList = merged;
    console.log('MusicFree 插件列表已刷新，共 ' + pluginList.length + ' 个 https 插件');
  } catch (e) {
    console.warn('MusicFree 插件列表刷新失败，用内嵌列表: ' + (e && e.message || e));
  }
}

// ---------- lx 事件 ----------
on(EVENT_NAMES.request, async ({ action, source, info }) => {
  const musicInfo = info && info.musicInfo;
  if (!musicInfo || !musicInfo.name) throw new Error('参数不完整');
  if (action === 'musicUrl') return aggregate(musicInfo, info.type || '320k', false);
  if (action === 'lyric') return aggregate(musicInfo, '320k', true);
  if (action === 'pic') throw new Error('MusicFree 聚合不提供封面');
  throw new Error('不支持的操作: ' + action);
});

const sources = {};
for (const key of ['wy', 'tx', 'kw', 'kg', 'mg']) {
  sources[key] = {
    name: 'Pinely',
    type: 'music',
    actions: ['musicUrl', 'lyric'],
    qualitys: QUALITYS,
  };
}
send(EVENT_NAMES.inited, { openDevTools: false, status: true, sources });
refreshPluginList();
