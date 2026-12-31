//! Runs the share part against a media server that takes nothing newer than H.264.

#![cfg(target_os = "linux")]

mod common;

use std::time::{Duration, Instant};

use serde_json::json;

use common::{App, FIRST, ONLY_CODECS, Viewer, hex, room, share_token, to_server};

#[tokio::test(flavor = "multi_thread")]
async fn sends_h264_if_the_server_does_not_take_the_format() {
    ONLY_CODECS.set(&["audio/opus", "video/vp8", "video/h264", "video/rtx"]).unwrap();
    for format in ["av1", "h265"] {
        let room = room();
        let friend = Viewer::join(&room, "friend", &[(0, FIRST)]).await;
        let mut app = App::start_with(|part| part.env("ENCODED_FOR", "600"));
        app.choose_as(format);
        app.say(json!({ "key": { "slot": 0, "key": hex(FIRST) } }));
        app.say(json!({ "use": { "slot": 0 } }));
        app.say(to_server(share_token(&room)));
        app.expect(json!({ "is": "connected" }));
        // In either order.
        let mut next = [json!({ "is": "encoded_by", "encoder": "nvenc" }), json!({ "is": "lost" })];
        let deadline = Instant::now() + Duration::from_secs(15);
        while app.reports.len() < 2 {
            app.say(json!("alive"));
            app.read(Instant::now() + Duration::from_millis(100));
            assert!(Instant::now() < deadline, "{:?}", app.reports);
        }
        if app.reports[0] == next[1] {
            next.reverse();
        }
        for report in next {
            app.expect(report);
        }
        app.say(to_server(share_token(&room)));
        app.expect(json!({ "is": "connected" }));
        app.expect(json!({ "is": "encrypted" }));
        friend.sees_more().await;
        // It does not try again.
        app.wait(2).await;
        assert!(app.reports.is_empty(), "{:?}", app.reports);
    }
}
