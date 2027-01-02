# Graphics card tests

GitHub's machines have no graphics card. So tests that need one, such as decoding H.265, run on
a person's own Windows computer, which must stay safe while they do. These scripts make an
account there that can do little, and run one test program as that account.

The computer is not connected to GitHub as a runner. The repository is public, so a stranger's
pull request could then run code on it.

## Rules for a run

- The person whose computer it is says yes to each run.
- The program comes from a workflow run of this repository, never of a fork, and the
  `security-engineer` has approved that exact commit before.
- Its SHA-256 is read from GitHub, not from the downloaded file.
- Release keys are unplugged.
- If Windows' virus protection blocks the program, the run ends. Nobody turns it off or makes
  an exception.
- The result goes into the pull request as text, after someone read it for private details. It
  is never a required check.

## What the account can do

| | |
| --- | --- |
| Administrator rights | No |
| Network | Blocked by Windows' firewall, in both directions |
| Files of other people | No |
| Other drives | No |
| Other files on the drive with Windows | Those that every account can read, such as programs |
| Its own folder, `C:\Null9Test\work` | Yes. It is emptied after each run |

`run.ps1` checks the account, the firewall and the drives each time. It refuses to start while
another app has a window open, and ends the test when one opens, so a game comes first. It can't
see an app without a window. After a run it ends whatever the account still runs.

## Use

Set up once, in a PowerShell that runs as administrator, signed in as yourself:

```powershell
powershell -ExecutionPolicy Bypass -File .\setup.ps1
```

It makes the account `null9test` with a password that nobody has to know. It also denies that
account every other drive, which changes the permissions there for this account only, and takes
some minutes on a full drive. A drive that can't keep an account out, such as most USB sticks,
has to be unplugged.

Run a test, without administrator rights:

```powershell
powershell -ExecutionPolicy Bypass -File C:\Null9Test\run.ps1 -Zip .\hw-watch-test.zip `
  -Sha256 <from GitHub> -Commit <full hash> -Program hw-watch-test.exe
```

The result is printed and kept in `C:\Null9Test\results`.

Remove all of it but the results:

```powershell
powershell -ExecutionPolicy Bypass -File .\setup.ps1 -Remove
```

## Test

`test.ps1` does all of this with a program that tries to get out. It changes accounts and the
firewall, so it only runs in the "Graphics card tests" workflow.
