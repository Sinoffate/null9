// What Null9's server would do as an OpenID Connect client, plus a browser that signs in.
'use strict';
const http = require('http'), crypto = require('crypto');
const { chromium } = require('playwright');
process.env.NODE_TLS_REJECT_UNAUTHORIZED = '0'; // Authelia's made-up certificate, on this machine only.
process.removeAllListeners('warning');
const CALLBACK = 'http://127.0.0.1:4000/callback';
const sleep = ms => new Promise(r => setTimeout(r, ms));
const now = () => Date.now() / 1000;
const part = (t, i) => JSON.parse(Buffer.from(t.split('.')[i], 'base64url'));

const logouts = [];
const server = http.createServer((q, s) => {
  let body = '';
  q.on('data', d => (body += d)).on('end', () => {
    if (q.url.startsWith('/logout')) logouts.push({ at: now(), path: q.url, type: q.headers['content-type'], token: new URLSearchParams(body).get('logout_token') });
    s.setHeader('Cache-Control', 'no-store');
    s.end('ok');
  });
});

async function json(url, o = {}) {
  const r = await fetch(url, o), text = await r.text();
  let body; try { body = JSON.parse(text); } catch { body = text; }
  return { status: r.status, body };
}

class Client {
  constructor(id, secret, issuer) { Object.assign(this, { id, secret, issuer }); }
  async load() {
    this.meta = (await json(this.issuer.replace(/\/$/, '') + '/.well-known/openid-configuration')).body;
    this.keys = (await json(this.meta.jwks_uri)).body.keys || [];
    return this;
  }
  // Signature, issuer, receiver, time. The trial has to know that the tokens it reads are real.
  check(t, nonce) {
    const h = part(t, 0), c = part(t, 1), [a, b, sig] = t.split('.');
    const jwk = this.keys.find(k => k.kid === h.kid);
    const hash = { RS256: 'sha256' }[h.alg];
    if (!jwk || !hash) throw Error(`no public key for a token with ${h.alg}`);
    if (!crypto.verify(hash, Buffer.from(`${a}.${b}`), crypto.createPublicKey({ key: jwk, format: 'jwk' }), Buffer.from(sig, 'base64url'))) throw Error('bad signature');
    if (c.iss !== this.meta.issuer) throw Error(`issuer ${c.iss}`);
    if (![c.aud].flat().includes(this.id)) throw Error(`receiver ${c.aud}`);
    if (c.exp && c.exp < now()) throw Error('too old');
    if (nonce && c.nonce !== nonce) throw Error('nonce');
    return { h, c };
  }
  token(form) {
    return json(this.meta.token_endpoint, {
      method: 'POST', body: new URLSearchParams(form),
      headers: { Authorization: 'Basic ' + Buffer.from(`${encodeURIComponent(this.id)}:${encodeURIComponent(this.secret)}`).toString('base64') },
    });
  }
  renew(t) { return this.token({ grant_type: 'refresh_token', refresh_token: t }); }

  // `asked` is true when a password had to be typed. `extra` holds prompt and max_age.
  async signIn(context, name, extra = {}, scope = 'openid offline_access') {
    const verifier = crypto.randomBytes(32).toString('base64url'), nonce = crypto.randomBytes(16).toString('hex'), state = crypto.randomBytes(16).toString('hex');
    const start = now(), page = await context.newPage(), seen = [];
    const url = this.meta.authorization_endpoint + '?' + new URLSearchParams({
      client_id: this.id, response_type: 'code', redirect_uri: CALLBACK, scope, state, nonce, code_challenge_method: 'S256',
      code_challenge: crypto.createHash('sha256').update(verifier).digest('base64url'), ...extra,
    });
    try {
      await page.goto(url);
      const user = page.locator('#username:visible, #username-textfield:visible, input[name=uidField]:visible').first();
      const pass = page.locator('#password:visible, #password-textfield:visible, input[name=password]:visible').first();
      const send = page.locator('#kc-login:visible, #sign-in-button:visible, #openid-consent-authenticate:visible, button[type=submit]:visible').first();
      const consent = page.locator('#openid-consent-accept:visible, button:visible:text-is("Accept")').first();
      let asked = false;
      const end = Date.now() + 15000;
      while (!page.url().startsWith(CALLBACK)) {
        if (Date.now() > end) throw Error(`stuck at ${page.url()} after ${[...new Set(seen)]}: ${(await page.locator('body').innerText()).slice(0, 300)}`);
        try {
          const o = { timeout: 1500 };
          if (await consent.isVisible()) { seen.push('consent'); await consent.click(o); }
          else {
            const u = (await user.isVisible()) && (await user.isEditable()), p = await pass.isVisible();
            if (u) { seen.push('name'); await user.fill(name, o); }
            if (p) { seen.push('password'); asked = true; await pass.fill('trial-only', o); }
            if (u || p) { await send.click(o); await sleep(900); }
          }
        } catch (e) { if (!/Timeout|detached|closed|navigat/i.test(e.message)) throw e; }
        await sleep(400);
      }
      const back = new URL(page.url()).searchParams;
      if (back.get('error')) return { error: back.get('error'), text: back.get('error_description'), asked, seen };
      if (back.get('state') !== state) throw Error('state');
      const r = await this.token({ grant_type: 'authorization_code', code: back.get('code'), redirect_uri: CALLBACK, code_verifier: verifier });
      if (r.status !== 200) return { error: r.body, asked, seen };
      const { h, c } = this.check(r.body.id_token, nonce);
      return { asked, seen, start, alg: h.alg, claims: c, tokens: r.body, fresh: c.auth_time !== undefined && c.auth_time > start - 1 };
    } catch (e) { await page.screenshot({ path: `${__dirname}/run/stuck-${this.id}.png` }).catch(() => {}); throw e; } finally { await page.close(); }
  }
}

const listen = () => new Promise(r => server.listen(4000, '127.0.0.1', r));
module.exports = { Client, chromium, json, sleep, now, part, logouts, listen, close: () => server.close(), CALLBACK };
