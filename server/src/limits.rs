//! Slows down anyone who sends too much. Kept in memory, so it resets on restart.

use std::{collections::HashMap, hash::Hash, net::IpAddr, sync::Mutex, time::Instant};

use uuid::Uuid;

use crate::error::{Error, Result};

/// Allows `burst` uses at once, then `per_second` on average.
struct Bucket<K> {
    burst: f64,
    per_second: f64,
    uses: Mutex<HashMap<K, (f64, Instant)>>,
}

const SWEEP_AT: usize = 10_000;

impl<K: Hash + Eq> Bucket<K> {
    fn new(burst: f64, per_second: f64) -> Self {
        Self { burst, per_second, uses: Mutex::default() }
    }

    fn take(&self, key: K) -> Result<()> {
        let now = Instant::now();
        let level = |(left, at): (f64, Instant)| {
            (left + now.duration_since(at).as_secs_f64() * self.per_second).min(self.burst)
        };
        let mut uses = self.uses.lock().unwrap_or_else(|e| e.into_inner());
        if uses.len() >= SWEEP_AT {
            uses.retain(|_, entry| level(*entry) < self.burst);
        }
        let entry = uses.entry(key).or_insert((self.burst, now));
        let left = level(*entry);
        if left < 1.0 {
            return Err(Error::TooManyRequests);
        }
        *entry = (left - 1.0, now);
        Ok(())
    }

    fn give_back(&self, key: &K) {
        let mut uses = self.uses.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(entry) = uses.get_mut(key) {
            entry.0 = (entry.0 + 1.0).min(self.burst);
        }
    }
}

pub struct Limits {
    sign_in_address: Bucket<IpAddr>,
    sign_in_account: Bucket<(IpAddr, String)>,
    register: Bucket<IpAddr>,
    strangers: Bucket<IpAddr>,
    password: Bucket<Uuid>,
    names: Bucket<Uuid>,
    requests: Bucket<Uuid>,
    messages: Bucket<Uuid>,
    reactions: Bucket<Uuid>,
    searches: Bucket<Uuid>,
    files: Bucket<Uuid>,
    temporary_channels: Bucket<Uuid>,
    call_messages: Bucket<Uuid>,
    call_changes: Bucket<Uuid>,
    whisper_messages: Bucket<Uuid>,
    whisper_changes: Bucket<Uuid>,
}

impl Default for Limits {
    fn default() -> Self {
        Self {
            sign_in_address: Bucket::new(50.0, 0.2),
            sign_in_account: Bucket::new(10.0, 1.0 / 60.0),
            register: Bucket::new(20.0, 1.0 / 60.0),
            strangers: Bucket::new(60.0, 1.0),
            password: Bucket::new(5.0, 1.0 / 60.0),
            names: Bucket::new(10.0, 1.0 / 60.0),
            requests: Bucket::new(200.0, 20.0),
            messages: Bucket::new(20.0, 2.0),
            reactions: Bucket::new(20.0, 1.0),
            searches: Bucket::new(10.0, 1.0),
            files: Bucket::new(50.0, 1.0),
            temporary_channels: Bucket::new(10.0, 1.0 / 60.0),
            call_messages: Bucket::new(60.0, 5.0),
            call_changes: Bucket::new(10.0, 0.1),
            // Someone may have to set up 10 groups at once, or answer 50 invites.
            whisper_messages: Bucket::new(200.0, 5.0),
            whisper_changes: Bucket::new(30.0, 0.2),
        }
    }
}

impl Limits {
    /// Counts an attempt before the password is checked, so that many at once
    /// cannot slip through.
    pub fn sign_in(&self, address: IpAddr, username: &str) -> Result<()> {
        let address = network(address);
        self.sign_in_address.take(address)?;
        self.sign_in_account.take((address, username.to_owned()))
    }

    /// Only failures should count towards the limit.
    pub fn sign_in_succeeded(&self, address: IpAddr, username: &str) {
        let address = network(address);
        self.sign_in_address.give_back(&address);
        self.sign_in_account.give_back(&(address, username.to_owned()));
    }

    pub fn register(&self, address: IpAddr) -> Result<()> {
        self.register.take(network(address))
    }

    /// For reading what is open to everyone.
    pub fn stranger(&self, address: IpAddr) -> Result<()> {
        self.strangers.take(network(address))
    }

    pub fn password_change(&self, user: Uuid) -> Result<()> {
        self.password.take(user)
    }

    /// Every app that shares a server with this person hears of a new name.
    pub fn name_change(&self, user: Uuid) -> Result<()> {
        self.names.take(user)
    }

    pub fn request(&self, user: Uuid) -> Result<()> {
        self.requests.take(user)
    }

    pub fn message(&self, user: Uuid) -> Result<()> {
        self.messages.take(user)
    }

    pub fn reaction(&self, user: Uuid) -> Result<()> {
        self.reactions.take(user)
    }

    pub fn search(&self, user: Uuid) -> Result<()> {
        self.searches.take(user)
    }

    pub fn file(&self, user: Uuid) -> Result<()> {
        self.files.take(user)
    }

    /// For making or changing one. Every app in the server then loads its channels again.
    pub fn temporary_channel(&self, user: Uuid) -> Result<()> {
        self.temporary_channels.take(user)
    }

    pub fn call_message(&self, session: Uuid) -> Result<()> {
        self.call_messages.take(session)
    }

    /// For messages that can change the keys of everyone in a call.
    pub fn call_change(&self, session: Uuid) -> Result<()> {
        self.call_changes.take(session)
    }

    pub fn whisper_message(&self, session: Uuid) -> Result<()> {
        self.whisper_messages.take(session)
    }

    /// For messages that make others in a whisper group do work.
    pub fn whisper_change(&self, session: Uuid) -> Result<()> {
        self.whisper_changes.take(session)
    }
}

/// One home connection usually owns a whole IPv6 /64, so count that as one address.
fn network(address: IpAddr) -> IpAddr {
    match address.to_canonical() {
        IpAddr::V6(v6) => IpAddr::V6((u128::from(v6) >> 64 << 64).into()),
        v4 => v4,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn stops_after_the_burst_and_counts_each_key_alone() {
        let bucket = Bucket::new(2.0, 0.0);
        assert!(bucket.take("a").is_ok());
        assert!(bucket.take("a").is_ok());
        assert!(bucket.take("a").is_err());
        assert!(bucket.take("b").is_ok());
        bucket.give_back(&"a");
        assert!(bucket.take("a").is_ok());
    }

    #[test]
    fn treats_an_ipv6_network_as_one_address() {
        let a: IpAddr = "2001:db8:1:2::1".parse().unwrap();
        let b: IpAddr = "2001:db8:1:2:ffff::9".parse().unwrap();
        assert_eq!(network(a), network(b));
        let mapped: IpAddr = "::ffff:192.0.2.1".parse().unwrap();
        assert_eq!(network(mapped), "192.0.2.1".parse::<IpAddr>().unwrap());
    }
}
