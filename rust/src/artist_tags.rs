//! Narrow JSON ABI for the file transaction worker. Kept outside the generated
//! playback bridge: every call runs off the UI thread, owns its buffers, and
//! either replaces one validated file or leaves that file untouched.
use anyhow::{bail, ensure, Context, Result};
use lofty::{
    config::WriteOptions,
    prelude::*,
    tag::{ItemValue, TagItem},
};
use regex::Regex;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{
    collections::HashMap,
    ffi::{c_char, CStr, CString},
    fs::{self, File, OpenOptions},
    io::{Read, Seek, SeekFrom, Write},
    path::{Path, PathBuf},
};

#[no_mangle]
pub unsafe extern "C" fn coriander_artist_tags(request: *const c_char) -> *mut c_char {
    let result = std::panic::catch_unwind(|| -> Result<Value> {
        ensure!(!request.is_null(), "empty request");
        let value: Value = serde_json::from_str(CStr::from_ptr(request).to_str()?)?;
        match text(&value, "operation")? {
            "write" => write_tags(&value),
            "restore" => restore_tags(Path::new(text(&value, "receipt")?)),
            _ => bail!("unknown operation"),
        }
    });
    let response = match result {
        Ok(Ok(value)) => json!({"ok": true, "result": value}),
        Ok(Err(error)) => json!({"ok": false, "error": format!("{error:#}")}),
        Err(_) => json!({"ok": false, "error": "标签处理已中止；请检查备份记录"}),
    };
    CString::new(response.to_string()).unwrap().into_raw()
}

#[no_mangle]
pub unsafe extern "C" fn coriander_artist_tags_free(value: *mut c_char) {
    if !value.is_null() {
        drop(CString::from_raw(value));
    }
}

fn text<'a>(value: &'a Value, key: &str) -> Result<&'a str> {
    value[key]
        .as_str()
        .with_context(|| format!("invalid {key}"))
}

fn open_exclusively(path: &Path) -> Result<File> {
    ensure!(
        !fs::symlink_metadata(path)?.file_type().is_symlink(),
        "不写入符号链接"
    );
    ensure!(!fs::metadata(path)?.permissions().readonly(), "文件为只读");
    let mut options = OpenOptions::new();
    options.read(true).write(true);
    #[cfg(windows)]
    {
        use std::os::windows::fs::OpenOptionsExt;
        // Deny other readers/writers while allowing our atomic replacement.
        // An already-open decoder therefore causes a safe failure, not a stop.
        options.share_mode(4); // FILE_SHARE_DELETE
    }
    options.open(path).context("文件被占用或没有写入权限")
}

fn hash(file: &mut File) -> Result<String> {
    file.rewind()?;
    let mut digest = Sha256::new();
    let mut bytes = [0; 65536];
    loop {
        let count = file.read(&mut bytes)?;
        if count == 0 {
            break;
        }
        digest.update(&bytes[..count]);
    }
    Ok(format!("{:x}", digest.finalize()))
}

fn copy_new(source: &mut File, path: &Path) -> Result<()> {
    source.rewind()?;
    let mut output = OpenOptions::new().write(true).create_new(true).open(path)?;
    std::io::copy(source, &mut output)?;
    output.sync_all()?;
    Ok(())
}

struct Stage(PathBuf);
impl Drop for Stage {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}

fn stage_path(source: &Path, receipt: &Path) -> Result<Stage> {
    let extension = source
        .extension()
        .context("invalid extension")?
        .to_string_lossy();
    let id = receipt
        .file_stem()
        .context("invalid receipt")?
        .to_string_lossy();
    let batch = receipt
        .parent()
        .and_then(Path::file_name)
        .context("invalid batch")?
        .to_string_lossy();
    Ok(Stage(source.with_file_name(format!(
        ".coriander-{batch}-{id}.{extension}"
    ))))
}

fn replace_file(source: &Path, replacement: &Path) -> Result<()> {
    #[cfg(windows)]
    {
        use std::os::windows::ffi::OsStrExt;
        #[link(name = "kernel32")]
        extern "system" {
            fn ReplaceFileW(
                old: *const u16,
                new: *const u16,
                backup: *const u16,
                flags: u32,
                exclude: *mut std::ffi::c_void,
                reserved: *mut std::ffi::c_void,
            ) -> i32;
        }
        let old: Vec<_> = source.as_os_str().encode_wide().chain(Some(0)).collect();
        let new: Vec<_> = replacement
            .as_os_str()
            .encode_wide()
            .chain(Some(0))
            .collect();
        if unsafe {
            ReplaceFileW(
                old.as_ptr(),
                new.as_ptr(),
                std::ptr::null(),
                0,
                std::ptr::null_mut(),
                std::ptr::null_mut(),
            )
        } == 0
        {
            return Err(std::io::Error::last_os_error()).context("替换失败；备份和恢复记录已保留");
        }
    }
    #[cfg(not(windows))]
    fs::rename(replacement, source)?;
    Ok(())
}

fn field(file: &lofty::file::TaggedFile, key: &ItemKey) -> String {
    file.primary_tag()
        .or_else(|| file.first_tag())
        .map(|tag| tag.get_strings(key).collect::<Vec<_>>().join("/"))
        .unwrap_or_default()
}

fn rewrite(
    value: &str,
    separator: &Regex,
    replacements: &serde_json::Map<String, Value>,
) -> String {
    let mut result = String::new();
    let mut last = 0;
    for part in separator.find_iter(value) {
        result.push_str(&replace_token(&value[last..part.start()], replacements));
        result.push_str(part.as_str());
        last = part.end();
    }
    result.push_str(&replace_token(&value[last..], replacements));
    result
}

fn replace_token(token: &str, replacements: &serde_json::Map<String, Value>) -> String {
    let identity = |name: &str| {
        name.split_whitespace()
            .collect::<Vec<_>>()
            .join(" ")
            .to_lowercase()
    };
    let replacement = replacements.get(token.trim()).or_else(|| {
        let key = identity(token);
        replacements
            .iter()
            .find(|(name, _)| identity(name) == key)
            .map(|(_, value)| value)
    });
    match replacement.and_then(Value::as_str) {
        Some(name) => format!(
            "{}{}{}",
            &token[..token.len() - token.trim_start().len()],
            name,
            &token[token.trim_end().len()..]
        ),
        None => token.to_owned(),
    }
}

fn tag_items(tag: &lofty::tag::Tag) -> HashMap<TagItem, usize> {
    let mut items = HashMap::new();
    for item in tag.items() {
        *items.entry(item.clone()).or_default() += 1;
    }
    items
}

fn edit_id3(
    tag: &mut lofty::id3::v2::Id3v2Tag,
    separator: &Regex,
    replacements: &serde_json::Map<String, Value>,
) {
    use lofty::id3::v2::{Frame, FrameId};
    for name in ["TPE1", "TPE2"] {
        let id = FrameId::Valid(name.into());
        let frames: Vec<_> = tag.remove(&id).collect();
        for mut frame in frames {
            if let Frame::Text(text) = &mut frame {
                text.value = text
                    .value
                    .split('\0')
                    .map(|value| rewrite(value, separator, replacements))
                    .collect::<Vec<_>>()
                    .join("\0");
                text.encoding = lofty::TextEncoding::UTF16;
            }
            tag.insert(frame);
        }
    }
}

fn save_format_tag(
    stage: &Path,
    extension: &str,
    tag: &lofty::tag::Tag,
    separator: &Regex,
    replacements: &serde_json::Map<String, Value>,
) -> Result<()> {
    use lofty::{config::ParseOptions, tag::TagType};
    let options = ParseOptions::new().read_properties(false);
    // Preserve format-specific information that generic Tag conversion cannot
    // represent (notably FLAC picture dimensions and some ID3 frames).
    if extension == "flac" && tag.tag_type() == TagType::VorbisComments {
        let mut file = lofty::flac::FlacFile::read_from(&mut File::open(stage)?, options)?;
        let comments = file
            .vorbis_comments_mut()
            .context("missing Vorbis comments")?;
        for key in ["ARTIST", "ALBUMARTIST"] {
            let values: Vec<_> = comments.remove(key).collect();
            for value in values {
                comments.push(key.into(), rewrite(&value, separator, replacements));
            }
        }
        file.save_to_path(stage, WriteOptions::default())?;
    } else if tag.tag_type() == TagType::Id3v2 && ["wav", "wave"].contains(&extension) {
        let mut file = lofty::iff::wav::WavFile::read_from(&mut File::open(stage)?, options)?;
        let id3 = file.id3v2_mut().context("missing ID3v2")?;
        edit_id3(id3, separator, replacements);
        let write_options = WriteOptions::default()
            .use_id3v23(id3.original_version() == lofty::id3::v2::Id3v2Version::V3);
        id3.save_to_path(stage, write_options)?;
    } else if tag.tag_type() == TagType::Id3v2 && extension == "mp3" {
        let mut file = lofty::mpeg::MpegFile::read_from(&mut File::open(stage)?, options)?;
        let id3 = file.id3v2_mut().context("missing ID3v2")?;
        edit_id3(id3, separator, replacements);
        let write_options = WriteOptions::default()
            .use_id3v23(id3.original_version() == lofty::id3::v2::Id3v2Version::V3);
        id3.save_to_path(stage, write_options)?;
    } else {
        tag.save_to_path(stage, WriteOptions::default())?;
    }
    Ok(())
}

fn write_tags(request: &Value) -> Result<Value> {
    let path = Path::new(text(request, "path")?);
    let extension = path
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or("")
        .to_ascii_lowercase();
    ensure!(
        ["flac", "mp3", "wav", "wave"].contains(&extension.as_str()),
        "此格式尚未开放标签写回"
    );
    let receipt = Path::new(text(request, "receipt")?);
    ensure!(!receipt.exists(), "恢复记录已存在");
    let backup = receipt.with_extension("original");
    let mut original = open_exclusively(path)?;
    let stage = stage_path(path, receipt)?;
    copy_new(&mut original, &stage.0)?;
    let mut tagged = lofty::read_from_path(&stage.0)?;
    ensure!(
        field(&tagged, &ItemKey::TrackArtist) == text(request, "artist")?
            && field(&tagged, &ItemKey::AlbumArtist) == text(request, "albumArtist")?,
        "标签已改变，请重新扫描并预览后重试"
    );
    let separator = Regex::new(text(request, "separator")?)?;
    ensure!(!separator.is_match(""), "分隔符不能匹配空字符串");
    let replacements = request["replacements"]
        .as_object()
        .context("invalid replacements")?;
    let types: Vec<_> = tagged.tags().iter().map(|tag| tag.tag_type()).collect();
    let mut changed = false;
    for kind in &types {
        let tag = tagged.tag_mut(*kind).unwrap();
        let mut edited = false;
        for key in [ItemKey::TrackArtist, ItemKey::AlbumArtist] {
            let items: Vec<_> = tag.take(&key).collect();
            for item in items {
                if let ItemValue::Text(value) = item.value() {
                    let next = rewrite(value, &separator, replacements);
                    if next != *value {
                        ensure!(
                            *kind != lofty::tag::TagType::Id3v1,
                            "旧 ID3v1 标签无法安全统一为 Unicode，请先迁移标签格式"
                        );
                        tag.push(TagItem::new(key.clone(), ItemValue::Text(next)));
                        edited = true;
                        continue;
                    }
                }
                tag.push(item);
            }
        }
        if edited {
            save_format_tag(&stage.0, &extension, tag, &separator, replacements)?;
            changed = true;
        }
    }
    ensure!(changed, "没有匹配的待修改标签");
    let checked = lofty::read_from_path(&stage.0)?;
    ensure!(
        checked.tags().len() == tagged.tags().len(),
        "标签数量验证失败，未修改原文件"
    );
    for expected in tagged.tags() {
        let actual = checked
            .tag(expected.tag_type())
            .context("标签丢失，未修改原文件")?;
        let actual_items = tag_items(actual);
        let expected_items = tag_items(expected);
        ensure!(
            actual_items == expected_items && actual.pictures() == expected.pictures(),
            "标签或封面验证失败，未修改原文件；字段：{:?}",
            expected
                .items()
                .filter(|item| !actual_items.contains_key(item))
                .map(|item| item.key())
                .collect::<Vec<_>>()
        );
    }
    ensure!(
        payload(&mut original, &extension)? == payload(&mut File::open(&stage.0)?, &extension)?,
        "音频数据或其他容器内容验证失败，未修改原文件"
    );
    let before_hash = hash(&mut original)?;
    let after_hash = hash(&mut File::open(&stage.0)?)?;
    copy_new(&mut original, &backup)?;
    let result = json!({"schema": 1, "path": path, "originalHash": before_hash,
        "writtenHash": after_hash, "artist": field(&checked, &ItemKey::TrackArtist),
        "albumArtist": field(&checked, &ItemKey::AlbumArtist),
        "beforeArtist": request["artist"], "beforeAlbumArtist": request["albumArtist"]});
    let mut record = OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(receipt)?;
    record.write_all(result.to_string().as_bytes())?;
    record.sync_all()?; // Receipt and full backup must survive before replacement.
    OpenOptions::new()
        .read(true)
        .write(true)
        .open(&stage.0)?
        .sync_all()?;
    replace_file(path, &stage.0)?;
    Ok(result)
}

fn restore_tags(receipt: &Path) -> Result<Value> {
    let record: Value = serde_json::from_reader(File::open(receipt)?)?;
    ensure!(record["schema"] == 1, "不支持的恢复记录");
    let source = Path::new(text(&record, "path")?);
    let mut original = open_exclusively(source)?;
    let current = hash(&mut original)?;
    let result = json!({"path": source, "artist": record["beforeArtist"],
        "albumArtist": record["beforeAlbumArtist"]});
    if current == text(&record, "originalHash")? {
        return Ok(result);
    }
    ensure!(
        current == text(&record, "writtenHash")?,
        "文件在写回后又被修改，已拒绝覆盖；请手动核对备份"
    );
    let mut backup = File::open(receipt.with_extension("original"))?;
    ensure!(
        hash(&mut backup)? == text(&record, "originalHash")?,
        "备份校验失败，未修改文件"
    );
    let stage = stage_path(source, receipt)?;
    copy_new(&mut backup, &stage.0)?;
    replace_file(source, &stage.0)?;
    Ok(result)
}

// Hash only non-tag container content and audio, independently of tag padding
// and placement. No decoding/re-encoding; comparison is bounded-memory.
fn payload(file: &mut File, extension: &str) -> Result<String> {
    file.rewind()?;
    let size = file.metadata()?.len();
    let mut digest = Sha256::new();
    match extension {
        "flac" => {
            let mut magic = [0; 4];
            file.read_exact(&mut magic)?;
            ensure!(&magic == b"fLaC", "FLAC 文件头不支持安全写回");
            loop {
                let mut header = [0; 4];
                file.read_exact(&mut header)?;
                let len = u32::from_be_bytes([0, header[1], header[2], header[3]]) as u64;
                let kind = header[0] & 0x7f;
                if kind != 1 && kind != 4 {
                    digest.update([kind]);
                    digest.update(len.to_le_bytes());
                    hash_range(file, &mut digest, len)?;
                } else {
                    file.seek(SeekFrom::Current(len as i64))?;
                }
                if header[0] & 0x80 != 0 {
                    break;
                }
            }
            let pos = file.stream_position()?;
            ensure!(pos <= size, "无效 FLAC 长度");
            hash_range(file, &mut digest, size - pos)?;
        }
        "wav" | "wave" => {
            let mut header = [0; 12];
            file.read_exact(&mut header)?;
            ensure!(
                &header[..4] == b"RIFF" && &header[8..] == b"WAVE",
                "只支持标准 RIFF WAV 写回"
            );
            while file.stream_position()? < size {
                let mut chunk = [0; 8];
                file.read_exact(&mut chunk)?;
                let len = u32::from_le_bytes(chunk[4..].try_into().unwrap()) as u64;
                let start = file.stream_position()?;
                ensure!(start + len <= size, "无效 WAV 块长度");
                let mut info = [0; 4];
                let list_info = if &chunk[..4] == b"LIST" && len >= 4 {
                    file.read_exact(&mut info)?;
                    file.seek(SeekFrom::Start(start))?;
                    &info == b"INFO"
                } else {
                    false
                };
                if !list_info && !chunk[..4].eq_ignore_ascii_case(b"id3 ") && &chunk[..4] != b"JUNK"
                {
                    digest.update(chunk);
                    hash_range(file, &mut digest, len)?;
                }
                file.seek(SeekFrom::Start(start + len + len % 2))?;
            }
        }
        "mp3" => {
            let mut header = [0; 10];
            file.read_exact(&mut header)?;
            let start = if &header[..3] == b"ID3" {
                ensure!(header[6..10].iter().all(|n| n & 0x80 == 0), "无效 ID3 长度");
                10 + header[6..10].iter().fold(0u64, |v, n| (v << 7) | *n as u64)
                    + if header[3] == 4 && header[5] & 0x10 != 0 {
                        10
                    } else {
                        0
                    }
            } else {
                0
            };
            ensure!(start <= size, "无效 MP3 长度");
            file.seek(SeekFrom::Start(start))?;
            hash_range(file, &mut digest, size - start)?;
        }
        _ => bail!("unsupported format"),
    }
    Ok(format!("{:x}", digest.finalize()))
}

fn hash_range(file: &mut File, digest: &mut Sha256, mut length: u64) -> Result<()> {
    let mut buffer = [0; 65536];
    while length > 0 {
        let n = length.min(buffer.len() as u64) as usize;
        file.read_exact(&mut buffer[..n])?;
        digest.update(&buffer[..n]);
        length -= n as u64;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use lofty::{
        picture::{MimeType, Picture, PictureType},
        tag::{Tag, TagType},
    };
    use std::time::{SystemTime, UNIX_EPOCH};

    struct Fixture(PathBuf);
    impl Fixture {
        fn new() -> Self {
            let root = std::env::temp_dir().join(format!(
                "artist-tags-{}-{}",
                std::process::id(),
                SystemTime::now()
                    .duration_since(UNIX_EPOCH)
                    .unwrap()
                    .as_nanos()
            ));
            fs::create_dir(&root).unwrap();
            Self(root)
        }
        fn request(&self, extension: &str) -> Value {
            let source = self.0.join(format!("song.{extension}"));
            if extension == "wav" {
                let mut data = Vec::from(&b"RIFF"[..]);
                data.extend((36u32 + 8820).to_le_bytes());
                data.extend(b"WAVEfmt ");
                data.extend(16u32.to_le_bytes());
                data.extend(1u16.to_le_bytes());
                data.extend(1u16.to_le_bytes());
                data.extend(44100u32.to_le_bytes());
                data.extend(88200u32.to_le_bytes());
                data.extend(2u16.to_le_bytes());
                data.extend(16u16.to_le_bytes());
                data.extend(b"data");
                data.extend(8820u32.to_le_bytes());
                data.resize(data.len() + 8820, 1);
                fs::write(&source, data).unwrap();
            } else {
                let mut data = Vec::from(&b"fLaC\x00\0\0\x22"[..]);
                let mut info = [0u8; 34];
                info[..4].copy_from_slice(&[0x10, 0, 0x10, 0]);
                let packed = (44100u64 << 44) | (15u64 << 36) | 4410;
                info[10..18].copy_from_slice(&packed.to_be_bytes());
                data.extend(info);
                data.extend([0x81, 0, 0, 16]);
                data.extend([0; 16]);
                data.extend([0xff, 0xf8, 0x69, 0x18, 1, 2, 3, 4]);
                fs::write(&source, data).unwrap();
            }
            let mut tag = Tag::new(if extension == "wav" {
                TagType::Id3v2
            } else {
                TagType::VorbisComments
            });
            tag.insert_text(ItemKey::TrackArtist, "Eason Chan/Faye Wong".into());
            tag.insert_text(ItemKey::AlbumArtist, "群星".into());
            tag.insert_text(ItemKey::TrackTitle, "Do not touch title".into());
            tag.insert_text(ItemKey::Lyrics, "[00:01.00]test lyric".into());
            tag.push_picture(Picture::new_unchecked(
                PictureType::CoverFront,
                Some(MimeType::Png),
                Some("test cover".into()),
                vec![137, 80, 78, 71, 1, 2, 3],
            ));
            tag.save_to_path(&source, WriteOptions::default()).unwrap();
            json!({"operation":"write", "path":source, "receipt":self.0.join("receipt.json"),
                "separator":"/|、", "artist":"Eason Chan/Faye Wong", "albumArtist":"群星",
                "replacements":{"Faye Wong":"王菲"}})
        }
    }
    impl Drop for Fixture {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    #[test]
    fn wav_and_flac_keep_audio_artwork_lyrics_and_other_artists_then_restore() {
        for extension in ["wav", "flac"] {
            let fixture = Fixture::new();
            let request = fixture.request(extension);
            let source = Path::new(request["path"].as_str().unwrap());
            if extension == "wav" {
                let wav = lofty::iff::wav::WavFile::read_from(
                    &mut File::open(source).unwrap(),
                    lofty::config::ParseOptions::new(),
                )
                .unwrap();
                wav.id3v2()
                    .unwrap()
                    .save_to_path(source, WriteOptions::default().use_id3v23(true))
                    .unwrap();
            }
            let before = fs::read(source).unwrap();
            let result = write_tags(&request).unwrap();
            assert_eq!(result["artist"], "Eason Chan/王菲");
            assert_eq!(result["albumArtist"], "群星");
            if extension == "wav" {
                let wav = lofty::iff::wav::WavFile::read_from(
                    &mut File::open(source).unwrap(),
                    lofty::config::ParseOptions::new(),
                )
                .unwrap();
                assert_eq!(
                    wav.id3v2().unwrap().original_version(),
                    lofty::id3::v2::Id3v2Version::V3
                );
            }
            let receipt = Path::new(request["receipt"].as_str().unwrap());
            assert_eq!(
                fs::read(receipt.with_extension("original")).unwrap(),
                before
            );
            restore_tags(receipt).unwrap();
            assert_eq!(fs::read(source).unwrap(), before);
        }
    }

    #[test]
    fn stale_preview_and_later_external_changes_are_never_overwritten() {
        let fixture = Fixture::new();
        let mut request = fixture.request("wav");
        let source = PathBuf::from(request["path"].as_str().unwrap());
        let before = fs::read(&source).unwrap();
        request["artist"] = json!("stale artist");
        assert!(write_tags(&request).is_err());
        assert_eq!(fs::read(&source).unwrap(), before);
        request["artist"] = json!("Eason Chan/Faye Wong");
        write_tags(&request).unwrap();
        OpenOptions::new()
            .append(true)
            .open(&source)
            .unwrap()
            .write_all(b"external change")
            .unwrap();
        let changed = fs::read(&source).unwrap();
        assert!(restore_tags(Path::new(request["receipt"].as_str().unwrap())).is_err());
        assert_eq!(fs::read(&source).unwrap(), changed);
    }

    #[test]
    fn token_matching_never_replaces_a_substring_or_another_performer() {
        let separator = Regex::new("/|、").unwrap();
        let replacements = json!({"Faye Wong":"王菲"});
        assert_eq!(
            rewrite(
                "Eason Chan / Faye Wong、Not Faye Wong",
                &separator,
                replacements.as_object().unwrap()
            ),
            "Eason Chan / 王菲、Not Faye Wong"
        );
        assert_eq!(
            rewrite("FAYE   WONG", &separator, replacements.as_object().unwrap()),
            "王菲"
        );
    }

    #[test]
    #[cfg(windows)]
    fn open_file_is_skipped_without_creating_a_backup_or_changing_bytes() {
        let fixture = Fixture::new();
        let request = fixture.request("wav");
        let source = Path::new(request["path"].as_str().unwrap());
        let before = fs::read(source).unwrap();
        let _reader = File::open(source).unwrap();
        assert!(write_tags(&request).is_err());
        assert_eq!(fs::read(source).unwrap(), before);
        assert!(!fixture.0.join("receipt.original").exists());
    }
}
