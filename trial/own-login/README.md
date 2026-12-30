# Trial: signing in with a host's own login service

For [issue 758](https://github.com/Sinoffate/null9/issues/758). **This is a trial and never gets merged.** The findings are on the issue.

It starts Authentik 2026.11.1, Authelia 4.39.28 and Keycloak 26.8.4 in throwaway containers, and does what Null9's server would do as an OpenID
Connect client: sign in through a real browser, renew, disable and delete people, and collect logout messages. Every password in here is made up.

```sh
./start.sh                                 # Wipes run/ and the containers. Authentik needs about two minutes for its first start.
node try.js                                # All three, about two minutes. Or: node try.js keycloak
ONLY='^(disable|remove)' node try.js       # Only the steps whose name fits.
ONLY=fresh KINDS=30 node try.js            # A fresh sign-in with max_age=30 in place of 0.
docker compose down --volumes
```

It needs Docker with host networking, openssl, and Node with Playwright and Chromium. It uses ports 4000, 5432, 8080, 8443, 9091 and 9100 to 9302 on
127.0.0.1. `lib.js` turns off certificate checks, because the certificates are made up. The real server must never do that.

Trap: Authelia skips a change of its user file that comes shortly after another one ("watcher on cooldown"). Steps that run side by side can then show
a removal later than it was. Run `remove` alone to time it.
