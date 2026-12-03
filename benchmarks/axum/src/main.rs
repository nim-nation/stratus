use axum::{
    extract::{Path, Request},
    http::header,
    middleware::{self, Next},
    response::Response,
    routing::{get, post},
    Router,
};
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

async fn user(Path(id): Path<u32>) -> String {
    format!(r#"{{"id":{}}}"#, id)
}

async fn echo(body: String) -> String {
    format!(r#"{{"bytes":{}}}"#, body.len())
}

async fn mw(req: Request, next: Next) -> Response {
    let _ = req.headers().get("x-bench");
    next.run(req).await
}

#[tokio::main]
async fn main() {
    let mw_router = Router::new()
        .route("/mw", get(|| async { "ok" }))
        .layer(middleware::from_fn(mw))
        .layer(middleware::from_fn(mw))
        .layer(middleware::from_fn(mw));

    let app = Router::new()
        .route("/text", get(|| async { "Hello, World!" }))
        .route("/json", get(json))
        .route("/big", get(|| async { big() }))
        .route("/users/{id}", get(user))
        .route("/echo", post(echo))
        .merge(mw_router);

    let listener = tokio::net::TcpListener::bind("0.0.0.0:3005")
        .await
        .unwrap();
    axum::serve(listener, app).await.unwrap();
}
