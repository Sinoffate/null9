//! The page in the browser between the login service and the app. It runs no scripts and loads
//! nothing.

use axum::{
    http::{
        HeaderValue, StatusCode,
        header::{
            CONTENT_SECURITY_POLICY, CONTENT_TYPE, REFERRER_POLICY, SET_COOKIE,
            X_CONTENT_TYPE_OPTIONS, X_FRAME_OPTIONS,
        },
    },
    response::{IntoResponse, Response},
};

use super::attempts::{Asked, Back};
use crate::{auth, challenges::Purpose};

/// Only the exact host that set it gets this one back.
pub const COOKIE: &str = "__Host-null9-login";

/// Like `deploy/invite.html`.
const STYLE: &str = "
  :root {
    --back: #122022; --panel: #213032; --text: #eaf3f0; --muted: #b3c0be;
    --button: #ffd24d; --on-button: #10272a;
  }
  @media (prefers-color-scheme: light) {
    :root {
      --back: #ffffff; --panel: #eef1f1; --text: #10272a; --muted: #47595c;
      --button: #123b40; --on-button: #ffffff;
    }
  }
  * { box-sizing: border-box; }
  body {
    margin: 0; min-height: 100vh; padding: 32px 20px; background: var(--back); color: var(--text);
    font: 1.0625rem/1.5 system-ui, sans-serif;
  }
  main { max-width: 28rem; margin: 0 auto; }
  svg { width: 72px; height: 72px; display: block; }
  h1 { font-size: 1.625rem; line-height: 1.25; margin: 20px 0 16px; overflow-wrap: anywhere; }
  p { margin: 0 0 16px; }
  dl { margin: 0 0 16px; padding: 16px; border-radius: 10px; background: var(--panel); }
  dt, .muted { color: var(--muted); }
  dt { font-size: 0.9375rem; }
  dd { margin: 0 0 12px; font-weight: 600; overflow-wrap: anywhere; }
  dd:last-child { margin: 0; }
  button {
    display: block; width: 100%; min-height: 48px; margin: 0 0 16px; padding: 11px 16px;
    border: 0; border-radius: 10px; background: var(--button); color: var(--on-button);
    font: inherit; font-weight: 600; cursor: pointer;
  }
  :focus-visible { outline: 3px solid var(--button); outline-offset: 3px; }
";

const SIGN: &str = r##"<svg viewBox="0 0 512 512" aria-hidden="true"><rect width="512" height="512" rx="112" fill="#153f45"/><g transform="translate(256 256) scale(10.989) translate(-21 -13)" fill="none" stroke="#ffd24d" stroke-width="5" stroke-linecap="round"><path d="M3 11a8 8 0 0 1 16 0v4a8 8 0 0 1-16 0z"/><path d="M7 18 15 8"/><path d="M25 10a7 7 0 1 1 14 0a7 7 0 1 1-14 0z"/><path d="M39 10c0 7-3 11-8 13"/></g></svg>"##;

/// Nothing that someone chose may become a part of the page itself.
fn escape(text: &str) -> String {
    let mut safe = String::with_capacity(text.len());
    for c in text.chars() {
        match c {
            '&' => safe.push_str("&amp;"),
            '<' => safe.push_str("&lt;"),
            '>' => safe.push_str("&gt;"),
            '"' => safe.push_str("&quot;"),
            '\'' => safe.push_str("&#39;"),
            c => safe.push(c),
        }
    }
    safe
}

/// `form_to` is where its button may lead, with everything that follows.
fn page(status: StatusCode, title: &str, rest: &str, form_to: &str) -> Response {
    let mark = auth::secret::<16>();
    let title = escape(title);
    let html = format!(
        "<!doctype html>\n<html lang=\"en\">\n<meta charset=\"utf-8\">\n\
         <meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n\
         <meta name=\"robots\" content=\"noindex\">\n\
         <meta name=\"color-scheme\" content=\"dark light\">\n<title>{title}</title>\n\
         <link rel=\"icon\" href=\"data:,\">\n<style nonce=\"{mark}\">{STYLE}</style>\n\
         <main>\n{SIGN}\n<h1>{title}</h1>\n{rest}</main>\n</html>\n"
    );
    let rules = format!(
        "default-src 'none'; style-src 'nonce-{mark}'; img-src data:; form-action {form_to}; \
         base-uri 'none'; frame-ancestors 'none'"
    );
    let mut response = (status, html).into_response();
    let headers = response.headers_mut();
    headers.insert(CONTENT_TYPE, HeaderValue::from_static("text/html; charset=utf-8"));
    headers.insert(REFERRER_POLICY, HeaderValue::from_static("no-referrer"));
    headers.insert(X_CONTENT_TYPE_OPTIONS, HeaderValue::from_static("nosniff"));
    headers.insert(X_FRAME_OPTIONS, HeaderValue::from_static("DENY"));
    let rules = HeaderValue::try_from(rules).expect("made of plain letters");
    headers.insert(CONTENT_SECURITY_POLICY, rules);
    response
}

/// Asks the person to press. `value` goes into the page and into a cookie, and only both
/// together count.
pub fn ask(asked: &Asked, value: &str, own_host: &str) -> Response {
    // Never the display name, which can look like someone else's.
    let name = asked.username.as_deref().unwrap_or_default();
    const ONLY_CONFIRMS: &str = "This page only confirms that it is you. You finish in Null9.";
    let confirm = |title: String| (title, ONLY_CONFIRMS, "Confirm that it is me");
    let (title, words, button) = match asked.purpose {
        Purpose::SignIn | Purpose::TakeOver => ("Sign in to Null9?".into(), "", "Sign in"),
        Purpose::Tie(_) => (
            format!("Tie your login to the Null9 account {name}?"),
            "From then on, you sign in to that account with this login.",
            "Tie it",
        ),
        Purpose::Delete(_) => confirm(format!("Delete the Null9 account {name}?")),
        Purpose::Change(_) | Purpose::Add(_) => {
            confirm(format!("Change the second step of the Null9 account {name}?"))
        }
        Purpose::Update(_) => confirm(format!("Update this Null9 server as {name}?")),
        Purpose::StartOver(_) => {
            confirm(format!("Start over with the private messages of the Null9 account {name}?"))
        }
        Purpose::GiveServer { .. } => {
            confirm(format!("Give a server of the Null9 account {name} to someone else?"))
        }
        Purpose::DeleteServer { .. } => {
            confirm(format!("Delete a server of the Null9 account {name}?"))
        }
        Purpose::PickStandIn { .. } => {
            confirm(format!("Ask someone to stand in for the Null9 account {name}?"))
        }
        Purpose::AcceptStandIn { .. } => {
            confirm(format!("Become a stand-in with the Null9 account {name}?"))
        }
        Purpose::StepIn { .. } => {
            confirm(format!("Step in for the owner of a server with the Null9 account {name}?"))
        }
        Purpose::TakeBack { .. } => {
            confirm(format!("Take a server back with the Null9 account {name}?"))
        }
    };
    let words = if words.is_empty() { String::new() } else { format!("<p>{words}</p>\n") };
    let device = match &*asked.device_name {
        "" => String::new(),
        name => format!("<dt>On the device that calls itself</dt><dd>{}</dd>\n", escape(name)),
    };
    let rest = format!(
        "<dl>\n{device}<dt>Server</dt><dd>{}</dd>\n</dl>\n{words}\
         <form method=\"post\" action=\"press\">\n\
         <input type=\"hidden\" name=\"value\" value=\"{value}\">\n\
         <button>{button}</button>\n</form>\n\
         <p class=\"muted\">Did you not just start this? Then close this page, and nothing \
         happens.</p>\n",
        escape(own_host)
    );
    // Browsers hold the way on after the press to this too.
    let form_to = match asked.back {
        Back::Port(port) => format!("'self' http://127.0.0.1:{port}"),
        Back::Android => "'self' null9:".into(),
    };
    let mut response = page(StatusCode::OK, &title, &rest, &form_to);
    let cookie =
        format!("{COOKIE}={value}; Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age=600");
    let cookie = HeaderValue::try_from(cookie).expect("made of plain letters");
    response.headers_mut().insert(SET_COOKIE, cookie);
    response
}

/// The same for everything that went wrong, so that it tells nobody which attempts exist.
pub fn over() -> Response {
    let rest = "<p>Nothing happened. Go back to Null9 and start again there.</p>\n";
    page(StatusCode::BAD_REQUEST, "This page doesn't work any more", rest, "'none'")
}

/// For the test on the command line.
pub fn test_goes_on() -> Response {
    let rest = "<p>You can close this page. The test goes on in the terminal.</p>\n";
    page(StatusCode::OK, "Go back to the terminal", rest, "'none'")
}

#[cfg(test)]
mod tests {
    use super::*;
    use uuid::Uuid;

    #[tokio::test]
    async fn what_someone_chose_stays_text() {
        let asked = Asked {
            purpose: Purpose::Delete(Uuid::nil()),
            username: Some("ann".into()),
            device_name: "</dd><script>'\"&".into(),
            back: Back::Port(4_000),
            secret_hash: [0; 32],
        };
        let response = ask(&asked, "value", "voice.example.org");
        let rules = response.headers()[CONTENT_SECURITY_POLICY].to_str().unwrap().to_owned();
        assert!(rules.contains("form-action 'self' http://127.0.0.1:4000;"), "{rules}");
        let body = axum::body::to_bytes(response.into_body(), 100_000).await.unwrap();
        let body = String::from_utf8(body.to_vec()).unwrap();
        assert!(body.contains("<title>Delete the Null9 account ann?</title>"));
        assert!(body.contains("<dd>&lt;/dd&gt;&lt;script&gt;&#39;&quot;&amp;</dd>"));
        assert!(!body.contains("<script"));
    }
}
