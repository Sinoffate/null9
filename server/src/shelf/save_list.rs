//! Looks at the list of files in a save, before it goes into a world.
//!
//! A save is a zip file. The server never unpacks one and never opens what is in it. It reads only
//! the list at the end, so that nobody's world ends with a save that every app refuses. These are
//! the rules of `app/lib/shared_saves/`, and each app checks all of them again, together with
//! what only it can see: what stands before each file, and the content.

use std::{
    collections::HashMap,
    io::{Error, ErrorKind, Read, Result, Seek, SeekFrom},
};

/// Together with the folders.
const FILES: usize = 20_000;
/// In bytes, once unpacked.
const ONE_FILE: u64 = 1 << 30;
const ALL: u64 = 2 << 30;
/// A save that is larger than this may be at most `PACKED_TIMES` as large as its zip file.
const PACKED_FROM: u64 = 64 << 20;
const PACKED_TIMES: u64 = 100;

/// Of the whole list. All names and their folders are in memory for a moment.
const LIST: usize = 4 << 20;

const NAME_BYTES: usize = 255;
const PATH_BYTES: usize = 1024;
const DEEPEST: usize = 32;

const END: usize = 22;
const LINE: usize = 46;
const FILE_HEAD: u64 = 30;
/// How hard the packing tried, and that names are UTF-8.
const KNOWN_FLAGS: u16 = 0x0806;
const NAMES_ARE_TEXT: u16 = 0x0800;

/// What is in a save, in all.
#[derive(Debug, PartialEq)]
pub struct Contents {
    /// Without folders.
    pub files: i32,
    pub unpacked_size: i64,
}

/// Nothing for a file that is not a save, or not one that an app would take.
pub fn read(file: &mut (impl Read + Seek)) -> Result<Option<Contents>> {
    match look(file) {
        Ok(contents) => Ok(Some(contents)),
        Err(Problem::Refused) => Ok(None),
        // It is shorter than it says.
        Err(Problem::Disk(error)) if error.kind() == ErrorKind::UnexpectedEof => Ok(None),
        Err(Problem::Disk(error)) => Err(error),
    }
}

enum Problem {
    Refused,
    Disk(Error),
}

impl From<Error> for Problem {
    fn from(error: Error) -> Self {
        Self::Disk(error)
    }
}

fn require(is_fine: bool) -> std::result::Result<(), Problem> {
    if is_fine { Ok(()) } else { Err(Problem::Refused) }
}

/// Numbers in a zip file have their lowest byte first.
fn two(bytes: &[u8], at: usize) -> u16 {
    u16::from_le_bytes([bytes[at], bytes[at + 1]])
}

fn four(bytes: &[u8], at: usize) -> u32 {
    u32::from(two(bytes, at)) | u32::from(two(bytes, at + 2)) << 16
}

fn look(file: &mut (impl Read + Seek)) -> std::result::Result<Contents, Problem> {
    let length = file.seek(SeekFrom::End(0))?;
    require(length >= END as u64)?;
    let mut end = [0; END];
    file.seek(SeekFrom::Start(length - END as u64))?;
    file.read_exact(&mut end)?;
    let count = usize::from(two(&end, 10));
    let list_length = four(&end, 12) as usize;
    let list_start = u64::from(four(&end, 16));
    require(
        end.starts_with(b"PK\x05\x06")
            // It is in one part, has no comment, and nothing is between the list and its end.
            && four(&end, 4) == 0
            && two(&end, 8) == two(&end, 10)
            && two(&end, 20) == 0
            && list_start + list_length as u64 == length - END as u64
            && (1..=FILES).contains(&count)
            && list_length <= LIST.min(count * (LINE + PATH_BYTES + 1)),
    )?;
    let mut list = vec![0; list_length];
    file.seek(SeekFrom::Start(list_start))?;
    file.read_exact(&mut list)?;

    let mut rest = &list[..];
    let mut places = Places::default();
    let (mut next, mut files, mut unpacked) = (0, 0, 0);
    for _ in 0..count {
        require(rest.len() >= LINE)?;
        let (line, after) = rest.split_at(LINE);
        let name_length = usize::from(two(line, 28));
        require(line.starts_with(b"PK\x01\x02") && after.len() >= name_length)?;
        let (name, after) = after.split_at(name_length);
        rest = after;

        let (flags, method) = (two(line, 8), two(line, 10));
        let (packed, size) = (u64::from(four(line, 20)), u64::from(four(line, 24)));
        require(
            flags & !KNOWN_FLAGS == 0
                && (method == 8 || method == 0 && size == packed)
                // Extra fields, a comment, and other parts of the zip.
                && (30..36).all(|at| line[at] == 0)
                && u64::from(four(line, 42)) == next
                && (flags & NAMES_ARE_TEXT != 0 || name.is_ascii()),
        )?;
        next += FILE_HEAD + name_length as u64 + packed;
        let name = std::str::from_utf8(name).map_err(|_| Problem::Refused)?;
        let (path, is_folder) = match name.strip_suffix('/') {
            Some(path) => (path, true),
            None => (name, false),
        };
        require(is_plain(four(line, 38), is_folder))?;
        require(if is_folder { size == 0 && packed == 0 } else { size <= ONE_FILE })?;
        require(is_safe_path(path) && !is_from_a_home_folder(path))?;
        require(places.take(path, is_folder))?;
        files += i32::from(!is_folder);
        unpacked += size;
    }
    require(
        rest.is_empty()
            && next == list_start
            && unpacked <= ALL
            && (unpacked <= PACKED_FROM || unpacked <= length * PACKED_TIMES),
    )?;
    Ok(Contents { files, unpacked_size: unpacked as i64 })
}

/// Links and special files say so here, for Linux in the upper half and for Windows in the lower.
fn is_plain(attributes: u32, is_folder: bool) -> bool {
    const DEVICE: u32 = 0x40;
    const LINK: u32 = 0x400;
    const FOLDER: u32 = 0x10;
    let kind = attributes >> 28;
    (kind == 0 || kind == if is_folder { 0x4 } else { 0x8 })
        && attributes & (DEVICE | LINK) == 0
        && (is_folder || attributes & FOLDER == 0)
}

fn turns_text_around(c: char) -> bool {
    matches!(c, '\u{61C}' | '\u{200E}' | '\u{200F}' | '\u{2028}'..='\u{202E}'
        | '\u{2066}'..='\u{2069}')
}

fn is_safe_path(path: &str) -> bool {
    path.len() <= PATH_BYTES
        && path.split('/').count() <= DEEPEST
        // A colon names a drive, or a hidden part of a file.
        && !path.contains(['\\', ':'])
        && path.split('/').all(|part| is_safe_name(part) && !acts_by_itself(part))
}

fn is_safe_name(name: &str) -> bool {
    !name.is_empty()
        && name.len() <= NAME_BYTES
        // With "." and "..". Windows drops these, and then it is another name.
        && !name.ends_with(['.', ' '])
        && !name.chars().any(|c| {
            c.is_control() || turns_text_around(c) || matches!(c, '*' | '?' | '"' | '<' | '>' | '|')
        })
        && !is_device(name)
}

/// Windows takes these for devices, with any ending.
fn is_device(name: &str) -> bool {
    let name = name.split('.').next().unwrap_or_default().trim_end_matches(' ');
    let name = name.to_ascii_lowercase();
    let numbered = name.strip_prefix("com").or_else(|| name.strip_prefix("lpt"));
    matches!(&*name, "con" | "prn" | "aux" | "nul" | "conin$" | "conout$")
        || numbered.is_some_and(|number| {
            let mut number = number.chars();
            matches!(number.next(), Some('0'..='9' | '¹' | '²' | '³')) && number.next().is_none()
        })
}

/// Shortcuts, which start what they name, and files that a system reads by itself.
fn acts_by_itself(name: &str) -> bool {
    let name = name.to_ascii_lowercase();
    let ending = name.rsplit_once('.').map_or("", |(_, ending)| ending);
    // A folder with such a number is shown as a part of Windows.
    let number = ending.strip_prefix('{').and_then(|number| number.strip_suffix('}'));
    let is_number = |number: &str| {
        !number.is_empty() && number.bytes().all(|b| b.is_ascii_hexdigit() || b == b'-')
    };
    matches!(
        ending,
        "lnk"
            | "url"
            | "website"
            | "pif"
            | "scf"
            | "appref-ms"
            | "library-ms"
            | "search-ms"
            | "searchconnector-ms"
            | "desktop"
    ) || matches!(&*name, "desktop.ini" | "autorun.inf" | ".directory")
        || number.is_some_and(is_number)
}

/// Whether someone picked a whole drive, or the folder of a person, by mistake. The app refuses
/// those before it sends anything. This is for an app that does not. No list can know them all.
fn is_from_a_home_folder(path: &str) -> bool {
    path.split('/').take(3).any(|part| {
        matches!(
            &*part.to_ascii_lowercase(),
            ".ssh"
                | ".gnupg"
                | ".aws"
                | ".kube"
                | ".bash_history"
                | ".zsh_history"
                | "ntuser.dat"
                | "pagefile.sys"
                | "hiberfil.sys"
                | "$recycle.bin"
                | "system volume information"
        )
    })
}

/// How each place is written, and whether it is a folder, by its name in one case. Windows would
/// write "a.txt" and "A.TXT" into the same file.
#[derive(Default)]
struct Places(HashMap<String, (String, bool)>);

impl Places {
    /// Takes a place and the folders above it, which may only be in names.
    fn take(&mut self, path: &str, is_folder: bool) -> bool {
        let ends = path.match_indices('/').map(|(at, _)| at).chain([path.len()]);
        for end in ends {
            let (place, is_folder) = (&path[..end], end < path.len() || is_folder);
            let key = place.to_uppercase().to_lowercase();
            let new = (place.to_owned(), is_folder);
            match self.0.get(&key) {
                Some(before) if !is_folder || *before != new => return false,
                Some(_) => {}
                None => {
                    self.0.insert(key, new);
                }
            }
        }
        self.0.len() <= FILES
    }
}

#[cfg(test)]
mod tests {
    use std::io::Cursor;

    use super::*;

    /// How someone could change one file, as the app would write it.
    #[derive(Clone, Copy, Default)]
    struct Like {
        size: u32,
        packed: u32,
        flags: u16,
        method: u16,
        attributes: u32,
        comment: u16,
        moved: u32,
    }

    /// Without content, which the server never looks at.
    fn zip(names: &[&str], like: Like) -> Vec<u8> {
        let (mut file, mut list) = (Vec::new(), Vec::new());
        for name in names {
            list.extend(b"PK\x01\x02\x14\0\x14\0");
            list.extend((like.flags | NAMES_ARE_TEXT).to_le_bytes());
            list.extend(like.method.to_le_bytes());
            list.extend([0; 8]);
            list.extend(like.packed.to_le_bytes());
            list.extend(like.size.to_le_bytes());
            list.extend((name.len() as u16).to_le_bytes());
            list.extend([0, 0]);
            list.extend(like.comment.to_le_bytes());
            list.extend([0; 4]);
            list.extend(like.attributes.to_le_bytes());
            list.extend((file.len() as u32 + like.moved).to_le_bytes());
            list.extend(name.as_bytes());
            file.extend(vec![0; 30 + name.len() + like.packed as usize]);
        }
        let start = file.len() as u32;
        file.extend(&list);
        file.extend(b"PK\x05\x06\0\0\0\0");
        file.extend([(names.len() as u16).to_le_bytes(); 2].concat());
        file.extend((list.len() as u32).to_le_bytes());
        file.extend(start.to_le_bytes());
        file.extend([0, 0]);
        file
    }

    fn look_at(file: Vec<u8>) -> Option<Contents> {
        read(&mut Cursor::new(file)).unwrap()
    }

    fn takes(name: &str) -> bool {
        look_at(zip(&[name], Like::default())).is_some()
    }

    #[test]
    fn a_plain_save_is_counted() {
        let like = Like { size: 70, packed: 7, method: 8, flags: 2, ..Like::default() };
        let found = look_at(zip(&["world/level.dat", "world/Größe ¹.txt"], like));
        assert_eq!(found, Some(Contents { files: 2, unpacked_size: 140 }));
        let folder = Like { attributes: 0o040_755 << 16 | 0x10, ..Like::default() };
        let found = look_at(zip(&["world/", "world/map/"], folder));
        assert_eq!(found, Some(Contents { files: 0, unpacked_size: 0 }));
        // Folders may be named by their files only, and after them.
        assert!(look_at(zip(&["a/b/c", "a/", "a/d"], Like::default())).is_some());
    }

    #[test]
    fn names_that_an_app_refuses_are_refused_here() {
        for name in
            ["a", ".hidden", "con fig", "comet.txt", "com10", "a.{x}", "my.ssh", "x.url.txt"]
        {
            assert!(takes(name), "{name}");
        }
        for name in [
            "",
            "/",
            "/a",
            "a//b",
            ".",
            "..",
            "a/../b",
            "a/./b",
            "c:/x",
            "a:b",
            "a\\b",
            "a.",
            "a ",
            "a*",
            "a?",
            "a\"",
            "<a",
            "a>",
            "a|b",
            "a\nb",
            "a\0",
            "a\u{85}",
            "a\u{202E}b",
            "con",
            "NUL.txt",
            "a/aux",
            "com1 .x",
            "LPT³",
            "conin$",
            "x.lnk",
            "x.URL",
            "a/desktop.ini",
            "Autorun.inf",
            ".directory",
            "x.{21EC2020-3AEA-1069-A2DD-08002B30309D}",
            "x.desktop",
            ".ssh/id",
            "Users/ann/NTUSER.DAT",
            "ann/.gnupg/",
        ] {
            assert!(!takes(name), "{name:?}");
        }
        assert!(takes(&"a".repeat(255)) && !takes(&"a".repeat(256)));
        assert!(takes(&["a"; 32].join("/")) && !takes(&["a"; 33].join("/")));
        let long = vec!["a".repeat(204); 5].join("/");
        assert!(takes(&long) && !takes(&format!("{long}a")));
        for names in
            [["a", "a"], ["a", "A"], ["ä", "Ä"], ["a", "a/b"], ["a/b", "A/c"], ["a/b", "a"]]
        {
            assert!(look_at(zip(&names, Like::default())).is_none(), "{names:?}");
        }
    }

    #[test]
    fn anything_but_a_plain_zip_is_refused() {
        let base = Like::default();
        for (what, like) in [
            ("a password", Like { flags: 1, ..base }),
            ("sizes after the file", Like { flags: 8, ..base }),
            ("another way to pack", Like { method: 12, ..base }),
            ("stored, in another size", Like { size: 5, packed: 4, ..base }),
            ("a link", Like { attributes: 0o120_777 << 16, ..base }),
            ("a device", Like { attributes: 0o020_666 << 16, ..base }),
            ("a link of Windows", Like { attributes: 0x400, ..base }),
            ("a folder that is a file", Like { attributes: 0x10, ..base }),
            ("a comment", Like { comment: 1, ..base }),
            ("a gap", Like { moved: 1, ..base }),
            ("too large", Like { size: (1 << 30) + 1, method: 8, ..base }),
            ("packed too well", Like { size: (64 << 20) + 1, method: 8, ..base }),
        ] {
            assert!(look_at(zip(&["a"], like)).is_none(), "{what}");
        }
        let small = Like { size: 64 << 20, method: 8, ..base };
        assert!(look_at(zip(&["a"], small)).is_some());

        let good = zip(&["a", "b"], base);
        assert!(look_at(good.clone()).is_some());
        for length in 0..good.len() {
            assert!(look_at(good[..length].to_vec()).is_none(), "{length}");
        }
        for (before, after) in [(&b"x"[..], &b""[..]), (b"", b"x")] {
            assert!(look_at([before, &good[..], after].concat()).is_none());
        }
        // Whatever one byte says instead, there is an answer.
        for at in 0..good.len() {
            for byte in [0, 1, 0x7F, 0x80, 0xFF] {
                let mut bad = good.clone();
                bad[at] = byte;
                look_at(bad);
            }
        }
        // As many as a save may have, and one more.
        let names: Vec<String> = (0..=FILES).map(|number| number.to_string()).collect();
        let names: Vec<&str> = names.iter().map(|name| &**name).collect();
        assert!(look_at(zip(&names[1..], base)).is_some());
        assert!(look_at(zip(&names, base)).is_none());
        // Long names of many files would take much memory.
        let names = |count: usize| -> Vec<String> {
            (0..count).map(|number| format!("{number:0>200}")).collect()
        };
        let most = LIST / (LINE + 200);
        for (count, is_fine) in [(most, true), (most + 1, false)] {
            let names = names(count);
            let names: Vec<&str> = names.iter().map(|name| &**name).collect();
            assert_eq!(look_at(zip(&names, base)).is_some(), is_fine, "{count}");
        }
        // The folders count too.
        let names: Vec<String> = (0..FILES).map(|number| format!("x/{number}")).collect();
        let names: Vec<&str> = names.iter().map(|name| &**name).collect();
        assert!(look_at(zip(&names, base)).is_none());
    }
}
