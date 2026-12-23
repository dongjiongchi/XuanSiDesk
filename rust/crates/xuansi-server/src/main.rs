use axum::{
    extract::{
        ws::{Message, WebSocket, WebSocketUpgrade},
        ConnectInfo, State,
    },
    response::IntoResponse,
    routing::get,
    Json, Router,
};
use dashmap::DashMap;
use futures_util::{SinkExt, StreamExt};
use prost::Message as ProstMessage;
use serde::Serialize;
use std::{
    net::SocketAddr,
    sync::Arc,
    time::{SystemTime, UNIX_EPOCH},
};
use tokio::{net::UdpSocket, sync::mpsc};
use tracing::{info, warn};
use xuansi_proto::signaling::{
    signaling_envelope::Payload, ConnectPeerAnswer, ConnectPeerOffer, ConnectPeerRequest,
    RegisterDeviceRequest, RegisterDeviceResponse, SignalingEnvelope,
};

#[derive(Clone)]
pub struct PeerEntry {
    pub device_id: String,
    pub device_name: String,
    pub observed_addr: SocketAddr,
    pub tx: mpsc::UnboundedSender<Vec<u8>>,
}

#[derive(Clone)]
pub struct ServerState {
    /// Active registered devices: device_id -> PeerEntry
    pub peers: Arc<DashMap<String, PeerEntry>>,
    /// Active pending sessions: session_id -> caller_device_id
    pub pending_sessions: Arc<DashMap<String, String>>,
    /// Advertised relay endpoint for symmetric-NAT fallback
    pub relay_endpoint: String,
}

impl Default for ServerState {
    fn default() -> Self {
        Self {
            peers: Arc::new(DashMap::new()),
            pending_sessions: Arc::new(DashMap::new()),
            relay_endpoint: "127.0.0.1:21117".to_string(),
        }
    }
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
    ConnectInfo(peer_addr): ConnectInfo<SocketAddr>,
    State(state): State<ServerState>,
) -> impl IntoResponse {
    ws.on_upgrade(move |socket| handle_signaling_socket(socket, peer_addr, state))
}

async fn handle_signaling_socket(socket: WebSocket, peer_addr: SocketAddr, state: ServerState) {
    let (mut ws_tx, mut ws_rx) = socket.split();
    let (tx, mut rx) = mpsc::unbounded_channel::<Vec<u8>>();

    let writer = tokio::spawn(async move {
        while let Some(bytes) = rx.recv().await {
            if ws_tx.send(Message::Binary(bytes)).await.is_err() {
                break;
            }
        }
    });

    let mut registered_device_id: Option<String> = None;

    while let Some(Ok(msg)) = ws_rx.next().await {
        match msg {
            Message::Binary(data) => match SignalingEnvelope::decode(data.as_slice()) {
                Ok(envelope) => {
                    if let Some(payload) = envelope.payload {
                        match payload {
                            Payload::RegisterRequest(req) => {
                                handle_register(
                                    req,
                                    peer_addr,
                                    &tx,
                                    &state,
                                    &mut registered_device_id,
                                );
                            }
                            Payload::ConnectRequest(req) => {
                                handle_connect_request(req, &tx, &state);
                            }
                            Payload::ConnectAnswer(ans) => {
                                handle_connect_answer(ans, &state);
                            }
                            _ => {}
                        }
                    }
                }
                Err(err) => {
                    warn!(%peer_addr, ?err, "failed to decode SignalingEnvelope");
                }
            },
            Message::Close(_) => break,
            _ => {}
        }
    }

    if let Some(device_id) = registered_device_id {
        state.peers.remove(&device_id);
        info!(%device_id, "peer disconnected and removed from registry");
    }
    writer.abort();
}

fn send_envelope(tx: &mpsc::UnboundedSender<Vec<u8>>, payload: Payload) {
    let env = SignalingEnvelope {
        payload: Some(payload),
    };
    let mut buf = Vec::with_capacity(env.encoded_len());
    if env.encode(&mut buf).is_ok() {
        let _ = tx.send(buf);
    }
}

fn handle_register(
    req: RegisterDeviceRequest,
    peer_addr: SocketAddr,
    tx: &mpsc::UnboundedSender<Vec<u8>>,
    state: &ServerState,
    registered_device_id: &mut Option<String>,
) {
    if req.device_id.len() != 9 || !req.device_id.chars().all(|c| c.is_ascii_digit()) {
        send_envelope(
            tx,
            Payload::RegisterResponse(RegisterDeviceResponse {
                accepted: false,
                observed_public_ip: peer_addr.ip().to_string(),
                observed_public_port: peer_addr.port() as u32,
                error_message: "invalid 9-digit device_id".to_string(),
            }),
        );
        return;
    }

    let device_id = req.device_id.clone();
    state.peers.insert(
        device_id.clone(),
        PeerEntry {
            device_id: device_id.clone(),
            device_name: req.device_name,
            observed_addr: peer_addr,
            tx: tx.clone(),
        },
    );
    *registered_device_id = Some(device_id.clone());
    info!(%device_id, %peer_addr, "device registered on signaling server");

    send_envelope(
        tx,
        Payload::RegisterResponse(RegisterDeviceResponse {
            accepted: true,
            observed_public_ip: peer_addr.ip().to_string(),
            observed_public_port: peer_addr.port() as u32,
            error_message: String::new(),
        }),
    );
}

fn handle_connect_request(
    req: ConnectPeerRequest,
    caller_tx: &mpsc::UnboundedSender<Vec<u8>>,
    state: &ServerState,
) {
    if let Some(target) = state.peers.get(&req.target_device_id) {
        let now_ms = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_millis() as u64;
        // Coordinate simultaneous UDP hole-punching 250ms from now.
        let punch_at_unix_ms = now_ms + 250;

        state
            .pending_sessions
            .insert(req.session_id.clone(), req.caller_device_id.clone());

        send_envelope(
            &target.tx,
            Payload::ConnectOffer(ConnectPeerOffer {
                session_id: req.session_id,
                caller_device_id: req.caller_device_id,
                caller_static_x25519_key: req.caller_static_x25519_key,
                caller_candidates: req.caller_candidates,
                punch_at_unix_ms,
            }),
        );
    } else {
        send_envelope(
            caller_tx,
            Payload::ConnectAnswer(ConnectPeerAnswer {
                session_id: req.session_id,
                accepted: false,
                callee_candidates: vec![],
                relay_token: String::new(),
                relay_endpoint: String::new(),
                reject_reason: format!("target device {} is offline", req.target_device_id),
            }),
        );
    }
}

fn handle_connect_answer(mut ans: ConnectPeerAnswer, state: &ServerState) {
    if let Some((_, caller_id)) = state.pending_sessions.remove(&ans.session_id) {
        if ans.accepted && ans.relay_endpoint.is_empty() {
            ans.relay_endpoint = state.relay_endpoint.clone();
            ans.relay_token = format!("relay-{}", ans.session_id);
        }
        if let Some(caller) = state.peers.get(&caller_id) {
            send_envelope(&caller.tx, Payload::ConnectAnswer(ans));
        }
    }
}

/// UDP STUN reflection & zero-trust encrypted relay listener.
/// Packet format:
/// - `STUN` (4 bytes): replies with `XUANSI_OBSERVED <ip:port>`
/// - `RLY1` (4 bytes) + 16-byte session_id + ciphertext: zero-trust relays to the other peer in the session.
async fn run_udp_stun_and_relay_listener(addr: SocketAddr) -> anyhow::Result<()> {
    let socket = UdpSocket::bind(addr).await?;
    info!(%addr, "UDP STUN & zero-trust Relay listener started");

    // session_id (16 bytes) -> [peer_a, peer_b]
    let relay_pairs: DashMap<[u8; 16], Vec<SocketAddr>> = DashMap::new();
    let mut buf = [0u8; 2048];

    loop {
        match socket.recv_from(&mut buf).await {
            Ok((len, peer)) => {
                if len >= 20 && &buf[..4] == b"RLY1" {
                    let mut sid = [0u8; 16];
                    sid.copy_from_slice(&buf[4..20]);
                    let mut entry = relay_pairs.entry(sid).or_default();
                    if !entry.contains(&peer) && entry.len() < 2 {
                        entry.push(peer);
                    }
                    let targets: Vec<SocketAddr> =
                        entry.iter().copied().filter(|&p| p != peer).collect();
                    drop(entry);
                    for target in targets {
                        let _ = socket.send_to(&buf[..len], target).await;
                    }
                } else {
                    let reply = format!("XUANSI_OBSERVED {}", peer);
                    let _ = socket.send_to(reply.as_bytes(), peer).await;
                }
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
        if let Err(err) = run_udp_stun_and_relay_listener(stun_addr).await {
            warn!(?err, "UDP STUN/Relay listener exited");
        }
    });

    info!(%http_addr, "xuansi-server HTTP/WS signaling listening");
    let listener = tokio::net::TcpListener::bind(http_addr).await?;
    axum::serve(
        listener,
        app.into_make_service_with_connect_info::<SocketAddr>(),
    )
    .await?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use tokio_tungstenite::{connect_async, tungstenite::Message as WsMsg};
    use xuansi_proto::signaling::{CandidateKind, IceCandidate, Platform};

    #[tokio::test]
    async fn end_to_end_signaling_register_and_p2p_coordination() {
        let state = ServerState::default();
        let app = build_router(state.clone());
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();

        let server = tokio::spawn(async move {
            axum::serve(
                listener,
                app.into_make_service_with_connect_info::<SocketAddr>(),
            )
            .await
            .unwrap();
        });

        let url = format!("ws://{addr}/ws");
        let (mut host_ws, _) = connect_async(&url).await.unwrap();
        let (mut ctrl_ws, _) = connect_async(&url).await.unwrap();

        // 1. Host registers 9-digit Device ID
        let host_reg = SignalingEnvelope {
            payload: Some(Payload::RegisterRequest(RegisterDeviceRequest {
                device_id: "100200300".into(),
                identity_pub_key: vec![1; 32],
                static_x25519_key: vec![2; 32],
                device_name: "Mac Studio Host".into(),
                platform: Platform::Macos as i32,
                app_version: "0.1.0".into(),
                local_candidates: vec![],
            })),
        };
        host_ws
            .send(WsMsg::Binary(host_reg.encode_to_vec()))
            .await
            .unwrap();
        let host_resp_raw = host_ws.next().await.unwrap().unwrap().into_data();
        let host_resp = SignalingEnvelope::decode(host_resp_raw.as_slice()).unwrap();
        assert!(matches!(
            host_resp.payload,
            Some(Payload::RegisterResponse(RegisterDeviceResponse {
                accepted: true,
                ..
            }))
        ));

        // 2. Controller registers 9-digit Device ID
        let ctrl_reg = SignalingEnvelope {
            payload: Some(Payload::RegisterRequest(RegisterDeviceRequest {
                device_id: "900800700".into(),
                identity_pub_key: vec![3; 32],
                static_x25519_key: vec![4; 32],
                device_name: "MacBook Pro Controller".into(),
                platform: Platform::Macos as i32,
                app_version: "0.1.0".into(),
                local_candidates: vec![],
            })),
        };
        ctrl_ws
            .send(WsMsg::Binary(ctrl_reg.encode_to_vec()))
            .await
            .unwrap();
        let _ = ctrl_ws.next().await.unwrap().unwrap();

        // 3. Controller initiates P2P connection to Host
        let connect_req = SignalingEnvelope {
            payload: Some(Payload::ConnectRequest(ConnectPeerRequest {
                session_id: "sess-001".into(),
                target_device_id: "100200300".into(),
                caller_device_id: "900800700".into(),
                caller_static_x25519_key: vec![4; 32],
                caller_candidates: vec![IceCandidate {
                    ip: "192.168.1.20".into(),
                    port: 54321,
                    kind: CandidateKind::Host as i32,
                    priority: 100,
                }],
            })),
        };
        ctrl_ws
            .send(WsMsg::Binary(connect_req.encode_to_vec()))
            .await
            .unwrap();

        // 4. Host receives ConnectPeerOffer with synchronized punch_at_unix_ms
        let offer_raw = host_ws.next().await.unwrap().unwrap().into_data();
        let offer_env = SignalingEnvelope::decode(offer_raw.as_slice()).unwrap();
        match offer_env.payload {
            Some(Payload::ConnectOffer(offer)) => {
                assert_eq!(offer.session_id, "sess-001");
                assert_eq!(offer.caller_device_id, "900800700");
                assert!(offer.punch_at_unix_ms > 0);
            }
            other => panic!("expected ConnectOffer, got {other:?}"),
        }

        // 5. Host answers and Controller receives ConnectPeerAnswer + relay fallback token
        let answer = SignalingEnvelope {
            payload: Some(Payload::ConnectAnswer(ConnectPeerAnswer {
                session_id: "sess-001".into(),
                accepted: true,
                callee_candidates: vec![IceCandidate {
                    ip: "192.168.1.50".into(),
                    port: 21118,
                    kind: CandidateKind::Host as i32,
                    priority: 100,
                }],
                relay_token: String::new(),
                relay_endpoint: String::new(),
                reject_reason: String::new(),
            })),
        };
        host_ws
            .send(WsMsg::Binary(answer.encode_to_vec()))
            .await
            .unwrap();

        let ans_raw = ctrl_ws.next().await.unwrap().unwrap().into_data();
        let ans_env = SignalingEnvelope::decode(ans_raw.as_slice()).unwrap();
        match ans_env.payload {
            Some(Payload::ConnectAnswer(ans)) => {
                assert!(ans.accepted);
                assert_eq!(ans.relay_token, "relay-sess-001");
                assert_eq!(ans.callee_candidates.len(), 1);
            }
            other => panic!("expected ConnectAnswer, got {other:?}"),
        }

        server.abort();
    }
}
