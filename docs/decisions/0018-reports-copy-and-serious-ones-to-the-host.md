# 0018: Keep a copy of what is reported, and send the most serious reports only to the host

**Status:** Proposed, 2026-12-30. The conditions come from the design review by
`security-engineer` in [#512](https://github.com/Sinoffate/null9/issues/512).

## Context

People need a way to say that something is wrong
([#171](https://github.com/Sinoffate/null9/issues/171)). Three things pull against each other:

- Whoever wrote something can delete it a moment after it was reported.
- Deleting an account is supposed to erase everything about the person.
- For abuse of a child, the law can ask whoever runs the server to report it and keep it. And
  every further person who sees the material hurts the child again.

What is stored, and for whom, is hard to change once servers hold reports.

## Decision

- **The server copies the text and files at the moment of the report.** Files are not
  copied on the disk: the same file stays there until the last report about it is gone.
- **Reports can keep at most half of the space for files**, and those for moderators half of that,
  so that they leave room for the serious ones. For one person it is as much as they may share, and half of
  that for moderators. Beyond it, a report keeps the name and size of a file and says that the file was not
  kept. The report itself is never refused for that.
- **Two reasons go only to whoever runs the machine:** harm to a child, and intimate images. So
  does every report about a server's owner, because nobody there ranks above them. They are read with
  commands on the machine. No request exists for them, not even for the owner.
- **Moderators get no name and no count** of who reported something.
- **Hiding a message makes it a deleted one**, and sets its text and files aside. Every part of the server
  already leaves out deleted messages, so nothing can forget to hide one.
- **The log shows hiding as an ordinary deletion**, with who did it and no word of a report. An
  entry of its own, with the code, is only for those who may read the report. What the host hides by
  command is only noted in the report.
- **End dates.** 90 days after closing, like the log. One year for a report nobody closed. One
  year for those to the host, who can change it. A lawyer has not confirmed that year yet.
- **Deleting an account** clears ordinary reports about the person at once, but not
  those to the host. That is the one thing about a person that deleting the account leaves on purpose, in
  case the law asks for it. Only the commands on the machine reach it.

## What follows

- A deleted message can stay on the disk with a report. The docs for hosts and the page on
  children's privacy say so.
- Backups hold these copies too.
- The host has to look by themselves until there is a page and a notification for them
  ([#521](https://github.com/Sinoffate/null9/issues/521)).
- Showing a hidden message again brings back its text and files, but no reactions and no pin.
- Whatever deletes messages in a new way also has to drop what was set aside for hidden ones, or a
  moderator could bring back what its author deleted. `hidden_messages` holds that.

## Left out

- A copy that only the host's key can open. The host runs the machine and could read
  everything there anyway.
- Comparing files with lists of known material. Those lists are only given to organizations, and it would mean
  sending something about every file to a company.
