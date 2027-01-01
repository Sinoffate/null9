// Reads a shared screen or window from PipeWire, and says for each buffer where the mouse is.
//
// probe <descriptor of the PipeWire connection> <node> [file for the 60th picture.ppm]
//
// It writes one line of JSON for each buffer. All times are nanoseconds of CLOCK_MONOTONIC.
// "mark" is the middle of the test window's magenta square in the picture, and "arrow" is the
// top left corner of anything else on its gray ground, so a mouse that the desktop drew.
//
// When it is ended, it saves the last picture as name.ppm. If the desktop sent the mouse beside
// it, name.mouse has its place, its size, its tip and its colors.

#include <pipewire/pipewire.h>
#include <spa/debug/types.h>
#include <spa/param/video/format-utils.h>
#include <spa/param/video/type-info.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define LARGEST_CURSOR 384
#define CURSOR_META(side) \
  (sizeof(struct spa_meta_cursor) + sizeof(struct spa_meta_bitmap) + (side) * (side) * 4)

struct probe {
  struct pw_main_loop *loop;
  struct pw_stream *stream;
  struct spa_hook listener;
  struct spa_video_info_raw format;
  const char *name;
  uint8_t *picture;
  size_t room;
  int width, height;
  bool blue_first;
  struct spa_point mouse_place, mouse_tip;
  struct spa_rectangle mouse_size;
  uint8_t mouse_dots[LARGEST_CURSOR * LARGEST_CURSOR * 4];
};

static int64_t now(void) {
  struct timespec time;
  clock_gettime(CLOCK_MONOTONIC, &time);
  return time.tv_sec * 1000000000LL + time.tv_nsec;
}

struct found {
  int mark_x, mark_y, marks, arrow_x, arrow_y, arrows;
};

// The test window is gray (0x80), its square is magenta, and the strip that changes in each
// picture is the first 8 rows. Everything that is neither counts as the arrow.
static struct found look(const uint8_t *data, int stride, int width, int height) {
  struct found found = {0, 0, 0, width, height, 0};
  long sum_x = 0, sum_y = 0;
  for (int y = 8; y < height; y++) {
    const uint32_t *row = (const uint32_t *)(data + (size_t)y * stride);
    for (int x = 0; x < width; x++) {
      uint32_t dot = row[x] & 0xffffff;
      if (dot == 0x808080) continue;
      if (dot == 0xff00ff) {
        sum_x += x, sum_y += y, found.marks++;
      } else {
        if (x < found.arrow_x) found.arrow_x = x;
        if (y < found.arrow_y) found.arrow_y = y;
        found.arrows++;
      }
    }
  }
  if (found.marks) found.mark_x = sum_x / found.marks, found.mark_y = sum_y / found.marks;
  return found;
}

static void keep_picture(struct probe *probe, const uint8_t *data, int stride, int width,
                         int height) {
  size_t needed = (size_t)width * height * 4;
  if (probe->room < needed) {
    probe->picture = realloc(probe->picture, needed);
    if (!probe->picture) exit(1);
    probe->room = needed;
  }
  for (int y = 0; y < height; y++)
    memcpy(probe->picture + (size_t)y * width * 4, data + (size_t)y * stride, width * 4);
  probe->width = width, probe->height = height;
}

static FILE *open_for(const struct probe *probe, const char *end) {
  char name[1000];
  snprintf(name, sizeof(name), "%s.%s", probe->name, end);
  return fopen(name, "wb");
}

static void on_end(void *data, int signal) {
  struct probe *probe = data;
  (void)signal;
  FILE *file = probe->picture ? open_for(probe, "ppm") : NULL;
  if (file) {
    fprintf(file, "P6 %d %d 255\n", probe->width, probe->height);
    for (size_t i = 0; i < (size_t)probe->width * probe->height; i++) {
      const uint8_t *dot = probe->picture + i * 4;
      uint8_t out[3] = {dot[probe->blue_first ? 2 : 0], dot[1], dot[probe->blue_first ? 0 : 2]};
      fwrite(out, 1, 3, file);
    }
    fclose(file);
  }
  file = probe->mouse_size.width ? open_for(probe, "mouse") : NULL;
  if (file) {
    fprintf(file, "%d %d %u %u %d %d\n", probe->mouse_place.x, probe->mouse_place.y,
            probe->mouse_size.width, probe->mouse_size.height, probe->mouse_tip.x,
            probe->mouse_tip.y);
    fwrite(probe->mouse_dots, 4, probe->mouse_size.width * probe->mouse_size.height, file);
    fclose(file);
  }
  pw_main_loop_quit(probe->loop);
}

static void on_process(void *data) {
  struct probe *probe = data;
  struct pw_buffer *taken;
  while ((taken = pw_stream_dequeue_buffer(probe->stream))) {
    int64_t arrived = now();
    struct spa_buffer *buffer = taken->buffer;
    struct spa_data *plane = &buffer->datas[0];
    struct spa_meta_header *header =
        spa_buffer_find_meta_data(buffer, SPA_META_Header, sizeof(*header));
    struct spa_meta_region *crop =
        spa_buffer_find_meta_data(buffer, SPA_META_VideoCrop, sizeof(*crop));
    struct spa_meta_cursor *cursor =
        spa_buffer_find_meta_data(buffer, SPA_META_Cursor, sizeof(*cursor));
    printf("{\"at\":%ld,\"made\":%ld,\"header_flags\":%u,\"chunk_flags\":%d,\"size\":%u", arrived,
           header ? header->pts : 0, header ? header->flags : 0, plane->chunk->flags,
           plane->chunk->size);
    if (cursor) {
      printf(",\"id\":%u,\"x\":%d,\"y\":%d", cursor->id, cursor->position.x, cursor->position.y);
      probe->mouse_place = cursor->position;
      if (spa_meta_cursor_is_valid(cursor) && cursor->bitmap_offset) {
        struct spa_meta_bitmap *bitmap =
            SPA_PTROFF(cursor, cursor->bitmap_offset, struct spa_meta_bitmap);
        const uint8_t *dots = SPA_PTROFF(bitmap, bitmap->offset, uint8_t);
        int seen = 0;
        bool fits = bitmap->offset && bitmap->size.width <= LARGEST_CURSOR &&
                    bitmap->size.height <= LARGEST_CURSOR;
        if (fits) {
          probe->mouse_size = bitmap->size;
          // GNOME gives the tip only together with the picture of the mouse.
          probe->mouse_tip = cursor->hotspot;
          for (uint32_t y = 0; y < bitmap->size.height; y++) {
            const uint8_t *row = dots + y * bitmap->stride;
            memcpy(probe->mouse_dots + y * bitmap->size.width * 4, row, bitmap->size.width * 4);
            for (uint32_t x = 0; x < bitmap->size.width; x++) seen += row[x * 4 + 3] != 0;
          }
        }
        printf(",\"bitmap\":{\"format\":\"%s\",\"width\":%u,\"height\":%u,\"hot_x\":%d,\"hot_y\":%d,"
               "\"seen\":%d}",
               spa_debug_type_find_short_name(spa_type_video_format, bitmap->format),
               bitmap->size.width, bitmap->size.height, cursor->hotspot.x, cursor->hotspot.y, seen);
      }
    }
    // Like the media library: such a buffer has no picture, but may have the mouse.
    bool has_picture = plane->data && plane->chunk->size > 0 &&
                       !(plane->chunk->flags & SPA_CHUNK_FLAG_CORRUPTED) &&
                       !(header && header->flags & SPA_META_HEADER_FLAG_CORRUPTED);
    if (has_picture) {
      int width = probe->format.size.width, height = probe->format.size.height;
      const uint8_t *dots = SPA_PTROFF(plane->data, plane->chunk->offset, uint8_t);
      if (crop && crop->region.size.width) {
        width = crop->region.size.width, height = crop->region.size.height;
        dots += crop->region.position.y * plane->chunk->stride + crop->region.position.x * 4;
      }
      struct found found = look(dots, plane->chunk->stride, width, height);
      printf(",\"width\":%d,\"height\":%d", width, height);
      if (found.marks) printf(",\"mark\":[%d,%d]", found.mark_x, found.mark_y);
      if (found.arrows) printf(",\"arrow\":[%d,%d],\"dots\":%d", found.arrow_x, found.arrow_y, found.arrows);
      keep_picture(probe, dots, plane->chunk->stride, width, height);
      probe->blue_first = probe->format.format == SPA_VIDEO_FORMAT_BGRx ||
                          probe->format.format == SPA_VIDEO_FORMAT_BGRA;
    }
    printf("}\n");
    pw_stream_queue_buffer(probe->stream, taken);
  }
  fflush(stdout);
}

static void on_format(void *data, uint32_t id, const struct spa_pod *param) {
  struct probe *probe = data;
  if (!param || id != SPA_PARAM_Format) return;
  spa_format_video_raw_parse(param, &probe->format);
  printf("{\"format\":\"%s\",\"stream\":[%u,%u],\"rate\":\"%u/%u\",\"most\":\"%u/%u\"}\n",
         spa_debug_type_find_short_name(spa_type_video_format, probe->format.format),
         probe->format.size.width, probe->format.size.height, probe->format.framerate.num,
         probe->format.framerate.denom, probe->format.max_framerate.num,
         probe->format.max_framerate.denom);
  fflush(stdout);
  uint8_t room[1024];
  struct spa_pod_builder pod = SPA_POD_BUILDER_INIT(room, sizeof(room));
  const struct spa_pod *params[4];
  params[0] = spa_pod_builder_add_object(
      &pod, SPA_TYPE_OBJECT_ParamBuffers, SPA_PARAM_Buffers, SPA_PARAM_BUFFERS_dataType,
      SPA_POD_CHOICE_FLAGS_Int((1 << SPA_DATA_MemPtr) | (1 << SPA_DATA_MemFd)));
  params[1] = spa_pod_builder_add_object(
      &pod, SPA_TYPE_OBJECT_ParamMeta, SPA_PARAM_Meta, SPA_PARAM_META_type,
      SPA_POD_Id(SPA_META_Header), SPA_PARAM_META_size,
      SPA_POD_Int(sizeof(struct spa_meta_header)));
  params[2] = spa_pod_builder_add_object(
      &pod, SPA_TYPE_OBJECT_ParamMeta, SPA_PARAM_Meta, SPA_PARAM_META_type,
      SPA_POD_Id(SPA_META_VideoCrop), SPA_PARAM_META_size,
      SPA_POD_Int(sizeof(struct spa_meta_region)));
  params[3] = spa_pod_builder_add_object(
      &pod, SPA_TYPE_OBJECT_ParamMeta, SPA_PARAM_Meta, SPA_PARAM_META_type,
      SPA_POD_Id(SPA_META_Cursor), SPA_PARAM_META_size,
      SPA_POD_CHOICE_RANGE_Int(CURSOR_META(64), CURSOR_META(1), CURSOR_META(LARGEST_CURSOR)));
  pw_stream_update_params(probe->stream, params, 4);
}

static void on_state(void *data, enum pw_stream_state old, enum pw_stream_state state,
                     const char *error) {
  struct probe *probe = data;
  (void)old;
  fprintf(stderr, "stream: %s %s\n", pw_stream_state_as_string(state), error ? error : "");
  if (state == PW_STREAM_STATE_ERROR || state == PW_STREAM_STATE_UNCONNECTED)
    pw_main_loop_quit(probe->loop);
}

static const struct pw_stream_events EVENTS = {
    PW_VERSION_STREAM_EVENTS,
    .process = on_process,
    .param_changed = on_format,
    .state_changed = on_state,
};

int main(int argc, char **argv) {
  if (argc != 4) return 2;
  pw_init(NULL, NULL);
  static struct probe probe;
  probe.name = argv[3];
  probe.loop = pw_main_loop_new(NULL);
  pw_loop_add_signal(pw_main_loop_get_loop(probe.loop), SIGTERM, on_end, &probe);
  struct pw_context *context = pw_context_new(pw_main_loop_get_loop(probe.loop), NULL, 0);
  struct pw_core *core = pw_context_connect_fd(context, atoi(argv[1]), NULL, 0);
  if (!core) return 1;
  probe.stream = pw_stream_new(core, "null9-mouse-trial",
                               pw_properties_new(PW_KEY_MEDIA_TYPE, "Video", PW_KEY_MEDIA_CATEGORY,
                                                 "Capture", PW_KEY_MEDIA_ROLE, "Screen", NULL));
  pw_stream_add_listener(probe.stream, &probe.listener, &EVENTS, &probe);
  uint8_t room[1024];
  struct spa_pod_builder pod = SPA_POD_BUILDER_INIT(room, sizeof(room));
  const struct spa_pod *params[1] = {spa_pod_builder_add_object(
      &pod, SPA_TYPE_OBJECT_Format, SPA_PARAM_EnumFormat, SPA_FORMAT_mediaType,
      SPA_POD_Id(SPA_MEDIA_TYPE_video), SPA_FORMAT_mediaSubtype, SPA_POD_Id(SPA_MEDIA_SUBTYPE_raw),
      SPA_FORMAT_VIDEO_format,
      SPA_POD_CHOICE_ENUM_Id(5, SPA_VIDEO_FORMAT_BGRx, SPA_VIDEO_FORMAT_BGRx, SPA_VIDEO_FORMAT_BGRA,
                             SPA_VIDEO_FORMAT_RGBx, SPA_VIDEO_FORMAT_RGBA),
      SPA_FORMAT_VIDEO_size,
      SPA_POD_CHOICE_RANGE_Rectangle(&SPA_RECTANGLE(1920, 1080), &SPA_RECTANGLE(1, 1),
                                     &SPA_RECTANGLE(8192, 8192)),
      SPA_FORMAT_VIDEO_framerate, SPA_POD_Fraction(&SPA_FRACTION(0, 1)),
      SPA_FORMAT_VIDEO_maxFramerate,
      SPA_POD_CHOICE_RANGE_Fraction(&SPA_FRACTION(60, 1), &SPA_FRACTION(1, 1),
                                    &SPA_FRACTION(240, 1)))};
  pw_stream_connect(probe.stream, PW_DIRECTION_INPUT, strtoul(argv[2], NULL, 10),
                    PW_STREAM_FLAG_AUTOCONNECT | PW_STREAM_FLAG_MAP_BUFFERS, params, 1);
  pw_main_loop_run(probe.loop);
  return 0;
}
