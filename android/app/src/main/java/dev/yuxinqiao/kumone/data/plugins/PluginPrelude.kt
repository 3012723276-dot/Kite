package dev.yuxinqiao.kumone.data.plugins

/**
 * JavaScript prelude evaluated in every plugin's QuickJS context before the
 * plugin script itself. It builds the whole host surface scripts see —
 * `lx.*` (lx-music custom-source protocol), `kite.*` (native Pinely
 * plugins), `console`, timers and a few web APIs QuickJS lacks — on top of
 * six host primitives the Kotlin side binds (all `String` in/out, so the
 * QuickJS binding never has to map JS functions or objects):
 *
 * - `__pinelyHostLog(level, message)`
 * - `__pinelyHostFetch(url, optionsJson) -> Promise<jsonString>`
 * - `__pinelyHostDelay(ms) -> Promise<void>`
 * - `__pinelyHostMd5(text) -> hex`
 * - `__pinelyHostAes(payloadJson) -> jsonString`
 * - `__pinelyHostRsa(payloadJson) -> jsonString`
 *
 * Keeping handler registries (`lx.on('request')`, `kite.register`) on the
 * JS side is deliberate: Kotlin invokes them by evaluating
 * `__pinely.callLx(json)` / `__pinely.callNative(name, json)` and awaiting
 * the JSON string result, instead of holding JS function handles.
 *
 * `lx.env` / `lx.version` match iOS (`mobile` / `2.0.0`) so bundled
 * scripts take the same branches they take on iOS.
 */
internal object PluginPrelude {

    val script: String = """
    'use strict';
    globalThis.self = globalThis;
    globalThis.__pinely = {
      lxHandler: null,
      nativeHandlers: {},
      initedSources: null,
      scriptInfo: { name: '', rawScript: '' },
      setScriptInfo: function (json) {
        try { this.scriptInfo = JSON.parse(json); } catch (e) {}
        if (globalThis.lx) globalThis.lx.currentScriptInfo = this.scriptInfo;
      },
      declarationsJson: function () {
        return JSON.stringify(this.initedSources || {});
      },
      handlerInfoJson: function () {
        return JSON.stringify({
          lx: typeof this.lxHandler === 'function',
          native: Object.keys(this.nativeHandlers),
          inited: this.initedSources !== null
        });
      },
      callLx: async function (requestJson) {
        if (typeof this.lxHandler !== 'function') {
          throw new Error('Plugin has no lx request handler');
        }
        var result = await this.lxHandler(JSON.parse(requestJson));
        return JSON.stringify({ value: result === undefined ? null : result });
      },
      callNative: async function (name, payloadJson) {
        var handler = this.nativeHandlers[name];
        if (typeof handler !== 'function') {
          throw new Error('Plugin has no ' + name + ' handler');
        }
        var request = JSON.parse(payloadJson);
        var result = await new Promise(function (resolve, reject) {
          var settled = false;
          function done(err, value) {
            if (settled) return;
            settled = true;
            if (err) reject(err instanceof Error ? err : new Error(String(err && err.message || err)));
            else resolve(value);
          }
          var returned;
          try {
            returned = handler(request, done);
          } catch (e) {
            done(e);
            return;
          }
          if (returned !== undefined && returned !== null) {
            if (typeof returned.then === 'function') {
              returned.then(function (v) { done(null, v); }, function (e) { done(e); });
            } else {
              done(null, returned);
            }
          }
        });
        if (typeof result === 'string') return JSON.stringify({ url: result });
        if (result === undefined || result === null) {
          throw new Error('Plugin returned an invalid result');
        }
        return JSON.stringify(result);
      }
    };

    globalThis.console = {
      log: function () { __pinelyHostLog('info', Array.prototype.map.call(arguments, String).join(' ')); },
      info: function () { __pinelyHostLog('info', Array.prototype.map.call(arguments, String).join(' ')); },
      warn: function () { __pinelyHostLog('warning', Array.prototype.map.call(arguments, String).join(' ')); },
      error: function () { __pinelyHostLog('error', Array.prototype.map.call(arguments, String).join(' ')); },
      debug: function () { __pinelyHostLog('info', Array.prototype.map.call(arguments, String).join(' ')); }
    };

    // Timers. QuickJS has none; lx scripts occasionally retry with delays.
    // One-shot only, clamped: a pending host job keeps evaluate() waiting,
    // so an unbounded timer would wedge the session until the watchdog.
    (function () {
      var nextId = 1;
      var cancelled = {};
      function schedule(fn, ms, args) {
        var id = nextId++;
        var delay = Math.min(Math.max(Number(ms) || 0, 0), 5000);
        __pinelyHostDelay(delay).then(function () {
          if (cancelled[id]) { delete cancelled[id]; return; }
          try { fn.apply(null, args); } catch (e) {
            __pinelyHostLog('error', 'timer error: ' + String(e && e.message || e));
          }
        });
        return id;
      }
      globalThis.setTimeout = function (fn, ms) {
        return schedule(fn, ms, Array.prototype.slice.call(arguments, 2));
      };
      globalThis.clearTimeout = function (id) { cancelled[id] = true; };
      // No repeating timers: fire once, like setTimeout.
      globalThis.setInterval = function (fn, ms) {
        return schedule(fn, ms, Array.prototype.slice.call(arguments, 2));
      };
      globalThis.clearInterval = function (id) { cancelled[id] = true; };
    })();

    // --- byte / base64 / utf8 helpers (lx.utils.buffer surface) ---
    var __pinelyBytes = (function () {
      var b64chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
      function bytesToBase64(bytes) {
        var out = '';
        for (var i = 0; i < bytes.length; i += 3) {
          var a = bytes[i], b = bytes[i + 1], c = bytes[i + 2];
          out += b64chars[a >> 2];
          out += b64chars[((a & 3) << 4) | ((b || 0) >> 4)];
          out += b === undefined ? '=' : b64chars[((b & 15) << 2) | ((c || 0) >> 6)];
          out += c === undefined ? '=' : b64chars[c & 63];
        }
        return out;
      }
      function base64ToBytes(text) {
        var clean = String(text).replace(/[^A-Za-z0-9+/=]/g, '');
        var bytes = [];
        for (var i = 0; i < clean.length; i += 4) {
          var a = b64chars.indexOf(clean[i]), b = b64chars.indexOf(clean[i + 1]);
          var c = b64chars.indexOf(clean[i + 2]), d = b64chars.indexOf(clean[i + 3]);
          bytes.push((a << 2) | (b >> 4));
          if (clean[i + 2] !== '=') bytes.push(((b & 15) << 4) | (c >> 2));
          if (clean[i + 3] !== '=') bytes.push(((c & 3) << 6) | d);
        }
        return bytes;
      }
      function utf8Bytes(text) {
        var encoded = unescape(encodeURIComponent(String(text)));
        var bytes = [];
        for (var i = 0; i < encoded.length; i++) bytes.push(encoded.charCodeAt(i));
        return bytes;
      }
      function bytesToUtf8(bytes) {
        var text = '';
        for (var i = 0; i < bytes.length; i++) text += String.fromCharCode(bytes[i]);
        try { return decodeURIComponent(escape(text)); } catch (e) { return text; }
      }
      function bytesToHex(bytes) {
        return bytes.map(function (b) {
          var h = b.toString(16);
          return h.length < 2 ? '0' + h : h;
        }).join('');
      }
      function hexToBytes(text) {
        var bytes = [];
        var s = String(text);
        for (var i = 0; i + 1 < s.length; i += 2) bytes.push(parseInt(s.substr(i, 2), 16));
        return bytes;
      }
      function makeBuffer(bytes) {
        return {
          __bytes: bytes,
          length: bytes.length,
          toString: function (encoding) {
            if (encoding === 'base64') return bytesToBase64(bytes);
            if (encoding === 'hex') return bytesToHex(bytes);
            return bytesToUtf8(bytes);
          }
        };
      }
      function toBytes(input, encoding) {
        if (input === null || input === undefined) return [];
        if (Array.isArray(input)) return input.slice();
        if (typeof input === 'object' && Array.isArray(input.__bytes)) return input.__bytes.slice();
        if (encoding === 'base64') return base64ToBytes(input);
        if (encoding === 'hex') return hexToBytes(input);
        return utf8Bytes(input);
      }
      return {
        bytesToBase64: bytesToBase64,
        base64ToBytes: base64ToBytes,
        utf8Bytes: utf8Bytes,
        bytesToUtf8: bytesToUtf8,
        makeBuffer: makeBuffer,
        toBytes: toBytes
      };
    })();

    if (typeof globalThis.atob !== 'function') {
      globalThis.atob = function (text) {
        return __pinelyBytes.bytesToUtf8(__pinelyBytes.base64ToBytes(text));
      };
      globalThis.btoa = function (text) {
        return __pinelyBytes.bytesToBase64(__pinelyBytes.utf8Bytes(text));
      };
    }
    if (typeof globalThis.TextEncoder !== 'function') {
      globalThis.TextEncoder = function () {};
      globalThis.TextEncoder.prototype.encode = function (text) {
        return new Uint8Array(__pinelyBytes.utf8Bytes(text || ''));
      };
      globalThis.TextDecoder = function () {};
      globalThis.TextDecoder.prototype.decode = function (input) {
        var bytes = input ? Array.prototype.slice.call(new Uint8Array(input.buffer || input)) : [];
        return __pinelyBytes.bytesToUtf8(bytes);
      };
    }

    // Minimal URL / URLSearchParams (QuickJS ships neither).
    if (typeof globalThis.URLSearchParams !== 'function') {
      globalThis.URLSearchParams = function (init) {
        this._pairs = [];
        if (typeof init === 'string') {
          var query = init.charAt(0) === '?' ? init.slice(1) : init;
          if (query) {
            var parts = query.split('&');
            for (var i = 0; i < parts.length; i++) {
              var eq = parts[i].indexOf('=');
              var k = eq < 0 ? parts[i] : parts[i].slice(0, eq);
              var v = eq < 0 ? '' : parts[i].slice(eq + 1);
              this._pairs.push([decodeURIComponent(k.replace(/\+/g, ' ')),
                                decodeURIComponent(v.replace(/\+/g, ' '))]);
            }
          }
        } else if (init && typeof init === 'object') {
          for (var key in init) this._pairs.push([key, String(init[key])]);
        }
      };
      URLSearchParams.prototype.get = function (name) {
        for (var i = 0; i < this._pairs.length; i++) {
          if (this._pairs[i][0] === name) return this._pairs[i][1];
        }
        return null;
      };
      URLSearchParams.prototype.has = function (name) { return this.get(name) !== null; };
      URLSearchParams.prototype.set = function (name, value) {
        this.delete(name);
        this._pairs.push([name, String(value)]);
      };
      URLSearchParams.prototype.append = function (name, value) {
        this._pairs.push([name, String(value)]);
      };
      URLSearchParams.prototype.delete = function (name) {
        this._pairs = this._pairs.filter(function (p) { return p[0] !== name; });
      };
      URLSearchParams.prototype.toString = function () {
        return this._pairs.map(function (p) {
          return encodeURIComponent(p[0]) + '=' + encodeURIComponent(p[1]);
        }).join('&');
      };
    }
    if (typeof globalThis.URL !== 'function') {
      globalThis.URL = function (href, base) {
        var text = String(href);
        if (base && !/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(text)) {
          var b = new URL(base);
          text = text.charAt(0) === '/'
            ? b.protocol + '//' + b.host + text
            : b.protocol + '//' + b.host + b.pathname.replace(/[^/]*$/, '') + text;
        }
        var match = /^([a-zA-Z][a-zA-Z0-9+.-]*:)\/\/([^/?#]*)([^?#]*)(\?[^#]*)?(#.*)?/.exec(text);
        if (!match) throw new Error('Invalid URL: ' + text);
        this.protocol = match[1].toLowerCase();
        this.host = match[2];
        var colon = this.host.lastIndexOf(':');
        this.hostname = colon > 0 ? this.host.slice(0, colon) : this.host;
        this.port = colon > 0 ? this.host.slice(colon + 1) : '';
        this.pathname = match[3] || '/';
        this.search = match[4] || '';
        this.hash = match[5] || '';
        this.origin = this.protocol + '//' + this.host;
        this.href = this.origin + this.pathname + this.search + this.hash;
        this.searchParams = new URLSearchParams(this.search);
      };
      URL.prototype.toString = function () { return this.href; };
    }

    // --- host fetch wrappers ---
    function __pinelyHostRequest(url, options) {
      var opts = {};
      if (options && typeof options === 'object') {
        if (options.method) opts.method = String(options.method);
        if (options.headers) opts.headers = options.headers;
        if (options.body !== undefined && options.body !== null) {
          opts.body = typeof options.body === 'string'
            ? options.body : JSON.stringify(options.body);
        }
        if (options.form) opts.form = options.form;
      }
      return __pinelyHostFetch(String(url), JSON.stringify(opts)).then(function (json) {
        var result = JSON.parse(json);
        if (result.error) throw new Error(result.error);
        return result;
      });
    }

    // Minimal fetch() for scripts that expect the web API. Same sandbox:
    // HTTPS only, credential headers stripped host-side.
    if (typeof globalThis.fetch !== 'function') {
      globalThis.fetch = function (url, options) {
        return __pinelyHostRequest(url, options || {}).then(function (result) {
          var headers = result.headers || {};
          return {
            ok: result.statusCode >= 200 && result.statusCode < 300,
            status: result.statusCode,
            headers: {
              get: function (name) {
                var lower = String(name).toLowerCase();
                for (var key in headers) {
                  if (key.toLowerCase() === lower) return headers[key];
                }
                return null;
              }
            },
            text: function () { return Promise.resolve(result.body || ''); },
            json: function () { return Promise.resolve(JSON.parse(result.body || 'null')); }
          };
        });
      };
    }

    // --- lx-music host surface ---
    globalThis.lx = {
      EVENT_NAMES: { request: 'request', inited: 'inited', updateAlert: 'updateAlert' },
      version: '2.0.0',
      env: 'mobile',
      currentScriptInfo: __pinely.scriptInfo,
      on: function (event, handler) {
        if (event === 'request') __pinely.lxHandler = handler;
      },
      send: function (event, payload) {
        if (event === 'inited' && payload && payload.sources) {
          __pinely.initedSources = payload.sources;
        } else if (event === 'updateAlert') {
          __pinelyHostLog('info', 'updateAlert: ' + JSON.stringify(payload || {}));
        }
      },
      request: function (url, options, callback) {
        if (typeof options === 'function') { callback = options; options = {}; }
        var cancelled = false;
        __pinelyHostRequest(url, options || {}).then(function (result) {
          if (cancelled || typeof callback !== 'function') return;
          var body = result.body;
          try { body = JSON.parse(result.body); } catch (e) {}
          callback(null, {
            statusCode: result.statusCode,
            headers: result.headers || {},
            body: body
          });
        }, function (err) {
          if (cancelled || typeof callback !== 'function') return;
          callback(err instanceof Error ? err : new Error(String(err)), null);
        });
        return function () { cancelled = true; };
      },
      utils: {
        buffer: {
          from: function (input, encoding) {
            return __pinelyBytes.makeBuffer(__pinelyBytes.toBytes(input, encoding));
          },
          bufToString: function (buf, encoding) {
            return __pinelyBytes.makeBuffer(__pinelyBytes.toBytes(buf)).toString(encoding);
          }
        },
        crypto: {
          md5: function (text) {
            if (text && typeof text === 'object') {
              text = __pinelyBytes.bytesToUtf8(__pinelyBytes.toBytes(text));
            }
            return __pinelyHostMd5(String(text));
          },
          aesEncrypt: function (data, mode, key, iv) {
            var payload = {
              data: __pinelyBytes.toBytes(data),
              mode: String(mode || 'ecb'),
              key: __pinelyBytes.toBytes(key),
              iv: iv ? __pinelyBytes.toBytes(iv) : []
            };
            var result = JSON.parse(__pinelyHostAes(JSON.stringify(payload)));
            if (result.error) throw new Error(result.error);
            return __pinelyBytes.makeBuffer(result.data);
          },
          rsaEncrypt: function (data, key) {
            var payload = {
              data: __pinelyBytes.toBytes(data),
              key: String(key)
            };
            var result = JSON.parse(__pinelyHostRsa(JSON.stringify(payload)));
            if (result.error) throw new Error(result.error);
            return __pinelyBytes.makeBuffer(result.data);
          }
        }
      }
    };

    // --- native Pinely plugin surface (iOS kite.*) ---
    globalThis.kite = {
      log: function (level, message) {
        __pinelyHostLog(String(level || 'info'), String(message));
      },
      register: function (handlers) {
        if (!handlers || typeof handlers !== 'object') return;
        var names = ['resolveAudioSource', 'search', 'playlist', 'comments', 'lyrics'];
        for (var i = 0; i < names.length; i++) {
          if (typeof handlers[names[i]] === 'function') {
            __pinely.nativeHandlers[names[i]] = handlers[names[i]];
          }
        }
      },
      fetch: function (url, options, callback) {
        if (typeof options === 'function') { callback = options; options = null; }
        __pinelyHostRequest(url, options || {}).then(function (result) {
          if (typeof callback === 'function') {
            callback(null, { status: result.statusCode, body: result.body });
          }
        }, function (err) {
          if (typeof callback === 'function') {
            callback(err instanceof Error ? err.message : String(err), null);
          }
        });
      }
    };
    """.trimIndent()
}
