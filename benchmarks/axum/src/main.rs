use axum::{http::header, routing::get, Router};
use std::sync::OnceLock;

fn big() -> &'static str {
    static BIG: OnceLock<String> = OnceLock::new();
    BIG.get_or_init(|| "x".repeat(1024 * 1024)).as_str()
}

async fn json() -> impl axum::response::IntoResponse {
    (
        [(header::CONTENT_TYPE, "application/json")],
        r#"{"message":"Hello, World!"}"#,
    )
}

#[tokio::main]
async fn main() {
    let app = Router::new()
        .route("/text", get(|| async { "Hello, World!" }))
        .route("/json", get(json))
        .route("/big", get(|| async { big() }));

    let listener = tokio::net::TcpListener::bind("0.0.0.0:3005")
        .await
        .unwrap();
    axum::serve(listener, app).await.unwrap();
}
