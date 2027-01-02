# Plex trial

This tries what [watching Plex together](../../docs/watch-together.md) needs from Plex, for
[#529](https://github.com/Sinoffate/null9/issues/529). Nothing here is part of the app. It answers:

- Does the token that Plex gives for someone else's server open the whole account? If it does, this
  part needs a new design.
- Do the ids of servers and films have the form that the design expects?
- Can a server be reached over HTTPS with a checked certificate, and read from?
- Which kinds of picture and sound do the films have, and does the server offer them as H.264 and AAC?

## Running it

It needs only Python 3.9 or newer:

```sh
python3 -I tests/plex/trial.py
```

Plex's own page opens in the browser, where the person signs in. The trial never sees the password.

Whoever runs it needs a server of their own in their account, and one that someone else shares with
them. Only that one comes with a token for someone else's server.

It writes `plex-trial.txt`, which has no names, addresses, titles or tokens. It changes nothing in Plex.
It reads 4 MB of one film, and asks the server to change one into
another kind for a moment, in up to four ways until one works.

- The account's token goes only to Plex, or to a server that the person owns if Plex lists that token for it.
- It stays in memory. At the end the trial signs itself out, which ends the token.

## Test

```sh
python3 -I tests/plex/test_trial.py
```

It uses a made-up Plex and no network.

## Results

2027-01-02, with one server of their own and one of someone else:

| Question | Answer |
| --- | --- |
| Does the token for someone else's server open the account? | No. It differs from the account's, and Plex answers 401 to all three requests. |
| And the token for one's own server? | It is the account's token, so it opens the account. |
| Ids | Servers have 40 characters, 0 to 9 and a to f. Films have up to 10 digits. |
| Reaching a server | Both answer over HTTPS with a checked certificate. Some of their addresses never answer, so the app has to try several. |
| Reading a file | Works on both, faster than a film needs. |
| Kinds | H.264, H.265 and older kinds of picture, and seven kinds of sound. Many films are not H.264 with AAC. |
| The film as H.264 and AAC | **Open.** Both answered 400. The request named no system, which other programs always do. The trial tries four ways now. |
