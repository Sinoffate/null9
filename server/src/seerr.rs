//! The address of the Seerr where members ask for films and series. This server only keeps it
//! and never contacts it. Each app signs in there with the person's own Plex account, so
//! nothing of that may ever come through here.

use crate::error::{Result, invalid};

/// The one way to write this address, so that an app can compare it with the address the
/// person agreed to. Takes only a scheme, a name and a port: whatever else an address can hold
/// could lead someone's sign-in elsewhere than what they read.
pub fn address(typed: &str) -> Result<String> {
    let typed = typed.trim().to_ascii_lowercase();
    match clean(&typed) {
        Some(address) => Ok(address),
        None => invalid(
            "The address of Seerr must look like https://requests.example.com, with nothing after \
             the name but a port.",
        ),
    }
}

fn clean(typed: &str) -> Option<String> {
    let rest = typed.strip_prefix("https://")?;
    let rest = rest.strip_suffix('/').unwrap_or(rest);
    let (host, port) = match rest.split_once(':') {
        Some((host, port)) => (host, Some(port)),
        None => (rest, None),
    };
    // Names with other letters have a plain form that starts with "xn--". Only that one is
    // taken, because two of those letters can look the same.
    let is_label = |label: &str| {
        (1..=63).contains(&label.len())
            && label.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-')
            && !label.starts_with('-')
            && !label.ends_with('-')
    };
    if host.len() > 253 || !host.split('.').all(is_label) {
        return None;
    }
    let Some(port) = port else { return Some(format!("https://{host}")) };
    if !port.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    match port.parse::<u16>().ok()? {
        0 => None,
        443 => Some(format!("https://{host}")),
        port => Some(format!("https://{host}:{port}")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn writes_an_address_in_one_way() {
        for (typed, kept) in [
            ("https://requests.example.com", "https://requests.example.com"),
            (" HTTPS://Requests.Example.com/ ", "https://requests.example.com"),
            ("https://requests.example.com:443", "https://requests.example.com"),
            ("https://requests.example.com:05055/", "https://requests.example.com:5055"),
            ("https://192.0.2.7:5055", "https://192.0.2.7:5055"),
            ("https://xn--bcher-kva.example", "https://xn--bcher-kva.example"),
        ] {
            assert_eq!(address(typed).unwrap(), kept, "{typed}");
        }
    }

    #[test]
    fn refuses_whatever_could_lead_elsewhere() {
        let long = format!("https://{}.example", "a".repeat(64));
        let longer = format!("https://{}example", "a.".repeat(130));
        for typed in [
            "",
            "https://",
            "requests.example.com",
            "http://requests.example.com",
            "javascript:alert(1)",
            "https://requests.example.com/seerr",
            "https://requests.example.com//",
            "https://requests.example.com?a=b",
            "https://requests.example.com#a",
            "https://requests.example.com@evil.example",
            "https://ann:secret@requests.example.com",
            "https://requests.example.com\\@evil.example",
            "https://requests.example.com%2f.evil.example",
            "https://requests example.com",
            "https://requests.example.com\n.evil.example",
            "https://b\u{fc}cher.example",
            "https://requests..example.com",
            "https://requests.example.com.",
            "https://-a.example",
            "https://requests.example.com:",
            "https://requests.example.com:0",
            "https://requests.example.com:+80",
            "https://requests.example.com:65536",
            "https://requests.example.com:80:80",
            "https://[::1]",
            &long,
            &longer,
        ] {
            assert!(address(typed).is_err(), "{typed}");
        }
    }
}
