// The web view with YouTube's player under Linux. It keeps nothing on the disk, and only
// YouTube's player opens in it. See README.md.
#include "youtube_linux.h"

#include <webkit2/webkit2.h>

#include <cstring>

namespace {

// Has no server. YouTube wants to know which app its player is in.
constexpr char kOrigin[] = "https://io.github.sinoffate.null9/";
constexpr const char* kFrames[] = {"https://www.youtube.com/",
                                   "https://www.youtube-nocookie.com/"};

// WebKit ends the whole app if its sandbox can't start, so this tries first.
bool has_sandbox() {
  const char* const command[] = {"bwrap",     "--ro-bind",     "/",
                                 "/",         "--unshare-all", "--",
                                 "/bin/true", nullptr};
  int status = -1;
  return g_spawn_sync(nullptr, const_cast<char**>(command), nullptr,
                      static_cast<GSpawnFlags>(G_SPAWN_SEARCH_PATH |
                                               G_SPAWN_STDOUT_TO_DEV_NULL |
                                               G_SPAWN_STDERR_TO_DEV_NULL),
                      nullptr, nullptr, nullptr, nullptr, &status, nullptr) &&
         g_spawn_check_wait_status(status, nullptr);
}

void tell(const YoutubeNews* news, const char* method, const char* text) {
  news->tell(method, text, news->data);
}

void message_cb(WebKitUserContentManager* content,
                WebKitJavascriptResult* result, gpointer news) {
  JSCValue* value = webkit_javascript_result_get_js_value(result);
  if (!jsc_value_is_string(value)) return;
  g_autofree char* text = jsc_value_to_string(value);
  tell(static_cast<const YoutubeNews*>(news), "said", text);
}

gboolean permission_cb(WebKitWebView* view, WebKitPermissionRequest* request,
                       gpointer news) {
  webkit_permission_request_deny(request);
  return TRUE;
}

gboolean policy_cb(WebKitWebView* view, WebKitPolicyDecision* decision,
                   WebKitPolicyDecisionType type, gpointer news) {
  if (type == WEBKIT_POLICY_DECISION_TYPE_RESPONSE) return FALSE;
  WebKitNavigationAction* action =
      webkit_navigation_policy_decision_get_navigation_action(
          WEBKIT_NAVIGATION_POLICY_DECISION(decision));
  const char* address =
      webkit_uri_request_get_uri(webkit_navigation_action_get_request(action));
  if (type == WEBKIT_POLICY_DECISION_TYPE_NEW_WINDOW_ACTION) {
    tell(static_cast<const YoutubeNews*>(news), "link", address);
  } else {
    // This doesn't say which frame it is about. Another frame than the player's is kept out
    // by the page's own policy.
    bool is_known = strcmp(address, kOrigin) == 0;
    for (const char* frame : kFrames) {
      is_known |= g_str_has_prefix(address, frame) != FALSE;
    }
    if (is_known) return FALSE;
  }
  webkit_policy_decision_ignore(decision);
  return TRUE;
}

gboolean menu_cb(WebKitWebView* view, WebKitContextMenu* menu, GdkEvent* event,
                 WebKitHitTestResult* hit, gpointer news) {
  return TRUE;
}

void ended_cb(WebKitWebView* view, WebKitWebProcessTerminationReason reason,
              gpointer news) {
  tell(static_cast<const YoutubeNews*>(news), "gone", "");
}

}  // namespace

GtkWidget* null9_youtube_new(const char* page, const YoutubeNews* news) {
  if (!has_sandbox()) return nullptr;
  g_autoptr(WebKitWebContext) context = webkit_web_context_new_ephemeral();
  webkit_web_context_set_sandbox_enabled(context, TRUE);
  g_autoptr(WebKitUserContentManager) content =
      webkit_user_content_manager_new();
  auto* data = const_cast<YoutubeNews*>(news);
  g_signal_connect(content, "script-message-received::null9",
                   G_CALLBACK(message_cb), data);
  webkit_user_content_manager_register_script_message_handler(content,
                                                              "null9");
  // Otherwise a video starts only after a press inside the page, and the press is beside it,
  // or someone else's.
  g_autoptr(WebKitWebsitePolicies) policies =
      webkit_website_policies_new_with_policies(
          "autoplay", WEBKIT_AUTOPLAY_ALLOW, nullptr);
  auto* view = WEBKIT_WEB_VIEW(g_object_new(
      WEBKIT_TYPE_WEB_VIEW, "web-context", context, "user-content-manager",
      content, "website-policies", policies, nullptr));
  WebKitSettings* settings = webkit_web_view_get_settings(view);
  webkit_settings_set_enable_developer_extras(settings, FALSE);
  webkit_settings_set_enable_back_forward_navigation_gestures(settings, FALSE);
  const GdkRGBA black = {0, 0, 0, 1};
  webkit_web_view_set_background_color(view, &black);
  g_signal_connect(view, "permission-request", G_CALLBACK(permission_cb), data);
  g_signal_connect(view, "decide-policy", G_CALLBACK(policy_cb), data);
  g_signal_connect(view, "context-menu", G_CALLBACK(menu_cb), data);
  g_signal_connect(view, "web-process-terminated", G_CALLBACK(ended_cb), data);
  webkit_web_view_load_html(view, page, kOrigin);
  return GTK_WIDGET(view);
}

void null9_youtube_say(GtkWidget* view, const char* command) {
  // Only what an order can hold, so that it never ends the text it stands in.
  for (const char* at = command; *at != 0; at++) {
    if (!g_ascii_isalnum(*at) && strchr(" ._-", *at) == nullptr) return;
  }
  g_autofree char* script = g_strdup_printf("command('%s')", command);
  webkit_web_view_evaluate_javascript(WEBKIT_WEB_VIEW(view), script, -1,
                                      nullptr, nullptr, nullptr, nullptr,
                                      nullptr);
}
