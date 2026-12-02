//! Experimental C interface for checking Apple playback of the web remuxer's video output.

use crate::codecs::{codec_of, Codec};
use crate::matroska::VIDEO;
use crate::remuxer::{Core, KIND_VIDEO};

const INPUT_CHUNK: usize = 256 * 1024;
const PREVIEW_SECONDS: f64 = 10.0;

#[repr(C)]
pub struct Preview {
    data: *const u8,
    len: usize,
}

#[repr(i32)]
enum Error {
    InvalidArgument = 1,
    InvalidHeader = 2,
    UnsupportedVideo = 3,
    NeedsMoreData = 4,
}

fn video_preview(input: &[u8], source_len: u64) -> Result<Vec<u8>, Error> {
    let mut core = Core::new(Some(source_len));
    while let Some((offset, len)) = core.header_need() {
        let end = offset.saturating_add(len).min(input.len() as u64);
        if offset >= end {
            return Err(Error::NeedsMoreData);
        }
        core.reader
            .feed(offset, &input[offset as usize..end as usize]);
    }
    if !core.reader.is_ready() {
        return Err(Error::InvalidHeader);
    }

    let track = core
        .reader
        .header
        .tracks
        .iter()
        .find(|track| track.kind == VIDEO && codec_of(track).0 != Codec::Unsupported)
        .ok_or(Error::UnsupportedVideo)?
        .number;
    core.select(track, 0);
    let first = core
        .reader
        .header
        .first_cluster
        .ok_or(Error::InvalidHeader)?;
    if first >= input.len() as u64 {
        return Err(Error::NeedsMoreData);
    }

    let mut output = Vec::new();
    let mut append_fragments = |core: &mut Core| -> Result<bool, Error> {
        while let Some(fragment) = core.next_fragment() {
            if fragment.kind != KIND_VIDEO {
                continue;
            }
            if output.is_empty() {
                if !fragment.key {
                    continue;
                }
                output = core.init_segment(track).ok_or(Error::UnsupportedVideo)?.0;
            }
            output.extend(fragment.data);
            if fragment.end >= PREVIEW_SECONDS {
                return Ok(true);
            }
        }
        Ok(false)
    };

    let mut reached_target = false;
    for chunk in input[first as usize..].chunks(INPUT_CHUNK) {
        core.push(chunk);
        if append_fragments(&mut core)? {
            reached_target = true;
            break;
        }
    }
    if !reached_target && source_len == input.len() as u64 {
        core.finish();
        append_fragments(&mut core)?;
    }
    if output.is_empty() {
        return Err(Error::NeedsMoreData);
    }
    Ok(output)
}

/// # Safety
/// `input` must point to `len` initialized bytes. `output` must be writable and must not
/// overlap the input or hold a live preview. The caller owns the result on success.
#[no_mangle]
pub unsafe extern "C" fn marquee_remux_preview(
    input: *const u8,
    len: usize,
    source_len: u64,
    output: *mut Preview,
) -> i32 {
    if output.is_null() {
        return Error::InvalidArgument as i32;
    }
    unsafe {
        output.write(Preview {
            data: std::ptr::null(),
            len: 0,
        })
    };
    if input.is_null() || len == 0 || len > isize::MAX as usize || source_len < len as u64 {
        return Error::InvalidArgument as i32;
    }
    let input = unsafe { std::slice::from_raw_parts(input, len) };
    match video_preview(input, source_len) {
        Ok(bytes) => {
            let bytes = bytes.into_boxed_slice();
            let len = bytes.len();
            let data = Box::into_raw(bytes) as *const u8;
            unsafe { output.write(Preview { data, len }) };
            0
        }
        Err(error) => error as i32,
    }
}

/// # Safety
/// `preview` must be null, zero-initialized, or hold an unmodified result from
/// `marquee_remux_preview`. Only the owner may free it.
#[no_mangle]
pub unsafe extern "C" fn marquee_remux_preview_free(preview: *mut Preview) {
    let Some(preview) = (unsafe { preview.as_mut() }) else {
        return;
    };
    if !preview.data.is_null() {
        let data = std::ptr::slice_from_raw_parts_mut(preview.data.cast_mut(), preview.len);
        unsafe { drop(Box::from_raw(data)) };
    }
    preview.data = std::ptr::null();
    preview.len = 0;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn produces_a_video_preview_and_clears_the_owned_buffer() {
        let sample = include_bytes!("../../../public/samples/flow-sample.mkv");
        let mut output = Preview {
            data: std::ptr::null(),
            len: 0,
        };
        unsafe {
            assert_eq!(
                marquee_remux_preview(
                    sample.as_ptr(),
                    sample.len(),
                    sample.len() as u64,
                    &mut output
                ),
                0
            );
            let payload = std::slice::from_raw_parts(output.data, output.len);
            assert_eq!(&payload[4..8], b"ftyp");
            assert!(payload.windows(4).any(|value| value == b"moof"));
            marquee_remux_preview_free(&mut output);
            assert!(output.data.is_null());
            assert_eq!(output.len, 0);
            marquee_remux_preview_free(&mut output);
        }
    }

    #[test]
    fn a_short_prefix_needs_more_data() {
        let sample = include_bytes!("../../../public/samples/flow-sample.mkv");
        let mut core = Core::new(Some(sample.len() as u64));
        core.reader.feed(0, sample);
        assert!(core.header_need().is_none());
        let first_cluster = core.position() as usize;
        assert!(matches!(
            video_preview(&sample[..first_cluster + 16], sample.len() as u64),
            Err(Error::NeedsMoreData)
        ));
    }
}
