use std::net::SocketAddr;
use thiserror::Error;
use tokio::net::UdpSocket;
use x25519_dalek::PublicKey as X25519PublicKey;
use xuansi_crypto::{CryptoError, DeviceIdentity, SessionCipher};

const HANDSHAKE_MAGIC: &[u8; 4] = b"XSH1";
const DATA_MAGIC: &[u8; 4] = b"XSD1";

#[derive(Debug, Error)]
pub enum TransportError {
    #[error("io error: {0}")]
    Io(#[from] std::io::Error),
    #[error("crypto error: {0}")]
    Crypto(#[from] CryptoError),
    #[error("invalid handshake packet")]
    InvalidHandshake,
    #[error("invalid data packet")]
    InvalidDataPacket,
}

/// Real end-to-end encrypted UDP session channel supporting Direct IP and P2P hole-punched links.
pub struct EncryptedUdpSession {
    socket: UdpSocket,
    peer_addr: SocketAddr,
    cipher: SessionCipher,
}

impl EncryptedUdpSession {
    /// Host side: waits for an incoming X25519 E2EE handshake packet, replies with its public key,
    /// and returns an established encrypted session.
    pub async fn accept(
        socket: UdpSocket,
        identity: &DeviceIdentity,
        session_salt: &[u8],
    ) -> Result<Self, TransportError> {
        let mut buf = [0u8; 1500];
        let (len, peer_addr) = socket.recv_from(&mut buf).await?;
        if len < 36 || &buf[..4] != HANDSHAKE_MAGIC {
            return Err(TransportError::InvalidHandshake);
        }
        let mut peer_key_bytes = [0u8; 32];
        peer_key_bytes.copy_from_slice(&buf[4..36]);
        let peer_pub = X25519PublicKey::from(peer_key_bytes);

        let mut reply = [0u8; 36];
        reply[..4].copy_from_slice(HANDSHAKE_MAGIC);
        reply[4..36].copy_from_slice(identity.x25519_public_key().as_bytes());
        socket.send_to(&reply, peer_addr).await?;

        let cipher = identity.derive_session_cipher(&peer_pub, session_salt);
        Ok(Self {
            socket,
            peer_addr,
            cipher,
        })
    }

    /// Controller side: sends X25519 public key to `peer_addr` with automatic retry (every 300ms up to 10s),
    /// receives host's public key, and establishes an authenticated E2EE ChaCha20-Poly1305 session.
    pub async fn connect(
        peer_addr: SocketAddr,
        identity: &DeviceIdentity,
        session_salt: &[u8],
    ) -> Result<Self, TransportError> {
        let bind_addr = if peer_addr.is_ipv6() {
            "[::]:0"
        } else {
            "0.0.0.0:0"
        };
        let socket = UdpSocket::bind(bind_addr).await?;

        let mut hello = [0u8; 36];
        hello[..4].copy_from_slice(HANDSHAKE_MAGIC);
        hello[4..36].copy_from_slice(identity.x25519_public_key().as_bytes());

        let mut buf = [0u8; 1500];
        let mut peer_pub_opt: Option<X25519PublicKey> = None;

        for _ in 0..33 {
            socket.send_to(&hello, peer_addr).await?;
            match tokio::time::timeout(
                std::time::Duration::from_millis(300),
                socket.recv_from(&mut buf),
            )
            .await
            {
                Ok(Ok((len, _))) if len >= 36 && &buf[..4] == HANDSHAKE_MAGIC => {
                    let mut peer_key_bytes = [0u8; 32];
                    peer_key_bytes.copy_from_slice(&buf[4..36]);
                    peer_pub_opt = Some(X25519PublicKey::from(peer_key_bytes));
                    break;
                }
                _ => continue,
            }
        }

        let peer_pub = peer_pub_opt.ok_or(TransportError::InvalidHandshake)?;
        let cipher = identity.derive_session_cipher(&peer_pub, session_salt);
        Ok(Self {
            socket,
            peer_addr,
            cipher,
        })
    }

    pub fn peer_addr(&self) -> SocketAddr {
        self.peer_addr
    }

    /// Encrypts and transmits a payload frame (control message, virtual display profile, or media datagram).
    pub async fn send_encrypted(&mut self, plaintext: &[u8]) -> Result<(), TransportError> {
        let (seq, ciphertext) = self.cipher.encrypt(plaintext)?;
        let mut packet = Vec::with_capacity(4 + 8 + ciphertext.len());
        packet.extend_from_slice(DATA_MAGIC);
        packet.extend_from_slice(&seq.to_be_bytes());
        packet.extend_from_slice(&ciphertext);
        self.socket.send_to(&packet, self.peer_addr).await?;
        Ok(())
    }

    /// Receives, authenticates, anti-replay checks, and decrypts a payload frame.
    pub async fn recv_encrypted(&mut self) -> Result<Vec<u8>, TransportError> {
        let mut buf = [0u8; 65535];
        let (len, _) = self.socket.recv_from(&mut buf).await?;
        if len < 12 || &buf[..4] != DATA_MAGIC {
            return Err(TransportError::InvalidDataPacket);
        }
        let mut seq_bytes = [0u8; 8];
        seq_bytes.copy_from_slice(&buf[4..12]);
        let seq = u64::from_be_bytes(seq_bytes);
        let plaintext = self.cipher.decrypt(seq, &buf[12..len])?;
        Ok(plaintext)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn direct_udp_e2ee_session_roundtrip() {
        let host_id = DeviceIdentity::generate();
        let ctrl_id = DeviceIdentity::generate();
        let salt = b"xuansi-direct-loopback-v1";

        let host_sock = UdpSocket::bind("127.0.0.1:0").await.unwrap();
        let host_addr = host_sock.local_addr().unwrap();

        let host_task = tokio::spawn(async move {
            let mut session = EncryptedUdpSession::accept(host_sock, &host_id, salt)
                .await
                .unwrap();
            let msg = session.recv_encrypted().await.unwrap();
            assert_eq!(msg, b"DisplayCapabilityProfile:3840x2160@144");
            session
                .send_encrypted(b"ResolvedVirtualDisplaySpec:OK")
                .await
                .unwrap();
        });

        let mut ctrl_session = EncryptedUdpSession::connect(host_addr, &ctrl_id, salt)
            .await
            .unwrap();
        ctrl_session
            .send_encrypted(b"DisplayCapabilityProfile:3840x2160@144")
            .await
            .unwrap();
        let reply = ctrl_session.recv_encrypted().await.unwrap();
        assert_eq!(reply, b"ResolvedVirtualDisplaySpec:OK");

        host_task.await.unwrap();
    }
}
