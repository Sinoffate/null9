# Debug logs

What the app and the server write down about themselves, so that a fault can be found
afterwards. This is a design. The [last section](#order) says what is built.

## What is missing today

- The app keeps nothing. After a dropped call, a failed share or a crash there is only what the
  person remembers. The media library's own log is off, because it can hold server addresses and
  parts of messages.
- The server writes a line for each request and for its own faults, but nothing ties the two
  together. "Request failed" doesn't say which request.
- The server doesn't say which version started, or why an app's live connection ended.
- A health check writes a line every 30 seconds, and says nothing when all is well.

## Never in a log

This holds for the app and the server, at every level of detail:

- Passwords, setup codes, two-factor and recovery codes, PINs, tokens and invites
- Call keys, device keys, the codes that people compare, and any message about keys
- Text that someone wrote: messages, drafts, searches, statuses, pokes, names of any kind
- Sound, pictures, and the names or contents of files
- What is on the computer: window titles, programs, games, device names, folders
- Addresses: of servers, people, and links. In the app also ids of people, servers, channels and
  messages
- The text of an error that comes from outside our own code, because it can hold any of these

The server's log differs in two ways, because the person who runs the server can read all of this
in the database anyway:

- It holds a few random ids: of an account whose deletion failed, and of a shared file that is
  missing from the disk.
- It holds the text of errors from its own database, disk and media server. Without that, nobody
  could tell a full disk from a wrong setting. From the database it takes only the summary, because
  the details can hold a refused row. From the media server it takes the kind of error and the
  system's own reason, never the error's text, which can name an address.

The media server and Caddy write network addresses, as [self-hosting](self-hosting.md) says.

## How the app keeps to that

Leaving things out by searching the text for secrets fails as soon as someone forgets a case. So
the app's log takes no free text at all:

- Each kind of entry is a class with typed fields: numbers, yes or no, lengths of time, and names
  from a fixed list in our code. No field is a `String` that a caller fills in.
- A request is logged as its method, the pattern of its path, status, time taken and the server's
  number for it. The pattern keeps only words from a fixed list, and anything else becomes `*`:
  `/channels/*/messages`. What follows a `?` is dropped.
- A fault is logged as its type and the stack trace, never its message. From the trace, only
  lines that name a place in the app's or a library's code are kept.
- Where a fault from the system helps, its number is kept, such as Windows error 5.

A test sends made-up secrets through each kind of entry and fails if one comes out.

## What the app writes down

| About | Entries |
| --- | --- |
| The start | Version, system and its version, whether the last run ended normally |
| The server | Requests that failed or took over 2 seconds, the live connection opening and closing with its code, waits before trying again |
| Calls | Joining, being in the call, lost connections and leaving, with how long each took, why it failed, and how many people |
| Quality | Ping, loss and jitter, only when they get bad and when they recover |
| Sharing | Start, encoder, whether sound goes along, and why it ended |
| Sound | Microphone missing or blocked, and working again |
| Updates | Each step, and why one failed |
| Faults | Every error that nothing caught |

Muting, talking and typing are left out: they say what a person did, and rarely explain a fault.

## Where the app keeps it

In two files of at most 512 KB in the app's own folder. When one is full, the older is replaced.
Entries older than 7 days are deleted when the app starts. Without a file, the log of a crash
would be lost with the app.

It is on from the start, because a fault rarely waits until someone turns a log on. A switch turns
it off and deletes both files. The log says when this device was in a call, so removing an
account from the device deletes it too.

**The app never sends it.** Under "Updates", also before signing in, people read all of it, then copy
it, save it to a file, or delete it. What they save is exactly the text they saw. There is no
button that sends it anywhere, and no server to send it to.

Writing must never slow a call or break the app. Entries are gathered and written about once a
second, and a disk that is full or fails turns the log off without a word.

## What the server writes down

- Each request gets a random number. It is on every line that belongs to the request, and in the
  answer as `x-request-id`. The app writes the same number down, so one line in someone's log
  leads to the fault on the server. The server ignores a number that comes with a request.
- The version, when it starts and stops.
- Live connections: that one ended, why, and how long it lasted. Not whose it was.
- Health checks only when they fail.
- A part of the server that crashed: the place in the code, never the message, which can hold
  anything.

It keeps going to the container's log, with the limit of 30 MB that
[compose.yaml](../deploy/compose.yaml) sets. Nobody can read it from the app.

## Left out

- Sending logs or crash reports anywhere by itself
- The logs of LiveKit, the media library and the share program, which write addresses
- A more detailed level that logs more private things

## Order

Each is a pull request of its own.

1. This design, agreed with `security-engineer` (done)
2. The server (done): numbers for requests, the version, live connections, health checks, crashes, and
   no address in errors from the media server
3. The app (done): the log, its file, faults, and the page in the settings
4. The app: requests and the live connection
5. The app: calls, sharing, sound and updates
