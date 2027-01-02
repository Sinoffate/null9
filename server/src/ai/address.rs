//! Which addresses a model may be at. Only private ones: people were told that the host runs
//! it, and nobody may use this server to reach the internet or the hoster's own machines.

use std::net::{IpAddr, Ipv4Addr, Ipv6Addr};

use serde::Serialize;

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Where {
    ThisMachine,
    Tailscale,
    HomeNetwork,
}

/// Here hosters answer with data and secrets of the machine, in the middle of networks that
/// are private otherwise.
const HOSTERS_V4: [Ipv4Addr; 1] = [Ipv4Addr::new(100, 100, 100, 200)];
const HOSTERS_V6: [Ipv6Addr; 3] = [
    Ipv6Addr::new(0xfd00, 0xec2, 0, 0, 0, 0, 0, 0x254),
    Ipv6Addr::new(0xfd20, 0xce, 0, 0, 0, 0, 0, 0x254),
    Ipv6Addr::new(0xfd00, 0xc1, 0, 0, 0, 0, 0xa9fe, 0xa9fe),
];

/// Empty for an address that must never be connected to.
///
/// An IPv4 address written as an IPv6 one is among those. Nobody needs that, and what is
/// checked has to be what the system connects to.
pub fn place(address: IpAddr) -> Option<Where> {
    match address {
        IpAddr::V4(v4) => {
            let [a, b, ..] = v4.octets();
            match (a, b) {
                _ if HOSTERS_V4.contains(&v4) => None,
                (127, _) => Some(Where::ThisMachine),
                (100, 64..=127) => Some(Where::Tailscale),
                (10, _) | (172, 16..=31) | (192, 168) => Some(Where::HomeNetwork),
                _ => None,
            }
        }
        IpAddr::V6(v6) => match v6.segments() {
            _ if HOSTERS_V6.contains(&v6) => None,
            [0, 0, 0, 0, 0, 0, 0, 1] => Some(Where::ThisMachine),
            [0xfd7a, 0x115c, 0xa1e0, ..] => Some(Where::Tailscale),
            [0xfc00..=0xfdff, ..] => Some(Where::HomeNetwork),
            _ => None,
        },
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_private_addresses_pass() {
        use Where::*;
        for (address, wanted) in [
            ("127.0.0.1", ThisMachine),
            ("127.255.255.255", ThisMachine),
            ("::1", ThisMachine),
            ("10.0.0.0", HomeNetwork),
            ("10.255.255.255", HomeNetwork),
            ("172.16.0.1", HomeNetwork),
            ("172.31.255.255", HomeNetwork),
            ("192.168.1.20", HomeNetwork),
            ("fc00::1", HomeNetwork),
            ("fdff:ffff::1", HomeNetwork),
            ("100.64.0.1", Tailscale),
            ("100.127.255.255", Tailscale),
            ("fd7a:115c:a1e0::1", Tailscale),
        ] {
            assert_eq!(place(address.parse().unwrap()), Some(wanted), "{address}");
        }
        for address in [
            "0.0.0.0",
            "0.0.0.1",
            "8.8.8.8",
            "9.255.255.255",
            "11.0.0.0",
            "100.63.255.255",
            "100.100.100.200",
            "100.128.0.0",
            "126.255.255.255",
            "128.0.0.0",
            "168.63.129.16",
            "169.254.0.1",
            "169.254.169.254",
            "169.254.170.2",
            "172.15.255.255",
            "172.32.0.0",
            "192.0.0.192",
            "192.167.255.255",
            "192.169.0.0",
            "224.0.0.1",
            "255.255.255.255",
            "::",
            "2001:4860:4860::8888",
            "fbff::1",
            "fe00::1",
            "fe80::1",
            "fec0::1",
            "ff02::1",
            "fd00:ec2::254",
            "fd20:ce::254",
            "fd00:c1::a9fe:a9fe",
            // IPv4 addresses in IPv6 clothes, also of this machine.
            "::ffff:127.0.0.1",
            "::ffff:169.254.169.254",
            "::ffff:8.8.8.8",
            "::127.0.0.1",
            "::ffff:0:127.0.0.1",
            "64:ff9b::7f00:1",
            "64:ff9b::a9fe:a9fe",
            "2002:7f00:1::",
            "2002:a9fe:a9fe::",
        ] {
            assert_eq!(place(address.parse().unwrap()), None, "{address}");
        }
    }
}
