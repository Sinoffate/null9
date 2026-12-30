// node try.js [service ...]   (ONLY=pattern runs only the steps whose name fits.)
//   Prints one JSON line for each finding and writes run/<service>.json.
'use strict';
const fs = require('fs'), path = require('path');
const { Client, chromium, sleep, now, part, logouts, listen, close, json } = require('./lib');
const services = require('./services');
const brief = r => `${r.status} ${r.body.error || 'ok'}${r.body.error_description ? ': ' + r.body.error_description.slice(0, 160) : ''}`;

async function run(service, browser) {
  const S = services[service], found = [], all = [], late = [];
  const note = (what, v) => { found.push({ what, ...v }); console.log(service.padEnd(10), what.padEnd(34), JSON.stringify(v)); };
  // Steps go side by side, each with its own person.
  const step = (what, f) => all.push(one(what, f));
  const one = async (what, f) => { if (process.env.ONLY && !new RegExp(process.env.ONLY).test(what)) return; try { await f(); } catch (e) { note(what, { ERROR: e.message.slice(0, 500) }); } };
  const device = () => browser.newContext({ ignoreHTTPSErrors: true });
  let n = 0; const person = async () => { const u = `p${Date.now().toString(36)}${n++}`; await S.add(u); return u; };
  const signedIn = async (c, u, ctx, extra, scope) => { const r = await c.signIn(ctx || await device(), u, extra, scope); if (r.error) throw Error(`sign-in: ${JSON.stringify(r)}`); return r; };
  // Asks to renew twice a second until it is refused. Keeps a new token as Null9 would.
  const until = async (c, token, from, limit) => {
    let last, times = 0;
    while (now() - from < limit) {
      last = await c.renew(token);
      if (last.status !== 200) return { refused: true, seconds: +(now() - from).toFixed(1), answer: brief(last), renewed_first: times, token };
      times++; token = last.body.refresh_token || token; await sleep(500);
    }
    const info = await json(c.meta.userinfo_endpoint, { headers: { Authorization: `Bearer ${last.body.access_token}` } });
    return { refused: false, seconds: limit, renewals: times, userinfo: `${info.status} ${JSON.stringify(info.body).slice(0, 120)}`, token };
  };
  const messages = (since, sub, devices) => logouts.filter(l => l.at >= since && l.token && part(l.token, 1).sub === sub).map(l => {
    const c = part(l.token, 1);
    return { after: +(l.at - since).toFixed(1), header: part(l.token, 0), claims: Object.keys(c), for_device: devices.findIndex(d => d.claims.sid === c.sid), aud: c.aud, lives: c.exp - c.iat, events: c.events };
  });
  const ids = service === 'authelia' ? ['null9', 'null9-signed'] : ['null9'];
  if (!process.env.ONLY) await S.setup();

  for (const id of ids) {
    const c = await S.client(id), tag = id === 'null9' ? '' : ` (${id})`;
    if (!tag) note('discovery', { issuer: c.meta.issuer, algs: c.meta.id_token_signing_alg_values_supported, backchannel: c.meta.backchannel_logout_supported, with_sid: c.meta.backchannel_logout_session_supported });

    step('renewal tokens' + tag, async () => {
      const u = await person(), r = await signedIn(c, u), t0 = r.tokens.refresh_token;
      const plain = await signedIn(c, u, null, {}, 'openid');
      const a = await c.renew(t0), b = await c.renew(a.body.refresh_token || t0);
      const again = await c.renew(t0), newest = await c.renew(b.body.refresh_token || t0), once_more = await c.renew(b.body.refresh_token || t0);
      note('renewal tokens' + tag, { given: !!t0, without_offline_access: !!plain.tokens.refresh_token, new_each_time: !!a.body.refresh_token && a.body.refresh_token !== t0, first: brief(a), second: brief(b), old_one_again: brief(again), newest_after_that: brief(newest), and_again: brief(once_more), claims: Object.keys(r.claims), id_token_on_renewal: !!a.body.id_token, lifetime: r.tokens.refresh_expires_in });
    });

    if (!tag) step('fresh sign-in', async () => {
      const u = await person(), ctx = await device();
      const P = { prompt: 'login' }, M = { max_age: '0' }, N = { max_age: '30' };
      // Another app signs in first. Keycloak keeps no browser session for a sign-in that only wants offline_access.
      await signedIn(c, u, ctx, {}, 'openid');
      const kinds = process.env.KINDS === '30' ? [['prompt', P], ['with 30', { ...P, ...N }], ['with 30, at once', { ...P, ...N }], ['with 30, later', { ...P, ...N }, 32], ['only 30, later', N, 32]] : [['no question', {}], ['prompt', P], ['prompt again', P], ['no question again', {}], ['both', { ...P, ...M }], ['both again', { ...P, ...M }], ['max_age', M], ['max_age again', M], ['prompt at the end', P]];
      for (const [k, extra, wait] of kinds) {
        await sleep(1000 * (wait || 2));
        const r = await c.signIn(ctx, u, extra).catch(e => ({ error: e.message.slice(0, 250) }));
        note('fresh sign-in: ' + k, r.error ? r : { password_asked: r.asked, auth_time: r.claims.auth_time !== undefined, fresh: r.fresh, age: +(r.start - r.claims.auth_time).toFixed(0), seen: r.seen.join() });
      }
    });

    for (const how of ['disable', 'remove']) step(how + tag, async () => {
      const u = await person(), d = [await signedIn(c, u), await signedIn(c, u)], t = now();
      await S[how](u);
      const r = await Promise.all(d.map(x => until(c, x.tokens.refresh_token, t, 25)));
      await sleep(3000);
      note(how + tag, { devices: r.map(({ token, ...x }) => x), logout_messages: messages(t, d[0].claims.sub, d) });
      const s = await c.signIn(await device(), u).catch(() => ({ error: 'no way in' }));
      note(how + tag + ', new sign-in', { let_in: !s.error });
      if (S.restart) late.push(async () => { const a = await c.renew(r[1].token); note(how + tag + ', after a restart', { answer: brief(a) }); });
      if (how === 'disable') { await S.enable(u); await sleep(3000); note('enabled again' + tag, { old_token: brief(await c.renew(r[0].token)) }); if (S.restart) await S.disable(u); }
    });

    if (!tag) step('signed out there', async () => {
      const u = await person(), ctxs = [await device(), await device()], d = [];
      for (const x of ctxs) { await signedIn(c, u, x, {}, 'openid'); d.push(await signedIn(c, u, x)); }
      const p = await ctxs[0].newPage(), t = now();
      if (service === 'authelia') { await p.goto(S.base + '/logout'); }
      else if (service === 'authentik') { await p.goto(S.base + '/flows/-/default/invalidation/'); }
      else await p.goto(`${c.meta.end_session_endpoint}?${new URLSearchParams({ id_token_hint: d[0].tokens.id_token })}`);
      await sleep(1500); if (await p.locator('#kc-logout').isVisible()) await p.locator('#kc-logout').click();
      await sleep(4000);
      const r = []; for (const x of d) r.push(brief(await c.renew(x.tokens.refresh_token)));
      note('signed out by the person', { page: p.url().slice(0, 90), first_device: r[0], other_device: r[1], logout_messages: messages(t, d[0].claims.sub, d) });
      if (S.endSessions) {
        const t2 = now(); await S.endSessions(u); await sleep(5000);
        note('sessions ended by the host', { first_device: brief(await c.renew(d[0].tokens.refresh_token)), other_device: brief(await c.renew(d[1].tokens.refresh_token)), logout_messages: messages(t2, d[0].claims.sub, d) });
      }
    });
  }
  if (S.rotate) step('one use each', async () => { // Changes the whole realm, so it waits for the others.
    await Promise.all(all.slice(0, -1)); await S.rotate(true);
    try {
      const c = await S.client('null9'), r = await signedIn(c, await person()), t0 = r.tokens.refresh_token, a = await c.renew(t0);
      note('one use each', { first: brief(a), old_one_again: brief(await c.renew(t0)), newest_after_that: brief(await c.renew(a.body.refresh_token)) });
    } finally { await S.rotate(false); }
    await S.fewScopes(); const c = await S.client('null9'), r = await signedIn(c, await person());
    note('without profile and email', { claims: Object.keys(r.claims) });
  });
  if (S.leave && !process.env.ONLY) step('left the group', async () => {
    const c = await S.client('null9'), u = await person();
    await Promise.all(all.slice(0, -1)); // The group would keep the others out.
    await S.leave(u, true);
    try {
      const d = await signedIn(c, u), t = now(); await S.leave(u, false);
      const { token, ...r } = await until(c, d.tokens.refresh_token, t, 10), s = await c.signIn(await device(), u).catch(() => ({ error: 1 }));
      note('left the group', { ...r, new_sign_in: !s.error, logout_messages: messages(t, d.claims.sub, [d]) });
    } finally { await S.unbind(); }
  });
  await Promise.all(all);
  if (late.length) { S.restart(); await sleep(6000); for (const f of late) await f(); }
  fs.writeFileSync(path.join(__dirname, 'run', service + '.json'), JSON.stringify(found, null, 1));
}

(async () => {
  await listen();
  const browser = await chromium.launch(), names = process.argv.slice(2);
  await Promise.all((names.length ? names : Object.keys(services).filter(k => k !== 'compose')).map(s => run(s, browser).catch(e => console.log(s, 'FAILED', e.message.slice(0, 600)))));
  await browser.close(); close();
})();
