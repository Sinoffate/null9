// Shows YouTube's own player in a window of its own, with WebKitGTK. See README.md.
//   youtube-trial [--fake fake.js] [--no-sandbox] [--quit] page.html
#include <webkit2/webkit2.h>

#include <cstdio>
#include <cstring>
#include <string>

static const char* const kOrigin = "https://io.github.sinoffate.null9/";
static WebKitWebView* view;
static GtkTextBuffer* lines;
static GtkTextView* list;
static bool quits, failed;

static void Log(const std::string& text) {
  printf("%s\n", text.c_str());
  fflush(stdout);
  GtkTextIter end;
  gtk_text_buffer_get_end_iter(lines, &end);
  gtk_text_buffer_insert(lines, &end, (text + "\n").c_str(), -1);
  gtk_text_view_scroll_to_mark(list, gtk_text_buffer_get_insert(lines), 0, FALSE, 0, 0);
}

static std::string Read(const char* path) {
  g_autofree char* text = nullptr;
  g_autoptr(GError) error = nullptr;
  if (!g_file_get_contents(path, &text, nullptr, &error)) g_error("%s", error->message);
  return text;
}

static void OnMessage(WebKitUserContentManager*, WebKitJavascriptResult* result, gpointer) {
  JSCValue* value = webkit_javascript_result_get_js_value(result);
  if (!jsc_value_is_string(value)) return Log("dropped a message that is no text");
  g_autofree char* text = jsc_value_to_string(value);
  Log(text);
  failed |= strstr(text, "FAIL") != nullptr;
  if (quits && (strstr(text, "test done") || strstr(text, "ended early") || strstr(text, "could not load")))
    gtk_main_quit();
}

static void OnButton(GtkButton*, gpointer name) {
  const std::string script = std::string("command('") + static_cast<const char*>(name) + "')";
  webkit_web_view_evaluate_javascript(view, script.c_str(), -1, nullptr, nullptr, nullptr, nullptr, nullptr);
}

static gboolean OnPermission(WebKitWebView*, WebKitPermissionRequest* request, gpointer) {
  Log(std::string("denied: ") + G_OBJECT_TYPE_NAME(request));
  webkit_permission_request_deny(request);
  return TRUE;
}

static gboolean OnPolicy(WebKitWebView*, WebKitPolicyDecision* decision, WebKitPolicyDecisionType type, gpointer) {
  if (type == WEBKIT_POLICY_DECISION_TYPE_RESPONSE) return FALSE;
  auto* action = webkit_navigation_policy_decision_get_navigation_action(WEBKIT_NAVIGATION_POLICY_DECISION(decision));
  const char* uri = webkit_uri_request_get_uri(webkit_navigation_action_get_request(action));
  const bool isNew = type == WEBKIT_POLICY_DECISION_TYPE_NEW_WINDOW_ACTION;
  const char* const frames[] = {"https://www.youtube.com/", "https://www.youtube-nocookie.com/"};
  bool isKnown = !isNew && strcmp(uri, kOrigin) == 0;
  // This does not say which frame it is about, so only the policy of the page keeps other frames out.
  for (const char* frame : frames) isKnown |= !isNew && g_str_has_prefix(uri, frame);
  Log(std::string(isKnown ? "opens: " : isNew ? "would open in the browser: " : "refused to open: ") + uri);
  if (isKnown) return FALSE;
  webkit_policy_decision_ignore(decision);
  return TRUE;
}

static void OnEnd(WebKitWebView*, WebKitWebProcessTerminationReason reason, gpointer) {
  Log("FAIL the page's program ended, reason " + std::to_string(reason));
  failed = true;
  if (quits) gtk_main_quit();
}

static gboolean OnTooLong(gpointer) {
  Log("FAIL took too long");
  failed = true;
  gtk_main_quit();
  return FALSE;
}

int main(int argc, char** argv) {
  gtk_init(&argc, &argv);
  const char *page = nullptr, *fake = nullptr;
  bool sandbox = true;
  for (int i = 1; i < argc; i++) {
    if (!strcmp(argv[i], "--fake") && i + 1 < argc) fake = argv[++i];
    else if (!strcmp(argv[i], "--no-sandbox")) sandbox = false;
    else if (!strcmp(argv[i], "--quit")) quits = true;
    else page = argv[i];
  }
  if (!page) return fprintf(stderr, "Name page.html.\n"), 2;

  // Nothing stays on the disk.
  WebKitWebContext* context = webkit_web_context_new_ephemeral();
  webkit_web_context_set_sandbox_enabled(context, sandbox);
  WebKitUserContentManager* content = webkit_user_content_manager_new();
  g_signal_connect(content, "script-message-received::null9", G_CALLBACK(OnMessage), nullptr);
  webkit_user_content_manager_register_script_message_handler(content, "null9");
  if (fake) {
    webkit_user_content_manager_add_script(content, webkit_user_script_new(Read(fake).c_str(),
        WEBKIT_USER_CONTENT_INJECT_TOP_FRAME, WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_START, nullptr, nullptr));
  }
  WebKitWebsitePolicies* policies = webkit_website_policies_new_with_policies("autoplay", WEBKIT_AUTOPLAY_ALLOW, nullptr);
  view = WEBKIT_WEB_VIEW(g_object_new(WEBKIT_TYPE_WEB_VIEW, "web-context", context, "user-content-manager", content,
                                      "website-policies", policies, nullptr));
  g_signal_connect(view, "permission-request", G_CALLBACK(OnPermission), nullptr);
  g_signal_connect(view, "decide-policy", G_CALLBACK(OnPolicy), nullptr);
  g_signal_connect(view, "web-process-terminated", G_CALLBACK(OnEnd), nullptr);

  GtkWidget* window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
  gtk_window_set_default_size(GTK_WINDOW(window), 960, 780);
  gtk_window_set_title(GTK_WINDOW(window), "Null9 YouTube trial");
  g_signal_connect(window, "destroy", G_CALLBACK(gtk_main_quit), nullptr);
  GtkWidget* column = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
  gtk_container_add(GTK_CONTAINER(window), column);
  gtk_box_pack_start(GTK_BOX(column), GTK_WIDGET(view), TRUE, TRUE, 0);
  GtkWidget* row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
  gtk_box_pack_start(GTK_BOX(column), row, FALSE, FALSE, 8);
  static const char* const buttons[][2] = {
      {"Play", "play"}, {"Pause", "pause"}, {"Skip 30 seconds", "skip"}, {"Test again", "test"}};
  for (auto& [label, name] : buttons) {
    GtkWidget* button = gtk_button_new_with_label(label);
    g_signal_connect(button, "clicked", G_CALLBACK(OnButton), const_cast<char*>(name));
    gtk_box_pack_start(GTK_BOX(row), button, FALSE, FALSE, 8);
  }
  list = GTK_TEXT_VIEW(gtk_text_view_new());
  gtk_text_view_set_editable(list, FALSE);
  lines = gtk_text_view_get_buffer(list);
  GtkWidget* scroll = gtk_scrolled_window_new(nullptr, nullptr);
  gtk_widget_set_size_request(scroll, -1, 180);
  gtk_container_add(GTK_CONTAINER(scroll), GTK_WIDGET(list));
  gtk_box_pack_start(GTK_BOX(column), scroll, FALSE, FALSE, 0);
  gtk_widget_show_all(window);

  Log("WebKitGTK " + std::to_string(webkit_get_major_version()) + "." + std::to_string(webkit_get_minor_version()) +
      "." + std::to_string(webkit_get_micro_version()) + (sandbox ? ", in its sandbox" : ", without its sandbox"));
  webkit_web_view_load_html(view, Read(page).c_str(), kOrigin);
  if (quits) g_timeout_add_seconds(120, OnTooLong, nullptr);
  gtk_main();
  return failed;
}
