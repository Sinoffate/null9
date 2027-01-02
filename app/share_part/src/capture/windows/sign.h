// The sign at the top of a shared screen that says why viewers see the pause card.
#pragma once

#include <cstdint>

extern "C" {
struct Null9Sign;
// Shows two lines on the screen with these edges, in real pixels of the desktop: left, top, right,
// bottom. It takes no clicks and no focus. Where Windows can't leave it out of captures, it does not show,
// because viewers could read the name of the app in it. Null if there is not enough memory.
Null9Sign* null9_sign_show(const wchar_t* first, const wchar_t* second, const int32_t* edges);
// Takes it away. It may take a moment.
void null9_sign_hide(Null9Sign* sign);
}
