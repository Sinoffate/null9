//! The order in which overrides change what someone's roles allow, and what roles say about a
//! permission whatever the overrides are.

use serde::Serialize;

use crate::permissions::Permissions;

/// Who an override is about, seen from the person it applies to. They apply in this
/// order, and a later one beats an earlier one.
#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Layer {
    /// The role that every member has.
    Everyone,
    /// The person's other roles together, where an allow beats a deny.
    Roles,
    /// Roles that the person holds only here. These say what they allow, and deny nothing.
    HeldHere,
    Person,
}

const ORDER: [Layer; 4] = [Layer::Everyone, Layer::Roles, Layer::HeldHere, Layer::Person];

/// What settles a permission before the person's roles are asked what they allow.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Settled {
    /// A role of theirs says never, which beats everything.
    Never,
    /// A role of theirs says always, which beats every override.
    Always,
    /// An override allows or denies it.
    By(Layer, bool),
}

/// All the overrides that apply to one person in one channel or group, and what their roles
/// say about always and never. Leave those two out for the owner and administrators.
#[derive(Clone, Copy, Default)]
pub struct Layers {
    overrides: [(Permissions, Permissions); 4],
    always: Permissions,
    never: Permissions,
}

impl Layers {
    /// Without any overrides yet.
    pub fn new(always: Permissions, never: Permissions) -> Self {
        Self { always, never, ..Self::default() }
    }

    pub fn add(&mut self, layer: Layer, allow: Permissions, deny: Permissions) {
        let (allowed, denied) = &mut self.overrides[layer as usize];
        *allowed = *allowed | allow;
        *denied = *denied | deny;
    }

    /// Adds a role that the person holds only here. Only what can be set for a channel counts.
    pub fn add_role(&mut self, allow: Permissions, always: Permissions, never: Permissions) {
        self.add(Layer::HeldHere, allow & Permissions::CHANNEL, Permissions::NONE);
        self.always = self.always | (always & Permissions::CHANNEL);
        self.never = self.never | (never & Permissions::CHANNEL);
    }

    /// What no override can deny here.
    pub fn always(&self) -> Permissions {
        self.always & !self.never
    }

    /// What someone may do here whose roles allow `held`.
    pub fn apply(&self, held: Permissions) -> Permissions {
        let result = self.apply_unseen(held);
        if result.contains(Permissions::VIEW_CHANNEL) { result } else { Permissions::NONE }
    }

    /// The same, but without the rule that nothing counts for someone who cannot view it.
    pub fn apply_unseen(&self, held: Permissions) -> Permissions {
        let changed =
            self.overrides.iter().fold(held, |held, (allow, deny)| (held & !*deny) | *allow);
        (changed | self.always) & !self.never
    }

    /// What settles a permission. None when it is up to what the person's roles allow. This looks at one permission alone: without `view_channel`
    /// nothing else counts.
    pub fn decides(&self, permission: Permissions) -> Option<Settled> {
        if self.never.contains(permission) {
            return Some(Settled::Never);
        }
        if self.always.contains(permission) {
            return Some(Settled::Always);
        }
        ORDER.into_iter().rev().find_map(|layer| {
            let (allow, deny) = self.overrides[layer as usize];
            let allowed = allow.contains(permission);
            (allowed || deny.contains(permission)).then_some(Settled::By(layer, allowed))
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Tries every way in which roles and overrides can treat two permissions. The rules here
    /// are written out apart from the code that they check.
    #[test]
    fn the_reason_always_matches_the_decision() {
        let (view, speak) = (Permissions::VIEW_CHANNEL, Permissions::SPEAK);
        // Two bits for the roles, an allow and a deny for each layer and permission, and last an
        // always and a never for each permission. A role held only here denies nothing itself, but
        // nothing depends on that.
        for case in 0..1u32 << 22 {
            let pick = |bit: u32, permission| {
                if case >> bit & 1 == 1 { permission } else { Permissions::NONE }
            };
            let held = pick(0, view) | pick(1, speak);
            let always = pick(18, view) | pick(19, speak);
            let never = pick(20, view) | pick(21, speak);
            let mut layers = Layers::new(always, never);
            for (i, layer) in ORDER.into_iter().enumerate() {
                let bit = 2 + 4 * i as u32;
                let allow = pick(bit, view) | pick(bit + 1, speak);
                layers.add(layer, allow, pick(bit + 2, view) | pick(bit + 3, speak));
            }
            let says = |p| match layers.decides(p) {
                Some(Settled::Never) => false,
                Some(Settled::Always) => true,
                Some(Settled::By(_, allowed)) => allowed,
                None => held.contains(p),
            };
            for p in [view, speak] {
                assert_eq!(never.contains(p), layers.decides(p) == Some(Settled::Never));
                assert!(!always.contains(p) || never.contains(p) || says(p), "{case:b}");
            }
            let result = layers.apply(held);
            assert_eq!(result.contains(view), says(view), "{case:b}");
            assert_eq!(result.contains(speak), says(view) && says(speak), "{case:b}");
        }
    }
}
