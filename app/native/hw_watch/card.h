// The switch in front of the graphics card. While it is off, no stream reaches the card.
#pragma once

#include <memory>
#include <string>

#include "stream.h"

namespace hw_watch {

// Off until this is called. It counts at once, also for streams that are being decoded now.
void AllowCard(bool is_allowed);

// Has a stream decoded by the program at this path. nullptr if that is not allowed or doesn't
// work. After a few failures it stays nullptr for that format, until somebody allows it anew: a
// driver that can't do it would only delay every stream.
std::unique_ptr<Stream> OpenOnCard(const std::wstring& path, const std::wstring& mode = L"card");

}  // namespace hw_watch
