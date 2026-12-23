use std::time::Instant;
use xuansi_crypto::{CryptoError, DeviceIdentity};
use xuansi_net::media::{MediaFragmenter, MediaReassembler};

/// Benchmarks 144 simulated 4K HEVC frames (~64 KiB each) through full
/// MTU fragmentation + XOR FEC + ChaCha20-Poly1305 E2EE encrypt/decrypt + reassembly.
#[test]
fn benchmark_4k_144hz_e2ee_and_fec_pipeline_budget() {
    let controller = DeviceIdentity::generate();
    let host = DeviceIdentity::generate();
    let salt = b"xuansi-4k144-bench-v0.1";

    let mut tx_cipher = host.derive_session_cipher(&controller.x25519_public_key(), salt);
    let mut rx_cipher = controller.derive_session_cipher(&host.x25519_public_key(), salt);

    let mut fragmenter = MediaFragmenter::new();
    let mut reassembler = MediaReassembler::new();

    let frame_count = 144u64;
    let frame_bytes = 64 * 1024; // 64 KiB per frame (~73.7 Mbps @ 144fps)
    let sample_frame: Vec<u8> = (0..frame_bytes).map(|i| (i % 251) as u8).collect();

    let start = Instant::now();
    for i in 0..frame_count {
        let shards = fragmenter.fragment_frame(2, i == 0, i * 6_944, &sample_frame, true);
        let mut recovered = None;

        // Drop 1 packet every 10th frame to exercise live XOR FEC recovery under load
        let drop_idx = if i % 10 == 0 { Some(5usize) } else { None };
        for (idx, shard) in shards.iter().enumerate() {
            if drop_idx == Some(idx) {
                continue;
            }
            let (seq, ct) = tx_cipher.encrypt(shard).unwrap();
            let pt = rx_cipher.decrypt(seq, &ct).unwrap();
            if let Some(frame) = reassembler.push_datagram(&pt) {
                recovered = Some(frame);
                break;
            }
        }
        let frame = recovered.expect("every frame must reassemble (with FEC on loss)");
        assert_eq!(frame.payload.len(), frame_bytes);
    }
    let elapsed = start.elapsed();
    let avg_ms_per_frame = (elapsed.as_secs_f64() * 1000.0) / (frame_count as f64);
    let total_mb = (frame_count as f64 * frame_bytes as f64) / (1024.0 * 1024.0);
    let throughput_mb_s = total_mb / elapsed.as_secs_f64();

    println!(
        "[QA BENCHMARK] 144 frames x 64 KiB (E2EE + MTU + FEC): total={:.2}ms, avg={:.3}ms/frame (144Hz budget=6.944ms), throughput={:.1} MB/s",
        elapsed.as_secs_f64() * 1000.0,
        avg_ms_per_frame,
        throughput_mb_s
    );

    // Release builds must stay comfortably below the 144Hz frame budget (6.944ms);
    // unoptimized debug builds use a relaxed sanity bound.
    let budget_ms = if cfg!(debug_assertions) { 50.0 } else { 6.944 };
    assert!(
        avg_ms_per_frame < budget_ms,
        "average E2EE+FEC frame processing {avg_ms_per_frame:.3}ms exceeded budget ({budget_ms}ms)"
    );
}

/// Security Audit: verifies zero-trust ciphertext opacity, 1-bit tamper rejection,
/// anti-replay enforcement, and third-party MITM key isolation.
#[test]
fn security_audit_e2ee_tamper_replay_and_mitm_isolation() {
    let controller = DeviceIdentity::generate();
    let host = DeviceIdentity::generate();
    let mitm_relay = DeviceIdentity::generate();
    let salt = b"xuansi-security-audit-v0.1";

    let mut host_tx = host.derive_session_cipher(&controller.x25519_public_key(), salt);
    let mut ctrl_rx = controller.derive_session_cipher(&host.x25519_public_key(), salt);
    let mut mitm_rx = mitm_relay.derive_session_cipher(&host.x25519_public_key(), salt);

    let secret = b"TOP_SECRET_CLIPBOARD_PASSWORD_2026";
    let (seq, ct) = host_tx.encrypt(secret).unwrap();

    // 1. Plaintext must never appear in ciphertext visible to Relay server
    assert!(!ct.windows(secret.len()).any(|w| w == secret));

    // 2. Third-party MITM / Relay cannot decrypt
    assert!(matches!(
        mitm_rx.decrypt(seq, &ct),
        Err(CryptoError::DecryptFailed)
    ));

    // 3. Flipping 1 bit in ciphertext must fail AEAD authentication
    let mut tampered = ct.clone();
    tampered[0] ^= 0x01;
    assert!(matches!(
        ctrl_rx.decrypt(seq, &tampered),
        Err(CryptoError::DecryptFailed)
    ));

    // 4. Legitimate controller decrypts cleanly
    let decrypted = ctrl_rx.decrypt(seq, &ct).unwrap();
    assert_eq!(decrypted, secret);

    // 5. Replaying the same sequence number must be rejected
    assert!(matches!(
        ctrl_rx.decrypt(seq, &ct),
        Err(CryptoError::ReplayDetected(0))
    ));
}
