// Moves the mouse and clicks in KWin, which has a protocol for tests.
//
// It reads lines: "move <x> <y>" or "click <button>", and answers each with the time of
// CLOCK_MONOTONIC in nanoseconds just before it was sent.

#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <wayland-client.h>

#include "fake-input.h"

static struct org_kde_kwin_fake_input *hand;

static void on_global(void *data, struct wl_registry *registry, uint32_t name, const char *kind,
                      uint32_t version) {
  (void)data;
  if (!strcmp(kind, "org_kde_kwin_fake_input") && version >= 4)
    hand = wl_registry_bind(registry, name, &org_kde_kwin_fake_input_interface, 4);
}
static void on_gone(void *data, struct wl_registry *registry, uint32_t name) {
  (void)data, (void)registry, (void)name;
}
static const struct wl_registry_listener ON_REGISTRY = {on_global, on_gone};

int main(void) {
  struct wl_display *display = wl_display_connect(NULL);
  if (!display) return 1;
  wl_registry_add_listener(wl_display_get_registry(display), &ON_REGISTRY, NULL);
  wl_display_roundtrip(display);
  if (!hand) return 1;
  org_kde_kwin_fake_input_authenticate(hand, "Mouse trial", "Moves the mouse for a test");
  char line[100];
  while (fgets(line, sizeof(line), stdin)) {
    int x, y;
    unsigned button;
    struct timespec time;
    clock_gettime(CLOCK_MONOTONIC, &time);
    if (sscanf(line, "move %d %d", &x, &y) == 2) {
      org_kde_kwin_fake_input_pointer_motion_absolute(hand, wl_fixed_from_int(x),
                                                      wl_fixed_from_int(y));
    } else if (sscanf(line, "click %u", &button) == 1) {
      org_kde_kwin_fake_input_button(hand, button, 1);
      org_kde_kwin_fake_input_button(hand, button, 0);
    }
    wl_display_flush(display);
    printf("%ld\n", time.tv_sec * 1000000000L + time.tv_nsec);
    fflush(stdout);
  }
  return 0;
}
