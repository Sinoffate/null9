// The test window. Gray, with a strip at the top that changes in every picture, like a game.
//
// window [mark] [still] [lock] [hide] [size=WxH]
//
// mark: draws a magenta square where the window thinks the mouse is.
// still: nothing changes unless the square moves.
// lock: takes the mouse for itself while it is over the window, like a game in first person.
// hide: shows no mouse over the window.
// size: is an ordinary window of this size instead of filling the screen.

#define _GNU_SOURCE
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include <wayland-client.h>
#include <wayland-cursor.h>

#include "pointer-constraints.h"
#include "xdg-shell.h"

#define GRAY 0xff808080
#define MAGENTA 0xffff00ff
#define SQUARE 24

static struct wl_compositor *compositor;
static struct wl_shm *shm;
static struct wl_seat *seat;
static struct xdg_wm_base *shell;
static struct zwp_pointer_constraints_v1 *constraints;
static struct wl_surface *surface, *arrow_surface;
static struct wl_cursor_image *arrow;
static struct wl_pointer *pointer;
static struct zwp_locked_pointer_v1 *locked;
static bool mark, still, lock_it, hide, ready, waiting, dirty = true;
static int width = 1920, height = 1080, asked_width, asked_height;
static int mouse_x = -100, mouse_y = -100;
static uint32_t pictures;

struct drawing {
  struct wl_buffer *buffer;
  uint32_t *dots;
  int width, height, x, y;
  bool busy;
} drawings[3];

static void draw(void);

static void on_release(void *data, struct wl_buffer *buffer) {
  (void)buffer;
  ((struct drawing *)data)->busy = false;
}
static const struct wl_buffer_listener ON_BUFFER = {on_release};

static void square(struct drawing *drawing, uint32_t color) {
  for (int y = drawing->y - SQUARE / 2; y < drawing->y + SQUARE / 2; y++)
    for (int x = drawing->x - SQUARE / 2; x < drawing->x + SQUARE / 2; x++)
      if (x >= 0 && y >= 8 && x < drawing->width && y < drawing->height)
        drawing->dots[y * drawing->width + x] = color;
}

static struct drawing *free_drawing(void) {
  for (int i = 0; i < 3; i++) {
    struct drawing *drawing = &drawings[i];
    if (drawing->busy) continue;
    if (drawing->width == width && drawing->height == height) return drawing;
    if (drawing->buffer) {
      wl_buffer_destroy(drawing->buffer);
      munmap(drawing->dots, (size_t)drawing->width * drawing->height * 4);
    }
    size_t bytes = (size_t)width * height * 4;
    int file = memfd_create("picture", MFD_CLOEXEC);
    if (file < 0 || ftruncate(file, bytes)) exit(1);
    drawing->dots = mmap(NULL, bytes, PROT_READ | PROT_WRITE, MAP_SHARED, file, 0);
    if (drawing->dots == MAP_FAILED) exit(1);
    struct wl_shm_pool *pool = wl_shm_create_pool(shm, file, bytes);
    drawing->buffer =
        wl_shm_pool_create_buffer(pool, 0, width, height, width * 4, WL_SHM_FORMAT_XRGB8888);
    wl_buffer_add_listener(drawing->buffer, &ON_BUFFER, drawing);
    wl_shm_pool_destroy(pool);
    close(file);
    drawing->width = width, drawing->height = height, drawing->x = drawing->y = -100;
    for (size_t i = 0; i < bytes / 4; i++) drawing->dots[i] = GRAY;
    return drawing;
  }
  return NULL;
}

static void on_frame(void *data, struct wl_callback *callback, uint32_t time) {
  (void)data, (void)time;
  wl_callback_destroy(callback);
  waiting = false;
  if (!still) dirty = true;
  draw();
}
static const struct wl_callback_listener ON_FRAME = {on_frame};

static void draw(void) {
  if (!ready || waiting || !dirty) return;
  struct drawing *drawing = free_drawing();
  if (!drawing) return;
  pictures++;
  for (int i = 0; i < width * 8; i++) drawing->dots[i] = 0xff000000 | (still ? 0 : pictures * 77777);
  square(drawing, GRAY);
  drawing->x = mouse_x, drawing->y = mouse_y;
  if (mark) square(drawing, MAGENTA);
  drawing->busy = true;
  wl_surface_attach(surface, drawing->buffer, 0, 0);
  wl_surface_damage_buffer(surface, 0, 0, width, height);
  wl_callback_add_listener(wl_surface_frame(surface), &ON_FRAME, NULL);
  wl_surface_commit(surface);
  waiting = true, dirty = false;
}

static void on_enter(void *data, struct wl_pointer *mouse, uint32_t serial, struct wl_surface *on,
                     wl_fixed_t x, wl_fixed_t y) {
  (void)data, (void)on;
  wl_pointer_set_cursor(mouse, serial, hide ? NULL : arrow_surface, arrow->hotspot_x,
                        arrow->hotspot_y);
  if (lock_it && !locked)
    locked = zwp_pointer_constraints_v1_lock_pointer(
        constraints, surface, mouse, NULL, ZWP_POINTER_CONSTRAINTS_V1_LIFETIME_PERSISTENT);
  mouse_x = wl_fixed_to_int(x), mouse_y = wl_fixed_to_int(y), dirty |= mark;
  draw();
}
static void on_leave(void *data, struct wl_pointer *mouse, uint32_t serial, struct wl_surface *on) {
  (void)data, (void)mouse, (void)serial, (void)on;
}
static void on_motion(void *data, struct wl_pointer *mouse, uint32_t time, wl_fixed_t x,
                      wl_fixed_t y) {
  (void)data, (void)mouse, (void)time;
  mouse_x = wl_fixed_to_int(x), mouse_y = wl_fixed_to_int(y), dirty |= mark;
  draw();
}
static void on_button(void *data, struct wl_pointer *mouse, uint32_t serial, uint32_t time,
                      uint32_t button, uint32_t state) {
  (void)data, (void)mouse, (void)serial, (void)time, (void)button, (void)state;
}
static void on_axis(void *data, struct wl_pointer *mouse, uint32_t time, uint32_t axis,
                    wl_fixed_t value) {
  (void)data, (void)mouse, (void)time, (void)axis, (void)value;
}
static const struct wl_pointer_listener ON_POINTER = {
    .enter = on_enter, .leave = on_leave, .motion = on_motion, .button = on_button, .axis = on_axis};

static void on_seat(void *data, struct wl_seat *its, uint32_t can) {
  (void)data;
  if ((can & WL_SEAT_CAPABILITY_POINTER) && !pointer) {
    pointer = wl_seat_get_pointer(its);
    wl_pointer_add_listener(pointer, &ON_POINTER, NULL);
  }
}
static const struct wl_seat_listener ON_SEAT = {.capabilities = on_seat};

static void on_ping(void *data, struct xdg_wm_base *base, uint32_t serial) {
  (void)data;
  xdg_wm_base_pong(base, serial);
}
static const struct xdg_wm_base_listener ON_SHELL = {on_ping};

static void on_shape(void *data, struct xdg_surface *its, uint32_t serial) {
  (void)data;
  xdg_surface_ack_configure(its, serial);
  if (asked_width && asked_height) width = asked_width, height = asked_height;
  ready = dirty = true;
  draw();
}
static const struct xdg_surface_listener ON_SHAPE = {on_shape};

static void on_size(void *data, struct xdg_toplevel *its, int32_t new_width, int32_t new_height,
                    struct wl_array *states) {
  (void)data, (void)its, (void)states;
  asked_width = new_width, asked_height = new_height;
}
static void on_close(void *data, struct xdg_toplevel *its) {
  (void)data, (void)its;
  exit(0);
}
static const struct xdg_toplevel_listener ON_WINDOW = {.configure = on_size, .close = on_close};

static void on_global(void *data, struct wl_registry *registry, uint32_t name, const char *kind,
                      uint32_t version) {
  (void)data, (void)version;
#define BIND(interface, most) wl_registry_bind(registry, name, &interface, most)
  if (!strcmp(kind, "wl_compositor")) compositor = BIND(wl_compositor_interface, 4);
  if (!strcmp(kind, "wl_shm")) shm = BIND(wl_shm_interface, 1);
  if (!strcmp(kind, "wl_seat")) seat = BIND(wl_seat_interface, 1);
  if (!strcmp(kind, "xdg_wm_base")) shell = BIND(xdg_wm_base_interface, 1);
  if (!strcmp(kind, "zwp_pointer_constraints_v1"))
    constraints = BIND(zwp_pointer_constraints_v1_interface, 1);
}
static void on_gone(void *data, struct wl_registry *registry, uint32_t name) {
  (void)data, (void)registry, (void)name;
}
static const struct wl_registry_listener ON_REGISTRY = {on_global, on_gone};

int main(int argc, char **argv) {
  bool small = false;
  for (int i = 1; i < argc; i++) {
    mark |= !strcmp(argv[i], "mark");
    still |= !strcmp(argv[i], "still");
    lock_it |= !strcmp(argv[i], "lock");
    hide |= !strcmp(argv[i], "hide");
    small |= sscanf(argv[i], "size=%dx%d", &width, &height) == 2;
  }
  struct wl_display *display = wl_display_connect(NULL);
  if (!display) return 1;
  wl_registry_add_listener(wl_display_get_registry(display), &ON_REGISTRY, NULL);
  wl_display_roundtrip(display);
  if (!compositor || !shm || !shell || !seat) return 1;
  struct wl_cursor_theme *theme = wl_cursor_theme_load(getenv("XCURSOR_THEME"), 24, shm);
  struct wl_cursor *shape = theme ? wl_cursor_theme_get_cursor(theme, "left_ptr") : NULL;
  if (!shape) {
    fprintf(stderr, "no mouse arrow in the theme\n");
    return 1;
  }
  arrow = shape->images[0];
  arrow_surface = wl_compositor_create_surface(compositor);
  wl_surface_attach(arrow_surface, wl_cursor_image_get_buffer(arrow), 0, 0);
  wl_surface_damage_buffer(arrow_surface, 0, 0, arrow->width, arrow->height);
  wl_surface_commit(arrow_surface);
  wl_seat_add_listener(seat, &ON_SEAT, NULL);
  xdg_wm_base_add_listener(shell, &ON_SHELL, NULL);
  surface = wl_compositor_create_surface(compositor);
  struct xdg_surface *form = xdg_wm_base_get_xdg_surface(shell, surface);
  xdg_surface_add_listener(form, &ON_SHAPE, NULL);
  struct xdg_toplevel *window = xdg_surface_get_toplevel(form);
  xdg_toplevel_add_listener(window, &ON_WINDOW, NULL);
  xdg_toplevel_set_title(window, "Mouse trial");
  xdg_toplevel_set_app_id(window, "mouse-trial");
  if (small) {
    xdg_toplevel_set_min_size(window, width, height);
    xdg_toplevel_set_max_size(window, width, height);
  } else {
    xdg_toplevel_set_fullscreen(window, NULL);
  }
  wl_surface_commit(surface);
  while (wl_display_dispatch(display) >= 0) {
  }
  return 0;
}
