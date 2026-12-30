# Trial of a spare server

Scripts from the trial for issue #619. **Never merge this branch.** They are not a feature, and
the results are on the issue.

They need Docker, `ghostunnel` 1.12.1, and the server image built as `null9-server:trial`. Each
"machine" is a network namespace, and the server, database and media server come from
`deploy/compose.yaml`, with a second file on top of it. Everything is kept in `/tmp/t`.

| File | What it does |
| --- | --- |
| `start.sh`, `seed.py` | Two machines, certificates, the tunnel. Then accounts and messages |
| `spare.sh`, `files.sh` | Copies the database and the files through the tunnel |
| `attack.sh` | What someone at the other end of the tunnel, or beside it, can do |
| `takeover.sh`, `writer.py`, `compare.py` | Takes over while 20 people write, and counts what is missing |
| `gap.py` | An app that had seen more than the spare |
| `call.sh`, `server-trial.patch` | A call with real keys before and after. The patch also lets the server start on a database that can only be read |
| `banwait.sh` | Asks whether a spare has a change on its disk |
| `slowline.py`, `line.sh`, `again.sh` | A slow line between the machines, and swapping the roles |
| `paf.sh` | pg_auto_failover |
