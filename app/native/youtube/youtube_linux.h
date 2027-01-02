#ifndef NATIVE_YOUTUBE_YOUTUBE_LINUX_H_
#define NATIVE_YOUTUBE_YOUTUBE_LINUX_H_

#include <gtk/gtk.h>

// What the web view tells the app.
struct YoutubeNews {
  // |method| is one of "said", "link" and "gone".
  void (*tell)(const char* method, const char* text, void* data);
  void* data;
};

extern "C" {

// Makes a web view that shows |page|, or null where it can't be kept apart from the rest of
// the computer. |news| has to outlive it.
__attribute__((visibility("default"))) GtkWidget* null9_youtube_new(const char* page,
                                             const YoutubeNews* news);

// Gives the page an order, such as "seek 95.20".
__attribute__((visibility("default"))) void null9_youtube_say(GtkWidget* view, const char* command);
}

using YoutubeNew = decltype(&null9_youtube_new);
using YoutubeSay = decltype(&null9_youtube_say);

#endif  // NATIVE_YOUTUBE_YOUTUBE_LINUX_H_
