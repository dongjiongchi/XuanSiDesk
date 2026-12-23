use sha2::{Digest, Sha256};
use std::fs::{File, OpenOptions};
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use thiserror::Error;

pub const DEFAULT_FILE_CHUNK_SIZE: usize = 256 * 1024; // 256 KiB

#[derive(Debug, Error)]
pub enum FileTransferError {
    #[error("io error: {0}")]
    Io(#[from] std::io::Error),
    #[error("offset mismatch: expected {expected}, got {got}")]
    OffsetMismatch { expected: u64, got: u64 },
    #[error("sha256 integrity verification failed")]
    ChecksumMismatch,
}

/// Computes SHA-256 digest of a file on disk in streaming 256 KiB chunks.
pub fn compute_file_sha256(path: &Path) -> Result<[u8; 32], FileTransferError> {
    let mut file = File::open(path)?;
    let mut hasher = Sha256::new();
    let mut buf = vec![0u8; DEFAULT_FILE_CHUNK_SIZE];
    loop {
        let n = file.read(&mut buf)?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
    }
    let digest = hasher.finalize();
    let mut out = [0u8; 32];
    out.copy_from_slice(&digest);
    Ok(out)
}

/// Resumable chunked file receiver that writes to a `.part` staging file and atomically
/// promotes to the final path only after full SHA-256 verification succeeds.
pub struct ResumableFileReceiver {
    final_path: PathBuf,
    part_path: PathBuf,
    expected_size: u64,
    expected_sha256: [u8; 32],
    written_bytes: u64,
    file: File,
}

impl ResumableFileReceiver {
    /// Opens or creates a `.part` staging file and returns `(receiver, resume_offset)`.
    pub fn open_or_resume(
        target_path: PathBuf,
        expected_size: u64,
        expected_sha256: [u8; 32],
    ) -> Result<(Self, u64), FileTransferError> {
        let mut part_os = target_path.as_os_str().to_os_string();
        part_os.push(".xuansi.part");
        let part_path = PathBuf::from(part_os);

        let mut file = OpenOptions::new()
            .create(true)
            .read(true)
            .write(true)
            .truncate(false)
            .open(&part_path)?;

        let existing_len = file.metadata()?.len();
        let resume_offset = if existing_len <= expected_size {
            existing_len
        } else {
            file.set_len(0)?;
            0
        };
        file.seek(SeekFrom::Start(resume_offset))?;

        Ok((
            Self {
                final_path: target_path,
                part_path,
                expected_size,
                expected_sha256,
                written_bytes: resume_offset,
                file,
            },
            resume_offset,
        ))
    }

    pub fn write_chunk(&mut self, offset: u64, data: &[u8]) -> Result<u64, FileTransferError> {
        if offset != self.written_bytes {
            return Err(FileTransferError::OffsetMismatch {
                expected: self.written_bytes,
                got: offset,
            });
        }
        self.file.write_all(data)?;
        self.written_bytes += data.len() as u64;
        Ok(self.written_bytes)
    }

    /// Flushes the `.part` file, verifies SHA-256 integrity, and atomically renames to final path.
    pub fn finalize(mut self) -> Result<PathBuf, FileTransferError> {
        self.file.flush()?;
        drop(self.file);

        if self.written_bytes != self.expected_size {
            return Err(FileTransferError::OffsetMismatch {
                expected: self.expected_size,
                got: self.written_bytes,
            });
        }

        let actual_sha = compute_file_sha256(&self.part_path)?;
        if actual_sha != self.expected_sha256 {
            let _ = std::fs::remove_file(&self.part_path);
            return Err(FileTransferError::ChecksumMismatch);
        }

        std::fs::rename(&self.part_path, &self.final_path)?;
        Ok(self.final_path)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn resumable_file_transfer_recovers_after_interruption_and_verifies_sha256() {
        let dir = std::env::temp_dir().join(format!(
            "xuansi_ft_test_{}",
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&dir).unwrap();

        let src_path = dir.join("source.bin");
        let dst_path = dir.join("received.bin");
        let payload: Vec<u8> = (0..600_000).map(|i| (i % 253) as u8).collect();
        std::fs::write(&src_path, &payload).unwrap();
        let expected_sha = compute_file_sha256(&src_path).unwrap();

        // Attempt 1: send first 256 KiB then simulate disconnect
        {
            let (mut rx, offset) = ResumableFileReceiver::open_or_resume(
                dst_path.clone(),
                payload.len() as u64,
                expected_sha,
            )
            .unwrap();
            assert_eq!(offset, 0);
            rx.write_chunk(0, &payload[..262_144]).unwrap();
        }

        // Attempt 2: resume from exact 256 KiB offset and complete
        let (mut rx, resume_offset) = ResumableFileReceiver::open_or_resume(
            dst_path.clone(),
            payload.len() as u64,
            expected_sha,
        )
        .unwrap();
        assert_eq!(resume_offset, 262_144);
        rx.write_chunk(resume_offset, &payload[262_144..]).unwrap();
        let final_path = rx.finalize().unwrap();

        assert_eq!(std::fs::read(&final_path).unwrap(), payload);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn corrupted_transfer_fails_sha256_check() {
        let dir = std::env::temp_dir().join(format!(
            "xuansi_ft_bad_{}",
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let dst_path = dir.join("bad.bin");
        let wrong_sha = [0xAA; 32];

        let (mut rx, _) =
            ResumableFileReceiver::open_or_resume(dst_path.clone(), 16, wrong_sha).unwrap();
        rx.write_chunk(0, b"0123456789abcdef").unwrap();
        let res = rx.finalize();
        assert!(matches!(res, Err(FileTransferError::ChecksumMismatch)));
        let _ = std::fs::remove_dir_all(&dir);
    }
}
