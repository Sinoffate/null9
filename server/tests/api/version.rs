use sqlx::PgPool;

use crate::common::TestServer;

#[sqlx::test]
async fn only_people_who_run_the_installation_see_its_version(db: PgPool) {
    let server = TestServer::start(db).await;
    let ann = server.admin("ann").await;
    let (id, _) = ann.create_server().await;
    let ben = server.join(&ann, &id, "ben").await;

    let shown = ann.get("/version").await.ok(200);
    assert_eq!(shown["version"].as_str().unwrap().split('.').count(), 3);
    assert!(shown["released"].is_boolean());

    let error = ben.get("/version").await.ok(403);
    assert!(!error.to_string().contains(shown["version"].as_str().unwrap()));
    server.anyone().get("/version").await.ok(401);
}
