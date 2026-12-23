pub mod signaling {
    include!(concat!(env!("OUT_DIR"), "/xuansi.signaling.v1.rs"));
}

pub mod display {
    include!(concat!(env!("OUT_DIR"), "/xuansi.display.v1.rs"));
}

pub mod control {
    include!(concat!(env!("OUT_DIR"), "/xuansi.control.v1.rs"));
}

pub mod file {
    include!(concat!(env!("OUT_DIR"), "/xuansi.file.v1.rs"));
}

use bytes::{Buf, BufMut, BytesMut};
use thiserror::Error;

/// Fixed 24-byte header for zero-copy low-latency QUIC media datagrams (4K@144Hz video / Opus audio).
pub const MEDIA_HEADER_LEN: usize = 24;

#[derive(Debug, Error, PartialEq, Eq)]
pub enum FrameError {
    #[error("datagram too short: expected at least {MEDIA_HEADER_LEN} bytes, got {0}")]
    TooShort(usize),
    #[error("unsupported media version: {0}")]
    UnsupportedVersion(u8),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct MediaDatagramHeader {
    pub version: u8,
    pub flags: u8, // bit0: keyframe, bit1: fec_parity, bit2: audio
    pub codec: u8, // 1=H264, 2=HEVC, 3=AV1, 16=Opus
    pub reserved: u8,
    pub frame_id: u32,
    pub chunk_index: u16,
    pub total_chunks: u16,
    pub payload_len: u16,
    pub fec_group_id: u16,
    pub timestamp_us: u64,
}

impl MediaDatagramHeader {
    pub const VERSION: u8 = 1;
    pub const FLAG_KEYFRAME: u8 = 0b0000_0001;
    pub const FLAG_FEC_PARITY: u8 = 0b0000_0010;
    pub const FLAG_AUDIO: u8 = 0b0000_0100;

    pub fn encode(&self, dst: &mut BytesMut) {
        dst.reserve(MEDIA_HEADER_LEN);
        dst.put_u8(self.version);
        dst.put_u8(self.flags);
        dst.put_u8(self.codec);
        dst.put_u8(self.reserved);
        dst.put_u32(self.frame_id);
        dst.put_u16(self.chunk_index);
        dst.put_u16(self.total_chunks);
        dst.put_u16(self.payload_len);
        dst.put_u16(self.fec_group_id);
        dst.put_u64(self.timestamp_us);
    }

    pub fn decode(mut src: &[u8]) -> Result<Self, FrameError> {
        if src.len() < MEDIA_HEADER_LEN {
            return Err(FrameError::TooShort(src.len()));
        }
        let version = src.get_u8();
        if version != Self::VERSION {
            return Err(FrameError::UnsupportedVersion(version));
        }
        Ok(Self {
            version,
            flags: src.get_u8(),
            codec: src.get_u8(),
            reserved: src.get_u8(),
            frame_id: src.get_u32(),
            chunk_index: src.get_u16(),
            total_chunks: src.get_u16(),
            payload_len: src.get_u16(),
            fec_group_id: src.get_u16(),
            timestamp_us: src.get_u64(),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn media_header_roundtrip() {
        let header = MediaDatagramHeader {
            version: MediaDatagramHeader::VERSION,
            flags: MediaDatagramHeader::FLAG_KEYFRAME,
            codec: 2,
            reserved: 0,
            frame_id: 144_000,
            chunk_index: 3,
            total_chunks: 12,
            payload_len: 1200,
            fec_group_id: 9,
            timestamp_us: 1_700_000_123_456,
        };
        let mut buf = BytesMut::new();
        header.encode(&mut buf);
        assert_eq!(buf.len(), MEDIA_HEADER_LEN);
        let decoded = MediaDatagramHeader::decode(&buf).unwrap();
        assert_eq!(decoded, header);
    }
}
