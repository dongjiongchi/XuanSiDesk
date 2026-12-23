pub mod media;
pub mod transport;

use serde::{Deserialize, Serialize};
use std::net::{IpAddr, SocketAddr};
use thiserror::Error;

pub const DEFAULT_DIRECT_PORT: u16 = 21118;

#[derive(Debug, Error, PartialEq, Eq)]
pub enum NetError {
    #[error("empty connection target")]
    EmptyTarget,
    #[error("invalid connection target: {0}")]
    InvalidTarget(String),
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub enum ConnectionTarget {
    /// 9-digit XuanSiDesk Device ID (connects via signaling server + default P2P hole-punching).
    DeviceId(String),
    /// Direct IPv4/IPv6 socket address (bypasses signaling server).
    DirectIp(SocketAddr),
    /// Direct hostname/domain + port.
    DirectHost { host: String, port: u16 },
}

impl ConnectionTarget {
    /// Smartly parses user input from the unified connect box:
    /// - "123 456 789" / "123-456-789" / "123456789" -> DeviceId
    /// - "192.168.1.50" / "192.168.1.50:21118" / "[::1]:21118" -> DirectIp
    /// - "workstation.local:21118" -> DirectHost
    pub fn parse(raw: &str) -> Result<Self, NetError> {
        let trimmed = raw.trim();
        if trimmed.is_empty() {
            return Err(NetError::EmptyTarget);
        }

        let compact_digits: String = trimmed
            .chars()
            .filter(|c| !c.is_whitespace() && *c != '-')
            .collect();
        if compact_digits.len() == 9 && compact_digits.chars().all(|c| c.is_ascii_digit()) {
            return Ok(Self::DeviceId(compact_digits));
        }

        if let Ok(sock) = trimmed.parse::<SocketAddr>() {
            return Ok(Self::DirectIp(sock));
        }

        if let Ok(ip) = trimmed.parse::<IpAddr>() {
            return Ok(Self::DirectIp(SocketAddr::new(ip, DEFAULT_DIRECT_PORT)));
        }

        if let Some((host, port_str)) = trimmed.rsplit_once(':') {
            if let Ok(port) = port_str.parse::<u16>() {
                if !host.is_empty() && !host.contains(' ') {
                    return Ok(Self::DirectHost {
                        host: host.to_string(),
                        port,
                    });
                }
            }
        }

        if trimmed.contains('.') && !trimmed.contains(' ') {
            return Ok(Self::DirectHost {
                host: trimmed.to_string(),
                port: DEFAULT_DIRECT_PORT,
            });
        }

        Err(NetError::InvalidTarget(trimmed.to_string()))
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum TransportPath {
    DirectIp,
    P2pHolePunched,
    EncryptedRelay,
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct NetworkMetrics {
    pub rtt_ms: f32,
    pub packet_loss_ratio: f32, // 0.0..=1.0
    pub estimated_bandwidth_kbps: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct StreamAdaptation {
    pub target_bitrate_kbps: u32,
    pub fec_redundancy_percent: u8, // 0..=30
}

/// Computes optimal bitrate & Reed-Solomon FEC overhead for current network conditions.
pub fn compute_stream_adaptation(
    metrics: NetworkMetrics,
    max_bitrate_kbps: u32,
) -> StreamAdaptation {
    let fec_redundancy_percent = if metrics.packet_loss_ratio <= 0.002 {
        0
    } else if metrics.packet_loss_ratio <= 0.02 {
        10
    } else if metrics.packet_loss_ratio <= 0.05 {
        20
    } else {
        30
    };

    // Reserve headroom for FEC + control/audio channel so video never induces bufferbloat.
    let usable_ratio = 0.85 * (1.0 - (fec_redundancy_percent as f32 / 100.0));
    let target = ((metrics.estimated_bandwidth_kbps as f32) * usable_ratio) as u32;
    let target_bitrate_kbps = target.clamp(1_000, max_bitrate_kbps.max(1_000));

    StreamAdaptation {
        target_bitrate_kbps,
        fec_redundancy_percent,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_unified_connection_targets() {
        assert_eq!(
            ConnectionTarget::parse("123 456 789").unwrap(),
            ConnectionTarget::DeviceId("123456789".into())
        );
        assert_eq!(
            ConnectionTarget::parse("192.168.1.50").unwrap(),
            ConnectionTarget::DirectIp("192.168.1.50:21118".parse().unwrap())
        );
        assert_eq!(
            ConnectionTarget::parse("10.0.0.8:22000").unwrap(),
            ConnectionTarget::DirectIp("10.0.0.8:22000".parse().unwrap())
        );
        assert_eq!(
            ConnectionTarget::parse("mac-studio.local").unwrap(),
            ConnectionTarget::DirectHost {
                host: "mac-studio.local".into(),
                port: DEFAULT_DIRECT_PORT
            }
        );
    }

    #[test]
    fn adaptation_increases_fec_under_packet_loss() {
        let clean = compute_stream_adaptation(
            NetworkMetrics {
                rtt_ms: 4.0,
                packet_loss_ratio: 0.0,
                estimated_bandwidth_kbps: 120_000,
            },
            100_000,
        );
        assert_eq!(clean.fec_redundancy_percent, 0);
        assert_eq!(clean.target_bitrate_kbps, 100_000);

        let lossy = compute_stream_adaptation(
            NetworkMetrics {
                rtt_ms: 45.0,
                packet_loss_ratio: 0.04,
                estimated_bandwidth_kbps: 40_000,
            },
            100_000,
        );
        assert_eq!(lossy.fec_redundancy_percent, 20);
        assert!(lossy.target_bitrate_kbps < 30_000);
    }
}
