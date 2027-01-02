# How browsers treat the pages of a saved channel

[`trial.py`](trial.py) checks that browsers keep to the rule against scripts and everything
from outside in a page that is opened from a folder, for
[saving a channel](../../docs/server-api.md#saving-a-copy). It reads the rule from the app
itself. Each attack is a page of its own that tries to reach a server on the same machine, once
without the rule, to show that the attack works, and once with it.

```sh
python3 -I tests/saved-pages/trial.py google-chrome microsoft-edge firefox
# Also open every page of a real copy.
python3 -I tests/saved-pages/trial.py --copy <folder> google-chrome
```

It needs only Python and the browsers, and fails if something gets through that is not known.
Run it again after a change to `pageRule` or the style in `app/lib/channel_copy/page_text.dart`.

## Results of 2026-12-31, on Linux

| | Chrome 159 | Edge 159 | Firefox 162 |
| --- | --- | --- | --- |
| The page's own pictures and style | shown | shown | shown |
| Scripts in the page, in frames and from outside | stopped | stopped | stopped |
| A script in a file beside the page | stopped | stopped | **runs** |
| Pictures, sound, video, fonts, styles and frames from outside | stopped | stopped | stopped, but for `srcset` |
| A page that leads elsewhere by itself (`meta refresh`) | not stopped | not stopped | not stopped |

So the rule is only the second barrier. The first is that one function writes all text into the
pages, and that the app writes only a few tags and attributes. None of them is `script`,
`srcset` or `meta refresh`, and a test in `app/test/channel_copy/` goes through whole pages to
check that.

Safari and browsers on phones were not tried.
