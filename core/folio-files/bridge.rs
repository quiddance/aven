//! C adapter to the pinned Aven Canvas export crate. One owner, serialized
//! access. Input ranges are borrowed for a call, output until mutation/drop.
use canvas_render_native::export::{self, Asset, Error, Format, Pixels};
use std::{
    collections::BTreeMap,
    panic::{AssertUnwindSafe, catch_unwind},
    slice, str,
};

#[repr(C)]
#[derive(Clone, Copy)]
struct Bytes {
    ptr: *const u8,
    count: usize,
}

impl Bytes {
    fn view(data: &[u8]) -> Self {
        Self {
            ptr: data.as_ptr(),
            count: data.len(),
        }
    }

    unsafe fn read(&self) -> Result<&[u8], Error> {
        if self.count == 0 {
            return Ok(&[]);
        }
        if self.ptr.is_null() || self.count > export::MAX_FILE {
            return Err(Error::TooLarge);
        }
        Ok(unsafe { slice::from_raw_parts(self.ptr, self.count) })
    }

    unsafe fn text(&self) -> Result<String, Error> {
        str::from_utf8(unsafe { self.read()? })
            .map(str::to_owned)
            .map_err(|_| Error::InvalidAsset)
    }
}

#[repr(C)]
struct Part {
    name: Bytes,
    url: Bytes,
    summary: Bytes,
    data: Bytes,
}

#[derive(Default)]
struct Transfer {
    title: String,
    bytes: Vec<u8>,
    imported: Vec<(String, Asset)>,
    originals: BTreeMap<String, Asset>,
    posters: BTreeMap<u32, Pixels>,
    used: usize,
    missing: usize,
}

fn status(action: impl FnOnce() -> Result<(), Error>) -> u32 {
    match catch_unwind(AssertUnwindSafe(action)) {
        Ok(Ok(())) => 0,
        Ok(Err(Error::TooLarge)) => 2,
        Ok(Err(Error::UnsupportedVersion)) => 3,
        Ok(Err(Error::EmptyBoard)) => 4,
        Ok(Err(Error::Graphics(_) | Error::Encoding)) => 5,
        _ => 1,
    }
}

#[unsafe(no_mangle)]
extern "C" fn aven_file_new() -> *mut Transfer {
    Box::into_raw(Box::default())
}

#[unsafe(no_mangle)]
unsafe extern "C" fn aven_file_free(file: *mut Transfer) {
    if !file.is_null() {
        drop(unsafe { Box::from_raw(file) });
    }
}

#[unsafe(no_mangle)]
unsafe extern "C" fn aven_file_unpack(file: &mut Transfer, input: Bytes) -> u32 {
    status(|| {
        let package = export::unpack(unsafe { input.read()? })?;
        file.title = package.title;
        file.bytes = package.page;
        for (name, item) in package.assets {
            if let Some(asset) = item {
                file.imported.push((name, asset));
            } else {
                file.missing += 1;
            }
        }
        Ok(())
    })
}

#[unsafe(no_mangle)]
extern "C" fn aven_file_missing(file: &Transfer) -> usize {
    file.missing
}

#[unsafe(no_mangle)]
extern "C" fn aven_file_read(file: &Transfer, index: usize, output: &mut Part) -> bool {
    let (name, url, summary, data): (&str, &str, &str, &[u8]) = if index == 0 {
        (&file.title, "", "", &file.bytes)
    } else {
        match file.imported.get(index - 1) {
            Some((name, Asset::Original(bytes))) => (name, "", "", bytes),
            Some((
                name,
                Asset::Link {
                    url,
                    summary,
                    preview,
                },
            )) => (name, url, summary, preview),
            None => return false,
        }
    };
    *output = Part {
        name: Bytes::view(name.as_bytes()),
        url: Bytes::view(url.as_bytes()),
        summary: Bytes::view(summary.as_bytes()),
        data: Bytes::view(data),
    };
    true
}

#[unsafe(no_mangle)]
unsafe extern "C" fn aven_file_add(
    file: &mut Transfer,
    part: Part,
    id: u32,
    width: u32,
    height: u32,
) -> u32 {
    status(|| {
        let data = unsafe { part.data.read()? };
        let limit = if width == 0 {
            export::MAX_FILE
        } else {
            128 * 1024 * 1024
        };
        file.used = [
            part.name.count,
            part.url.count,
            part.summary.count,
            data.len(),
        ]
        .into_iter()
        .try_fold(file.used, usize::checked_add)
        .filter(|&n| n <= limit)
        .ok_or(Error::TooLarge)?;
        if width != 0 {
            file.posters.insert(
                id,
                Pixels {
                    width,
                    height,
                    rgba: data.to_vec(),
                },
            );
        } else {
            let name = unsafe { part.name.text()? };
            let item = if part.url.count == 0 {
                Asset::Original(data.to_vec())
            } else {
                Asset::Link {
                    url: unsafe { part.url.text()? },
                    summary: unsafe { part.summary.text()? },
                    preview: data.to_vec(),
                }
            };
            file.originals.insert(name, item);
        }
        Ok(())
    })
}

#[unsafe(no_mangle)]
unsafe extern "C" fn aven_file_export(
    file: &mut Transfer,
    format: u32,
    title: Bytes,
    drawing: Bytes,
) -> u32 {
    status(|| {
        let page = unsafe { drawing.read()? };
        let result = match format {
            0 => export::pack(&unsafe { title.text()? }, page, |key, _| {
                Ok(file.originals.remove(key))
            }),
            1 | 2 => export::render(
                page,
                if format == 1 {
                    Format::Png
                } else {
                    Format::Pdf
                },
                |id, _, _| Ok(file.posters.remove(&id)),
            ),
            _ => return Err(Error::InvalidPackage),
        }?;
        file.bytes = result.bytes;
        file.missing = result.missing.len();
        Ok(())
    })
}
