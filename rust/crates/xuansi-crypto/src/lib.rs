use chacha20poly1305::{
    aead::{Aead, KeyInit},
    ChaCha20Poly1305, Key, Nonce,
};
use ed25519_dalek::{SigningKey, VerifyingKey};
use rand::rngs::OsRng;
use thiserror::Error;
use x25519_dalek::{PublicKey as X25519PublicKey, StaticSecret};

#[derive(Debug, Error)]
pub enum CryptoError {
    #[error("encryption failed")]
    EncryptFailed,
    #[error("decryption failed or authentication tag mismatch")]
    DecryptFailed,
    #[error("replay detected for nonce {0}")]
    ReplayDetected(u64),
}

/// Long-term cryptographic identity of a XuanSiDesk device.
pub struct DeviceIdentity {
    signing_key: SigningKey,
    x25519_secret: StaticSecret,
    device_id: String,
}

impl DeviceIdentity {
    pub fn generate() -> Self {
        let signing_key = SigningKey::generate(&mut OsRng);
        let x25519_secret = StaticSecret::random_from_rng(OsRng);
        let device_id = derive_device_id(&signing_key.verifying_key());
        Self {
            signing_key,
            x25519_secret,
            device_id,
        }
    }

    pub fn device_id(&self) -> &str {
        &self.device_id
    }

    pub fn verifying_key(&self) -> VerifyingKey {
        self.signing_key.verifying_key()
    }

    pub fn x25519_public_key(&self) -> X25519PublicKey {
        X25519PublicKey::from(&self.x25519_secret)
    }

    /// Derives an authenticated E2EE session cipher with a remote peer's X25519 public key.
    pub fn derive_session_cipher(
        &self,
        peer_public: &X25519PublicKey,
        session_salt: &[u8],
    ) -> SessionCipher {
        let shared = self.x25519_secret.diffie_hellman(peer_public);
        let mut hasher = blake3::Hasher::new_derive_key("XuanSiDesk v1 E2EE Session Key");
        hasher.update(shared.as_bytes());
        hasher.update(session_salt);
        let key_bytes = hasher.finalize();
        SessionCipher::new(*key_bytes.as_bytes())
    }
}

/// Derives a deterministic 9-digit human-friendly Device ID (100000000..=999999999) from an Ed25519 public key.
pub fn derive_device_id(pub_key: &VerifyingKey) -> String {
    let hash = blake3::hash(pub_key.as_bytes());
    let mut num_bytes = [0u8; 8];
    num_bytes.copy_from_slice(&hash.as_bytes()[..8]);
    let raw = u64::from_be_bytes(num_bytes);
    let nine_digits = 100_000_000 + (raw % 900_000_000);
    format!("{nine_digits:09}")
}

/// Authenticated E2EE packet cipher using ChaCha20-Poly1305 with monotonic nonce anti-replay protection.
pub struct SessionCipher {
    cipher: ChaCha20Poly1305,
    tx_counter: u64,
    highest_rx_counter: Option<u64>,
}

impl SessionCipher {
    pub fn new(key_bytes: [u8; 32]) -> Self {
        let key = Key::from_slice(&key_bytes);
        Self {
            cipher: ChaCha20Poly1305::new(key),
            tx_counter: 0,
            highest_rx_counter: None,
        }
    }

    pub fn encrypt(&mut self, plaintext: &[u8]) -> Result<(u64, Vec<u8>), CryptoError> {
        let seq = self.tx_counter;
        self.tx_counter = self.tx_counter.wrapping_add(1);
        let nonce = build_nonce(seq);
        let ciphertext = self
            .cipher
            .encrypt(&nonce, plaintext)
            .map_err(|_| CryptoError::EncryptFailed)?;
        Ok((seq, ciphertext))
    }

    pub fn decrypt(&mut self, seq: u64, ciphertext: &[u8]) -> Result<Vec<u8>, CryptoError> {
        if let Some(highest) = self.highest_rx_counter {
            if seq <= highest {
                return Err(CryptoError::ReplayDetected(seq));
            }
        }
        let nonce = build_nonce(seq);
        let plaintext = self
            .cipher
            .decrypt(&nonce, ciphertext)
            .map_err(|_| CryptoError::DecryptFailed)?;
        self.highest_rx_counter = Some(seq);
        Ok(plaintext)
    }
}

fn build_nonce(seq: u64) -> Nonce {
    let mut bytes = [0u8; 12];
    bytes[4..12].copy_from_slice(&seq.to_be_bytes());
    *Nonce::from_slice(&bytes)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn device_id_is_nine_digits() {
        let id = DeviceIdentity::generate();
        assert_eq!(id.device_id().len(), 9);
        assert!(id.device_id().chars().all(|c| c.is_ascii_digit()));
    }

    #[test]
    fn e2ee_handshake_and_anti_replay() {
        let controller = DeviceIdentity::generate();
        let host = DeviceIdentity::generate();
        let salt = b"session-4k144-test";

        let mut c_cipher = controller.derive_session_cipher(&host.x25519_public_key(), salt);
        let mut h_cipher = host.derive_session_cipher(&controller.x25519_public_key(), salt);

        let payload = b"XuanSiDesk virtual display handshake";
        let (seq, ct) = c_cipher.encrypt(payload).unwrap();
        assert_ne!(ct, payload);

        let pt = h_cipher.decrypt(seq, &ct).unwrap();
        assert_eq!(pt, payload);

        // Replaying the same sequence number must fail
        let replay = h_cipher.decrypt(seq, &ct);
        assert!(matches!(replay, Err(CryptoError::ReplayDetected(0))));
    }
}
