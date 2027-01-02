// Captures a screen or window on Windows, and encodes it on the graphics card if there is an
// encoder that works. What mod.rs next to it calls.
#pragma once

#include <cstddef>
#include <cstdint>

extern "C" {

// The numbers are the same in mod.rs.
enum Null9Encoder : int32_t {
  kProcessor = 0,
  kNvenc = 1,
  kOtherCard = 2,
  kAutomatic = 3,
  // Not an encoder: a small picture for the person who shares, see Null9Wanted::small_width.
  kSmall = 4,
  // Not one either: there is a picture of a screen of this size, and nothing of it may go out, see
  // Null9Wanted::is_in_part. It says so again each time.
  kWithheld = 5,
};

// The numbers are the same in number_of in ../mod.rs.
enum Null9Format : int32_t { kH264 = 0, kH265 = 1, kAv1 = 2 };

struct Null9Source {
  // An HWND, or 0 for a screen.
  intptr_t window;
  // Its number in the app's list.
  int32_t screen;
  bool with_cursor;
  Null9Encoder encoder;
  // From 1 to 5, only for NVENC.
  int32_t preset;
  // The most pictures in a second, when it begins.
  int32_t frame_rate;
};

struct Null9Wanted {
  int32_t frame_rate;
  // The most lines, or 0 for all.
  int32_t height;
  int32_t kbps;
  bool key_frame;
  // Give a small picture too, of at most this size, unless these are 0. It comes with one of the
  // next calls, and only while the graphics card encodes.
  int32_t small_width;
  int32_t small_height;
  // Of the whole screen, whatever goes out.
  bool small_is_whole;
  // If no encoder makes this one, it is H.264.
  Null9Format format;
  // Counts how often the share was covered or uncovered.
  uint64_t turn;
  // Encode this instead of what is captured, unless it is null: blue, green, red and one more
  // byte for each pixel. It has the shape of what is captured, and is only there during the call.
  const uint8_t* cover;
  int32_t cover_width;
  int32_t cover_height;
  // Encode every picture in a second size too, with at most so many lines, unless this is 0. If
  // the card can't do both, only the larger one goes on.
  int32_t light_height;
  int32_t light_kbps;
  bool light_key_frame;
  // Let only this part out, in pixels, and only of a screen that is exactly as large as `of`. It is
  // cut out before anything else happens, and then takes the place of the whole in everything below.
  // Without a width, nothing may go out. What the processor encodes is not cut here.
  bool is_in_part;
  int32_t area_left;
  int32_t area_top;
  int32_t area_width;
  int32_t area_height;
  int32_t area_of_width;
  int32_t area_of_height;
  // The part of the screen or window to show, from 0 to 1. It has the shape of the whole, and is
  // enlarged to the same size. The cover is always shown whole, and so is what the processor encodes.
  float part_left;
  float part_top;
  float part_size;
  // Asked right after each picture came, and at least once in each call, whether this picture may go
  // out. It gets the edges of the screen in real pixels of the whole desktop, in the order left,
  // top, right, bottom, or null if Windows does not say. If not, the picture counts as one that is
  // cut to nothing, and only the cover can go out. Null if every picture may. It must not call
  // anything here.
  bool (*may_show)(void* context, const int32_t* edges);
  // In microseconds, until the next call is due. Waits about so long for a new picture and for the
  // encoder, so that each picture goes out as soon as it is done.
  int64_t wait_us;
};

struct Null9Picture {
  // What encoded it. With kProcessor, nothing did yet, and it is in the three planes. With
  // kSmall, it is in the first one, as red, green, blue and 255 for each pixel.
  Null9Encoder encoder;
  // What was captured, or cut out of that. With kSmall, the size of the small picture.
  int32_t width;
  int32_t height;
  // In microseconds. Only the difference between two of them means something.
  int64_t time;
  const uint8_t* data;
  size_t length;
  const uint8_t* planes[3];
  int32_t strides[3];
  // What a graphics card made, and its size.
  Null9Format format;
  int32_t encoded_width;
  int32_t encoded_height;
  // The turn that was wanted when the picture went into the encoder, and whether it is the cover.
  uint64_t turn;
  bool is_cover;
  // Whether it is the smaller of two sizes.
  bool is_light;
};

enum Null9State : int32_t {
  // It goes on, whether there was a picture or not.
  kGoesOn = 0,
  // The window was closed, or Windows does not let us capture this.
  kEnded = 1,
  // It goes on too, but nothing went into the encoder, because nothing changed.
  kSameAsBefore = 2,
};

struct Null9Capture;
// Gets a picture that is only there until it returns.
using Null9Take = void (*)(void* context, const Null9Picture* picture);

// Null if there is not enough memory. Use a capture from one thread only.
Null9Capture* null9_capture_open(const Null9Source* source);
Null9State null9_capture_next(Null9Capture* capture, const Null9Wanted* wanted, Null9Take take,
                              void* context);
// Forgets what was captured and begins anew, so that Windows gives a new picture even if nothing
// moves. The encoder goes on if it can.
void null9_capture_renew(Null9Capture* capture);
// Where the mouse is in what is captured, from 0 to 1. False while it is hidden or outside.
bool null9_capture_mouse(const Null9Capture* capture, double* across, double* down);
void null9_capture_close(Null9Capture* capture);

// Whether an encoder works on any graphics card of this computer, and makes this format.
bool null9_encoder_works(Null9Encoder encoder, Null9Format format);
}
