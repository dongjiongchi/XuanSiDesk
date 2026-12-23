use bytes::BytesMut;
use std::collections::BTreeMap;
use xuansi_proto::{MediaDatagramHeader, MEDIA_HEADER_LEN};

/// Safe UDP/QUIC payload size avoiding IPv4/IPv6 fragmentation across WAN links.
pub const MAX_MEDIA_CHUNK_PAYLOAD: usize = 1200;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ReassembledFrame {
    pub frame_id: u32,
    pub codec: u8,
    pub is_keyframe: bool,
    pub timestamp_us: u64,
    pub payload: Vec<u8>,
}

/// Fragments encoded video frames (e.g., 4K@144Hz HEVC/AV1) into MTU-safe datagrams
/// and optionally appends an XOR FEC parity shard for instant single-packet loss recovery.
pub struct MediaFragmenter {
    next_frame_id: u32,
}

impl Default for MediaFragmenter {
    fn default() -> Self {
        Self::new()
    }
}

impl MediaFragmenter {
    pub fn new() -> Self {
        Self { next_frame_id: 1 }
    }

    pub fn fragment_frame(
        &mut self,
        codec: u8,
        is_keyframe: bool,
        timestamp_us: u64,
        payload: &[u8],
        enable_fec: bool,
    ) -> Vec<Vec<u8>> {
        let frame_id = self.next_frame_id;
        self.next_frame_id = self.next_frame_id.wrapping_add(1);

        let chunks: Vec<&[u8]> = if payload.is_empty() {
            vec![&[]]
        } else {
            payload.chunks(MAX_MEDIA_CHUNK_PAYLOAD).collect()
        };
        let total_chunks = chunks.len() as u16;
        let base_flags = if is_keyframe {
            MediaDatagramHeader::FLAG_KEYFRAME
        } else {
            0
        };

        let mut packets = Vec::with_capacity(chunks.len() + usize::from(enable_fec));
        let mut parity = vec![0u8; MAX_MEDIA_CHUNK_PAYLOAD];
        let mut parity_len_xor: u16 = 0;

        for (idx, chunk) in chunks.iter().enumerate() {
            let header = MediaDatagramHeader {
                version: MediaDatagramHeader::VERSION,
                flags: base_flags,
                codec,
                reserved: 0,
                frame_id,
                chunk_index: idx as u16,
                total_chunks,
                payload_len: chunk.len() as u16,
                fec_group_id: 1,
                timestamp_us,
            };

            let mut buf = BytesMut::with_capacity(MEDIA_HEADER_LEN + chunk.len());
            header.encode(&mut buf);
            buf.extend_from_slice(chunk);
            packets.push(buf.to_vec());

            if enable_fec {
                parity_len_xor ^= chunk.len() as u16;
                for (p, &b) in parity.iter_mut().zip(chunk.iter()) {
                    *p ^= b;
                }
            }
        }

        // Emit a single XOR FEC parity shard when enabled and frame has >= 2 chunks.
        if enable_fec && total_chunks >= 2 {
            let parity_header = MediaDatagramHeader {
                version: MediaDatagramHeader::VERSION,
                flags: base_flags | MediaDatagramHeader::FLAG_FEC_PARITY,
                codec,
                reserved: 0,
                frame_id,
                chunk_index: total_chunks,
                total_chunks,
                payload_len: parity_len_xor,
                fec_group_id: 1,
                timestamp_us,
            };
            let mut buf = BytesMut::with_capacity(MEDIA_HEADER_LEN + MAX_MEDIA_CHUNK_PAYLOAD);
            parity_header.encode(&mut buf);
            buf.extend_from_slice(&parity);
            packets.push(buf.to_vec());
        }

        packets
    }
}

struct PendingFrame {
    codec: u8,
    is_keyframe: bool,
    timestamp_us: u64,
    total_chunks: u16,
    received_chunks: Vec<Option<Vec<u8>>>,
    received_count: usize,
    parity_shard: Option<(u16, Vec<u8>)>, // (parity_len_xor, parity_bytes)
}

/// Reassembles out-of-order media datagrams with single-shard XOR FEC recovery
/// and bounded window eviction (never blocks newer frames on old packet loss).
pub struct MediaReassembler {
    pending: BTreeMap<u32, PendingFrame>,
    max_pending_frames: usize,
}

impl Default for MediaReassembler {
    fn default() -> Self {
        Self::new()
    }
}

impl MediaReassembler {
    pub fn new() -> Self {
        Self {
            pending: BTreeMap::new(),
            max_pending_frames: 6,
        }
    }

    pub fn push_datagram(&mut self, datagram: &[u8]) -> Option<ReassembledFrame> {
        let header = MediaDatagramHeader::decode(datagram).ok()?;
        if header.total_chunks == 0 {
            return None;
        }
        let body = &datagram[MEDIA_HEADER_LEN..];
        let is_parity = (header.flags & MediaDatagramHeader::FLAG_FEC_PARITY) != 0;

        let entry = self
            .pending
            .entry(header.frame_id)
            .or_insert_with(|| PendingFrame {
                codec: header.codec,
                is_keyframe: (header.flags & MediaDatagramHeader::FLAG_KEYFRAME) != 0,
                timestamp_us: header.timestamp_us,
                total_chunks: header.total_chunks,
                received_chunks: vec![None; header.total_chunks as usize],
                received_count: 0,
                parity_shard: None,
            });

        if is_parity {
            entry.parity_shard = Some((header.payload_len, body.to_vec()));
        } else {
            let idx = header.chunk_index as usize;
            if idx < entry.received_chunks.len() && entry.received_chunks[idx].is_none() {
                let take_len = (header.payload_len as usize).min(body.len());
                entry.received_chunks[idx] = Some(body[..take_len].to_vec());
                entry.received_count += 1;
            }
        }

        let total = entry.total_chunks as usize;
        let can_complete = entry.received_count == total;
        let can_fec_recover = entry.received_count + 1 == total && entry.parity_shard.is_some();

        let result = if can_complete || can_fec_recover {
            let mut frame = self.pending.remove(&header.frame_id)?;
            if can_fec_recover {
                if let Some((parity_len_xor, parity_bytes)) = frame.parity_shard.take() {
                    if let Some(missing_idx) =
                        frame.received_chunks.iter().position(|c| c.is_none())
                    {
                        let mut recovered_len = parity_len_xor;
                        let mut recovered = parity_bytes;
                        recovered.resize(MAX_MEDIA_CHUNK_PAYLOAD, 0);
                        for chunk in frame.received_chunks.iter().flatten() {
                            recovered_len ^= chunk.len() as u16;
                            for (r, &b) in recovered.iter_mut().zip(chunk.iter()) {
                                *r ^= b;
                            }
                        }
                        let final_len = (recovered_len as usize).min(recovered.len());
                        recovered.truncate(final_len);
                        frame.received_chunks[missing_idx] = Some(recovered);
                    }
                }
            }

            let mut full_payload = Vec::with_capacity(total * MAX_MEDIA_CHUNK_PAYLOAD);
            for chunk in frame.received_chunks.into_iter().flatten() {
                full_payload.extend_from_slice(&chunk);
            }
            Some(ReassembledFrame {
                frame_id: header.frame_id,
                codec: frame.codec,
                is_keyframe: frame.is_keyframe,
                timestamp_us: frame.timestamp_us,
                payload: full_payload,
            })
        } else {
            None
        };

        // Drop oldest incomplete frames if buffer exceeds low-latency window
        while self.pending.len() > self.max_pending_frames {
            if let Some(&oldest_key) = self.pending.keys().next() {
                self.pending.remove(&oldest_key);
            }
        }

        result
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fragments_and_recovers_4k_keyframe_with_fec_on_packet_loss() {
        let mut frag = MediaFragmenter::new();
        let mut reasm = MediaReassembler::new();

        // Simulate a 64 KB 4K HEVC keyframe
        let original: Vec<u8> = (0..65_536).map(|i| (i % 251) as u8).collect();
        let packets = frag.fragment_frame(2, true, 999_001, &original, true);
        assert!(packets.len() > 50);

        // Drop chunk #17 and deliver remaining packets out of order (including FEC parity)
        let mut delivered: Vec<Vec<u8>> = packets
            .into_iter()
            .enumerate()
            .filter(|(idx, _)| *idx != 17)
            .map(|(_, p)| p)
            .collect();
        delivered.reverse();

        let mut recovered = None;
        for pkt in delivered {
            if let Some(frame) = reasm.push_datagram(&pkt) {
                recovered = Some(frame);
                break;
            }
        }

        let frame = recovered.expect("FEC should recover single dropped shard");
        assert!(frame.is_keyframe);
        assert_eq!(frame.codec, 2);
        assert_eq!(frame.timestamp_us, 999_001);
        assert_eq!(frame.payload, original);
    }
}
