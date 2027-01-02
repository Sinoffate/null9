//! The host's own list of game servers, `deploy/game-servers.conf`. Only programs that the
//! host starts on the machine read it.

use std::collections::HashSet;

use serde::{Deserialize, Serialize};

use crate::text;

const MOST: usize = 50;
const NAME_CHARS: usize = 60;

/// How to ask a game server about itself.
#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Protocol {
    /// Minecraft Java.
    Minecraft,
    /// Rust, Killing Floor 2, Valheim and many others.
    Valve,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Listed {
    pub id: String,
    pub name: String,
    pub game: Option<String>,
    /// How and where to ask, with a port. Never leaves the machine.
    pub ask: Option<(Protocol, String)>,
    /// The container that people may restart. Never leaves the machine either.
    pub container: Option<String>,
    /// Where people join, if the host wants to show it.
    pub join: Option<String>,
    pub show_names: bool,
    pub show_count: bool,
}

/// Names the line that is wrong, so that the host can find it.
pub fn read(content: &str) -> Result<Vec<Listed>, String> {
    let mut sections: Vec<Section> = Vec::new();
    for (at, line) in content.trim_start_matches('\u{FEFF}').lines().enumerate() {
        let line = line.trim();
        let wrong = |what: &str| format!("Line {}: {what}", at + 1);
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        if let Some(id) = line.strip_prefix('[').and_then(|rest| rest.strip_suffix(']')) {
            if !is_id(id) {
                return Err(wrong(
                    "between [ and ] goes a short name of small letters, digits and hyphens, \
                     such as [friends-world].",
                ));
            }
            if sections.iter().any(|section| section.id == id) {
                return Err(wrong(&format!("[{id}] is there twice.")));
            }
            sections.push(Section { id: id.into(), ..Default::default() });
            continue;
        }
        let Some((key, value)) = line.split_once('=') else {
            return Err(wrong("this is neither [a-name] nor something = a value."));
        };
        let Some(section) = sections.last_mut() else {
            return Err(wrong("start with a line such as [friends-world]."));
        };
        let (key, value) = (key.trim(), value.trim());
        if !section.keys.insert(key.to_owned()) {
            return Err(wrong(&format!("{key} is there twice for [{}].", section.id)));
        }
        section.set(key, value).map_err(|what| wrong(&what))?;
    }
    if sections.len() > MOST {
        return Err(format!("The list has more than {MOST} game servers."));
    }
    sections.into_iter().map(Section::finish).collect()
}

#[derive(Default)]
struct Section {
    id: String,
    keys: HashSet<String>,
    name: Option<String>,
    game: Option<String>,
    ask: Option<(Protocol, String)>,
    container: Option<String>,
    join: Option<String>,
    show_names: bool,
    hide_count: bool,
}

impl Section {
    fn set(&mut self, key: &str, value: &str) -> Result<(), String> {
        match key {
            "name" => self.name = Some(name(value)?),
            "game" => self.game = Some(name(value)?),
            "ask" => {
                let ask = value.split_once(char::is_whitespace).and_then(|(protocol, address)| {
                    let protocol = match protocol {
                        "minecraft" => Protocol::Minecraft,
                        "valve" => Protocol::Valve,
                        _ => return None,
                    };
                    Some((protocol, address_with_port(address.trim())?))
                });
                self.ask = Some(ask.ok_or(
                    "ask needs minecraft or valve, and an address with a port, such as: \
                     ask = minecraft this-machine:25565",
                )?);
            }
            "container" => {
                let is_name = is_container(value);
                self.container =
                    Some(is_name.then(|| value.to_owned()).ok_or(
                        "container needs the name of one container, as docker ps shows it.",
                    )?);
            }
            "join" => {
                let join = address_with_port(value);
                self.join =
                    Some(join.ok_or(
                        "join needs an address with a port, such as play.example.org:25565.",
                    )?);
            }
            "show-names" => self.show_names = yes_or_no(key, value)?,
            "show-count" => self.hide_count = !yes_or_no(key, value)?,
            _ => return Err(format!("there is no setting {key}.")),
        }
        Ok(())
    }

    fn finish(self) -> Result<Listed, String> {
        let missing = |what| format!("[{}] has no line that starts with {what} =", self.id);
        let name = self.name.ok_or_else(|| missing("name"))?;
        if self.ask.is_none() && self.container.is_none() {
            return Err(missing("ask = or container"));
        }
        Ok(Listed {
            name,
            game: self.game,
            ask: self.ask,
            container: self.container,
            join: self.join,
            show_names: self.show_names,
            show_count: !self.hide_count,
            id: self.id,
        })
    }
}

fn name(value: &str) -> Result<String, String> {
    text::name("The name", value, NAME_CHARS)
        .map_err(|_| format!("a name has 1 to {NAME_CHARS} characters that people can see."))
}

fn yes_or_no(key: &str, value: &str) -> Result<bool, String> {
    match value {
        "yes" => Ok(true),
        "no" => Ok(false),
        _ => Err(format!("{key} is yes or no.")),
    }
}

/// These also name files, so nothing else may be in them.
pub fn is_id(id: &str) -> bool {
    (1..=32).contains(&id.len())
        && id.bytes().all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-')
        && !id.starts_with('-')
}

/// What Docker allows as a name.
fn is_container(name: &str) -> bool {
    (2..=128).contains(&name.len())
        && name.starts_with(|c: char| c.is_ascii_alphanumeric())
        && name.bytes().all(|b| b.is_ascii_alphanumeric() || b"_.-".contains(&b))
}

/// A name or a numeric address, and a port.
pub fn address_with_port(typed: &str) -> Option<String> {
    let (host, port) = typed.rsplit_once(':')?;
    let is_port = port.bytes().all(|b| b.is_ascii_digit()) && port.parse::<u16>().ok()? != 0;
    let is_host = match host.strip_prefix('[').and_then(|rest| rest.strip_suffix(']')) {
        Some(numeric) => numeric.parse::<std::net::Ipv6Addr>().is_ok(),
        None => {
            (1..=253).contains(&host.len())
                && host.bytes().all(|b| b.is_ascii_alphanumeric() || b".-_".contains(&b))
        }
    };
    (is_port && is_host).then(|| typed.to_owned())
}

#[cfg(test)]
mod tests {
    use super::*;

    const GOOD: &str = "
# Ours
[friends-world]
name = Friends' world = the best
game = Minecraft
ask = minecraft this-machine:25565
join = play.example.org:25565
container = minecraft_1
show-names = yes

[island]
name=Island
ask = valve   192.0.2.7:28017
show-count = no

[factory]
name = Factory
container = factorio
";

    #[test]
    fn reads_what_the_host_wrote() {
        let list = read(GOOD).unwrap();
        assert_eq!(
            list[0],
            Listed {
                id: "friends-world".into(),
                name: "Friends' world = the best".into(),
                game: Some("Minecraft".into()),
                ask: Some((Protocol::Minecraft, "this-machine:25565".into())),
                container: Some("minecraft_1".into()),
                join: Some("play.example.org:25565".into()),
                show_names: true,
                show_count: true,
            }
        );
        assert_eq!(list[1].ask, Some((Protocol::Valve, "192.0.2.7:28017".into())));
        assert_eq!((&list[1].container, &list[2].ask), (&None, &None));
        assert!(!list[1].show_names && !list[1].show_count && list[1].join.is_none());
        assert_eq!(list[1].game, None);
        assert_eq!(read(&GOOD.replace('\n', "\r\n")).unwrap(), list);
        assert!(read("# nothing yet\n").unwrap().is_empty());
    }

    #[test]
    fn says_what_is_wrong_and_where() {
        for (content, reason) in [
            ("name = A", "Line 1: start with"),
            ("[../a]", "Line 1: between [ and ]"),
            ("[]", "Line 1: between [ and ]"),
            ("[-a]", "Line 1: between [ and ]"),
            ("[A]", "Line 1: between [ and ]"),
            ("[a]\n[b]\n[a]", "Line 3: [a] is there twice"),
            ("[a]\nhello", "Line 2: this is neither"),
            ("[a]\nname = a\nname = b", "Line 3: name is there twice"),
            ("[a]\nname =", "Line 2: a name has"),
            ("[a]\nname = a\u{202E}b", "Line 2: a name has"),
            ("[a]\nask = quake a:1", "Line 2: ask needs"),
            ("[a]\nask = valve a", "Line 2: ask needs"),
            ("[a]\nask = valve a:0", "Line 2: ask needs"),
            ("[a]\nask = valve a:65536", "Line 2: ask needs"),
            ("[a]\nask = valve a/b:1", "Line 2: ask needs"),
            ("[a]\njoin = a b:1", "Line 2: join needs"),
            ("[a]\ncontainer = -v", "Line 2: container needs"),
            ("[a]\ncontainer = a b", "Line 2: container needs"),
            ("[a]\ncontainer = a/b", "Line 2: container needs"),
            ("[a]\nshow-names = maybe", "Line 2: show-names is yes or no"),
            ("[a]\ncolor = red", "Line 2: there is no setting color"),
            ("[a]\nask = valve a:1", "[a] has no line that starts with name"),
            ("[a]\nname = a", "[a] has no line that starts with ask"),
        ] {
            let error = read(content).unwrap_err();
            assert!(error.starts_with(reason), "{content:?}: {error}");
        }
        let many: String =
            (0..=MOST).map(|i| format!("[a{i}]\nname = a\nask = valve a:1\n")).collect();
        assert!(read(&many).unwrap_err().contains("more than 50"));
    }
}
