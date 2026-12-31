// A thread that plays what a SecondPlayer holds, on a device by name.
#pragma once

#include <atomic>
#include <memory>
#include <string>
#include <thread>

#include "second_player.h"

namespace second_device {

// Returns false if the device can't be opened. Runs until `stop`. An empty name is the usual
// speaker.
bool PlayOn(const std::string& name, SecondPlayer& player, std::atomic<bool>& stop);

}  // namespace second_device
