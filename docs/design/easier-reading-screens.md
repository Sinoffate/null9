# Screens for easier reading and a theme for each server

**Status:** Proposals ([#828](https://github.com/Sinoffate/null9/issues/828)). The project owner agreed to the
plan in [pull request 849](https://github.com/Sinoffate/null9/pull/849), and has not seen these screens yet.
Where things are found comes from [the map](where-things-go.md). What the screens added is listed under
[beyond the plan](#beyond-the-plan).

Both are on the page "Look", and both are one person's own choice. Nobody else sees or changes them. The rules
from [main screens](main-screens.md) and [make it yours](make-it-yours-screens.md) hold here too.

## Where to find them

| What | On a computer and on Android |
| --- | --- |
| Easier reading | Settings, "Look", the first heading |
| A theme for a server | Settings, "Look", under "Theme", once the person has two servers or more |
| The second way to it | "Theme for this server…" in the menu of the server's tab. It opens the same page with that server chosen |

## Easier reading

For [#829](https://github.com/Sinoffate/null9/issues/829).

![Easier reading on the page "Look"](desktop-easier-reading.png)

- **It comes first on "Look",** so that someone who reads the page with effort finds it without scrolling.
- **Space comes before the font,** because more is known to help there.
- **The app promises nothing.** It says "Some people like it", and never that a font helps with
  dyslexia. It doesn't ask why somebody uses it.
- **"Messages only"** is chosen at first. It counts wherever people write to each other: channels, threads,
  private messages, the chat of a stream, and the box where one types.
- **A change shows at once,** in the preview beside it too. Nothing has to be saved.
- **"Back to normal"** sets all three choices back. It is there only while one differs.
- **No theme changes it,** no server and no time of day. Sharing a theme leaves it out. The size of
  the text stays under "Layout", and both work together.
- **It is kept on the device,** also when somebody signs out.

| Space | Between letters | Between words | Height of a line |
| --- | --- | --- | --- |
| Normal | As the font has it | As the font has it | As today |
| Wide | 0.04 | 0.05 | 1.4 |
| Wider | 0.08 | 0.11 | 1.45 |
| Widest | 0.12 | 0.16 | 1.5 |

The numbers are times the size of the letters, and the space is added to what the font has. "Widest" is what the
[web's accessibility rules](https://www.w3.org/WAI/WCAG22/Understanding/text-spacing) ask a page to bear. A line that
is higher today stays as high.

### Messages only

![The widest space and the other font, for messages only](desktop-easier-reading-messages.png)

- **The names, times, lists and buttons stay as they are,** so the channels keep their place.
- **Code** keeps its own font and the space between its letters, because columns have to line up. It gets the height of the lines.
- **Emoji, pictures and previews of links** stay as large as they are.

### The whole app

![The widest space and the other font for the whole app, on the busiest page of a call](desktop-easier-reading-call.png)

This is the widest step, with the other font, on a page with a quiz, people and signs.

- **Mute, deafen, leave and "Encrypted" are whole and in view.** The call panel grows, and the channels scroll above
  it. One's own channel and the first people in it stay in sight.
- **The list of channels gets wider,** 320 instead of 264 pixels at the widest step. What stands at the right of a
  name, such as "You're here", goes below it.
- **Text goes to the next line, and is not cut off.** Only the names of channels, and the text of a long message
  in a preview, still end in "…".
- **Buttons grow, or go below each other,** before a word in one is cut.
- **A window that gets too high scrolls,** and its buttons stay in view.
- **What doesn't fit in the row of signs** goes behind "2 more", as the map says already.

![The four steps, the other font, a warning, a question, and an interface with letters of its own](desktop-easier-reading-states.png)

- **A warning is never cut off** and never needs scrolling inside of it.
- **In another interface** it counts for messages. With "The whole app", it also takes the place of the
  interface's own letters.
- **If the font can't be loaded,** the normal one is used, and the space stays.
- **A sign that Null9 uses and the font lacks** comes from the normal font.

### For whoever builds it

| From | What |
| --- | --- |
| The device | The space, the font, and where they count. The server gets none of it |
| The app | The font OpenDyslexic in regular and bold, unchanged and with its licence. Its name is reserved, so a changed file could not keep it |

Check each page at 1280 by 720 with the largest text, the widest space and the other font, and on a phone
360 wide. Look for cut words, and for the four things that must stay in view.

## A theme for each server

For [#835](https://github.com/Sinoffate/null9/issues/835), after
[#586](https://github.com/Sinoffate/null9/issues/586).

![Choosing a theme for one server](desktop-server-look.png)

- **"Which theme to change"** has "Everywhere else" first, which is the usual theme, and then the servers. Those with
  a theme of their own come first. With more than six servers, the rest are behind "All servers".
- **With only one server,** the list is not there, and the page is as today.
- **Themes that this server shares** come first, and then the person's own. The preview shows a channel
  of that server.
- **Choosing counts at once.** "Use the usual theme" takes it back, with "Undo" for 10 seconds.
- **What changes** is the colors, the backdrop and the corners. The side of the channel list, the spacing and
  the size of the text stay, so that nothing jumps when somebody goes to another server.

![A server in its own theme, during a call on another one](desktop-server-look-open.png)

- **The look follows the server that is open.** "In Workshop on nullHybrid" in the call panel says where the call is.
- **Settings, private messages, "Catch up" and "Search"** have the usual theme, because they belong to no server.
- **The change is instant,** without a fade. The name of the server stays the first sign, and the colors only add to it.
- **Red for a warning and for leaving** comes from the theme, with the contrast that every theme has to have.

![Before anyone uses it, a pair, no shared themes, back again, no longer shared, deleting one, and another interface](desktop-server-look-states.png)

- **With a theme for the day and one for the night,** a server can have a pair as well, or one theme for both. It wins over
  the usual pair.
- **A theme that the server no longer shares** stays with whoever chose it, among their own themes.
- **Deleting a theme** says first which servers use it.
- **Leaving a server** forgets its theme.
- **An interface with its own colors** keeps them. The theme then shows only on pages that open in the normal
  view, and the page says so.
- **Without a connection** everything works, because the themes are on the device.
- **No permission is needed.** Nobody can set a look for others, not even whoever runs the server.

| From | What |
| --- | --- |
| The device | Which theme or pair each server has. With settings on all devices, the others get it encrypted, like the rest |
| The server | The themes that people share there, as today. It doesn't learn who chose one |

## On Android

![Easier reading, messages only, a quiz with the whole app, and a warning](android-easier-reading.png)

- **With the whole app at its widest,** mute, deafen and leave go below the signs and share the width, so that all
  three words fit.
- **The row above** shows only the icons of camera, share, raise hand and be right back. "More" keeps its word. A screen reader still
  reads their names, and a long press shows them.
- **Easier reading and the font size of the phone** add up. If the call bar would take more than half of the
  screen, the people above it scroll, and the bar stays whole.
- **Notifications** and the widget keep the phone's own font, because the phone draws them.

![The menu of a server, choosing its theme, that server, and the other one in the usual theme](android-server-look.png)

- **The page is the same,** with two themes in a row. The preview is not there.
- **"Theme for this server…"** is in the menu that a long press on the server's tab opens.

## Beyond the plan

These points came up while drawing. They are proposals by `ux-engineer`, and the owner has not seen them.

1. **Easier reading is the first heading on "Look",** and not under "Theme" or "Layout", because no theme changes it.
2. **The plan names three steps.** Here they are "Wide", "Wider" and "Widest", and "Normal" is the fourth choice.
3. **The list of channels gets wider** with the whole app at its widest. With 264 pixels, most names would be cut.
4. **Code keeps the space between its letters.** Otherwise it would no longer line up.
5. **The menu of a server's tab** gets an entry for its theme. Most people look there first.
