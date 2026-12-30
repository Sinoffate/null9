// How each login service is set up, and how someone is added, disabled and deleted in it.
'use strict';
const fs = require('fs'), path = require('path'), { execFileSync } = require('child_process');
const { Client, json, CALLBACK } = require('./lib');
const SECRET = 'trial-only-secret';
const ok = r => { if (r.status >= 300) throw Error(`${r.status} ${JSON.stringify(r.body).slice(0, 400)}`); return r.body; };
const compose = (...a) => execFileSync('docker', ['compose', ...a], { cwd: __dirname, stdio: 'pipe' });

const keycloak = {
  base: 'https://127.0.0.1:8443',
  async api(method, p, body) {
    const t = ok(await json(`${this.base}/realms/master/protocol/openid-connect/token`, { method: 'POST', body: new URLSearchParams({ grant_type: 'password', client_id: 'admin-cli', username: 'admin', password: 'trial-only' }) }));
    return ok(await json(`${this.base}/admin/realms${p}`, { method, body: body && JSON.stringify(body), headers: { Authorization: `Bearer ${t.access_token}`, 'Content-Type': 'application/json' } }));
  },
  async setup() {
    try { await this.api('DELETE', '/trial'); } catch { /* first run */ }
    await this.api('POST', '', { realm: 'trial', enabled: true, sslRequired: 'none' });
    for (const [clientId, extra] of [['null9', {}]])
      await this.api('POST', '/trial/clients', {
        clientId, secret: SECRET, redirectUris: [CALLBACK], standardFlowEnabled: true, directAccessGrantsEnabled: false, frontchannelLogout: false,
        attributes: { 'backchannel.logout.url': 'http://127.0.0.1:4000/logout/keycloak', 'backchannel.logout.session.required': 'true', 'backchannel.logout.revoke.offline.tokens': 'true', 'pkce.code.challenge.method': 'S256' }, ...extra,
      });
  },
  client(id = 'null9') { return new Client(id, SECRET, `${this.base}/realms/trial`).load(); },
  async add(name) { await this.api('POST', '/trial/users', { username: name, email: `${name}@example.com`, firstName: 'T', lastName: 'T', enabled: true, credentials: [{ type: 'password', value: 'trial-only' }] }); },
  async id(name) { return (await this.api('GET', `/trial/users?exact=true&username=${name}`))[0].id; },
  async enable(name, enabled = true) { await this.api('PUT', `/trial/users/${await this.id(name)}`, { enabled }); },
  async disable(name) { await this.enable(name, false); },
  async remove(name) { await this.api('DELETE', `/trial/users/${await this.id(name)}`); },
  async endSessions(name) { await this.api('POST', `/trial/users/${await this.id(name)}/logout`); },
  async fewScopes() {
    const id = (await this.api('GET', '/trial/clients?clientId=null9'))[0].id;
    for (const x of await this.api('GET', `/trial/clients/${id}/default-client-scopes`)) if (x.name !== 'basic') await this.api('DELETE', `/trial/clients/${id}/default-client-scopes/${x.id}`);
  },
  async rotate(on) { await this.api('PUT', '/trial', { revokeRefreshToken: on, refreshTokenMaxReuse: 0 }); },
};

const authentik = {
  base: 'https://127.0.0.1:9143',
  async api(method, p, body) { return ok(await json(`${this.base}/api/v3${p}`, { method, body: body && JSON.stringify(body), headers: { Authorization: 'Bearer trial-only-token', 'Content-Type': 'application/json' } })); },
  async setup() {
    const flow = async s => (await this.api('GET', `/flows/instances/${s}/`)).pk;
    const maps = (await this.api('GET', '/propertymappings/provider/scope/?page_size=100')).results.filter(m => ['openid', 'offline_access'].includes(m.scope_name)).map(m => m.pk);
    const key = (await this.api('GET', '/crypto/certificatekeypairs/?has_key=true')).results[0].pk;
    for (const [id, extra] of [['null9', {}]]) {
      const old = (await this.api('GET', `/providers/oauth2/?client_id=${id}`)).results[0];
      if (old) { await this.api('DELETE', `/core/applications/${id}/`); await this.api('DELETE', `/providers/oauth2/${old.pk}/`); }
      const provider = await this.api('POST', '/providers/oauth2/', {
        name: id, client_id: id, client_secret: SECRET, client_type: 'confidential', grant_types: ['authorization_code', 'refresh_token'], signing_key: key, property_mappings: maps,
        authorization_flow: await flow('default-provider-authorization-implicit-consent'), invalidation_flow: await flow('default-provider-invalidation-flow'),
        redirect_uris: [{ matching_mode: 'strict', url: CALLBACK }], logout_uri: 'http://127.0.0.1:4000/logout/authentik', logout_method: 'backchannel', ...extra,
      });
      await this.api('POST', '/core/applications/', { name: id, slug: id, provider: provider.pk });
    }
  },
  client(id = 'null9') { return new Client(id, SECRET, `${this.base}/application/o/${id}/`).load(); },
  async add(name) {
    const u = await this.api('POST', '/core/users/', { username: name, name, email: `${name}@example.com`, is_active: true, path: 'users' });
    await this.api('POST', `/core/users/${u.pk}/set_password/`, { password: 'trial-only' });
  },
  async id(name) { return (await this.api('GET', `/core/users/?username=${name}`)).results[0].pk; },
  async enable(name, on = true) { await this.api('PATCH', `/core/users/${await this.id(name)}/`, { is_active: on }); },
  async disable(name) { await this.enable(name, false); },
  async remove(name) { await this.api('DELETE', `/core/users/${await this.id(name)}/`); },
  // Only members of a group may use Null9, and this person leaves it.
  async leave(name, join) {
    const app = (await this.api('GET', '/core/applications/null9/')).pk, user = await this.id(name);
    if (join) {
      this.group = (await this.api('POST', '/core/groups/', { name: `null9 ${name}` })).pk;
      await this.api('POST', `/core/groups/${this.group}/add_user/`, { pk: user });
      this.binding = (await this.api('POST', '/policies/bindings/', { target: app, group: this.group, order: 0 })).pk;
    } else await this.api('POST', `/core/groups/${this.group}/remove_user/`, { pk: user });
  },
  async unbind() { await this.api('DELETE', `/policies/bindings/${this.binding}/`); },
  async endSessions(name) { for (const s of (await this.api('GET', `/core/authenticated_sessions/?user__username=${name}`)).results) await this.api('DELETE', `/core/authenticated_sessions/${s.uuid}/`); },
};

const file = path.join(__dirname, 'run/authelia/users.yml');
const authelia = {
  base: 'https://127.0.0.1:9091', people: {},
  // Rewrites the file in place, as an editor on the host would.
  save() {
    const hash = fs.readFileSync(path.join(path.dirname(file), 'hash'), 'utf8').trim();
    fs.writeFileSync(file, 'users:\n' + Object.entries({ first: true, ...this.people }).map(([n, on]) => `  ${n}:\n    disabled: ${!on}\n    displayname: ${n}\n    password: "${hash}"\n    email: ${n}@example.com\n`).join(''));
  },
  async setup() {},
  client(id = 'null9') { return new Client(id, SECRET, this.base).load(); },
  async add(name) { this.people[name] = true; this.save(); // Twice, as a change soon after another one gets skipped.
    await new Promise(r => setTimeout(r, 1500)); this.save(); await new Promise(r => setTimeout(r, 1000)); },
  async enable(name) { this.people[name] = true; this.save(); },
  async disable(name) { this.people[name] = false; this.save(); },
  async remove(name) { delete this.people[name]; this.save(); },
  restart() { compose('restart', 'authelia'); },
};
module.exports = { keycloak, authentik, authelia, compose };
