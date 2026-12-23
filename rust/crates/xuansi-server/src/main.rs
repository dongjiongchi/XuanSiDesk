use axum::{
    extract::{
        ws::{Message, WebSocket, WebSocketUpgrade},
        State,
    },
    response::IntoResponse,
    routing::get,
    Json, Router,
};
use dashmap::DashMap;
use serde::Serialize;
use std::{net::SocketAddr, sync::Arc};
use tokio::net::UdpSocket;
use tracing::{info, warn};

#[derive(Clone, Default)]
pub struct ServerState {
    /// Active registered devices: device_id -> observed public address
    pub peers: Arc<DashMap<String, String>>,
}

#[derive(Serialize)]
struct HealthResponse {
    service: &'static str,
    status: &'static str,
    online_peers: usize,
}

pub fn build_router(state: ServerState) -> Router {
    Router::new()
        .route("/health", get(health_handler))
        .route("/ws", get(ws_signaling_handler))
        .with_state(state)
}

async fn health_handler(State(state): State<ServerState>) -> Json<HealthResponse> {
    Json(HealthResponse {
        service: "xuansi-server",
        status: "ok",
        online_peers: state.peers.len(),
    })
}

async fn ws_signaling_handler(
    ws: WebSocketUpgrade,
    State(_state): State<ServerState>,
) -> impl IntoResponse {
    ws.on_upgrade(handle_signaling_socket)
}

async fn handle_signaling_socket(mut socket: WebSocket) {
    while let Some(Ok(msg)) = socket.recv().await {
        match msg {
            Message::Ping(payload) => {
                let _ = socket.send(Message::Pong(payload)).await;
            }
            Message::Close(_) => break,
            _ => {
                // Full protobuf signaling dispatch will be implemented in Milestone 1.
            }
        }
    }
}

/// Minimal UDP echo/reflection listener for NAT public endpoint discovery (STUN foundation).
async fn run_udp_stun_listener(addr: SocketAddr) -> anyhow::Result<()> {
    let socket = UdpSocket::bind(addr).await?;
    info!(%addr, "UDP STUN/hole-punch reflection listener started");
    let mut buf = [0u8; 1500];
    loop {
        match socket.recv_from(&mut buf).await {
            Ok((_len, peer)) => {
                let reply = format!("XUANSI_OBSERVED {}", peer);
                let _ = socket.send_to(reply.as_bytes(), peer).await;
            }
            Err(err) => {
                warn!(?err, "UDP listener receive error");
            }
        }
    }
}

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    tracing_subscriber::fmt()
        .with_env_filter(
            tracing_subscriber::EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| "xuansi_server=info".into()),
        )
        .init();

    let state = ServerState::default();
    let app = build_router(state);

    let http_addr: SocketAddr = "0.0.0.0:21116".parse()?;
    let stun_addr: SocketAddr = "0.0.0.0:21117".parse()?;

    tokio::spawn(async move {
        if let Err(err) = run_udp_stun_listener(stun_addr).await {
            warn!(?err, "UDP STUN listener exited");
        }
    });

    info!(%http_addr, "xuansi-server HTTP/WS signaling listening");
    let listener = tokio::net::TcpListener::bind(http_addr).await?;
    axum::serve(listener, app).await?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn server_state_tracks_peers() {
        let state = ServerState::default();
        state
            .peers
            .insert("123456789".into(), "203.0.113.10:51234".into());
        assert_eq!(state.peers.len(), 1);
    }
}
