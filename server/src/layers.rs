//! The order in which overrides change what someone's roles allow.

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
    Person,
}

const ORDER: [Layer; 3] = [Layer::Everyone, Layer::Roles, Layer::Person];

/// All the overrides that apply to one person in one channel or group.
#[derive(Clone, Copy, Default)]
pub struct Layers([(Permissions, Permissions); 3]);

impl Layers {
    pub fn add(&mut self, layer: Layer, allow: Permissions, deny: Permissions) {
        let (allowed, denied) = &mut self.0[layer as usize];
        *allowed = *allowed | allow;
        *denied = *denied | deny;
    }

    /// What someone may do here whose roles allow `held`.
    pub fn apply(&self, held: Permissions) -> Permissions {
        let result = self.apply_unseen(held);
        if result.contains(Permissions::VIEW_CHANNEL) { result } else { Permissions::NONE }
    }

    /// The same, but without the rule that nothing counts for someone who cannot view it.
    pub fn apply_unseen(&self, held: Permissions) -> Permissions {
        self.0.iter().fold(held, |held, (allow, deny)| (held & !*deny) | *allow)
    }

    /// The layer that settles a permission, and whether it allows it. None when it is up
    /// to the person's roles. This looks at one permission alone: without `view_channel`
    /// nothing else counts.
    pub fn decides(&self, permission: Permissions) -> Option<(Layer, bool)> {
        ORDER.into_iter().rev().find_map(|layer| {
            let (allow, deny) = self.0[layer as usize];
            let allowed = allow.contains(permission);
            (allowed || deny.contains(permission)).then_some((layer, allowed))
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Tries every way in which roles and overrides can treat two permissions.
    #[test]
    fn the_reason_always_matches_the_decision() {
        let (view, speak) = (Permissions::VIEW_CHANNEL, Permissions::SPEAK);
        // Two bits for the roles, then an allow and a deny for each layer and permission.
        for case in 0..1u32 << 14 {
            let pick = |bit: u32, permission| {
                if case >> bit & 1 == 1 { permission } else { Permissions::NONE }
            };
            let held = pick(0, view) | pick(1, speak);
            let mut layers = Layers::default();
            for (i, layer) in ORDER.into_iter().enumerate() {
                let bit = 2 + 4 * i as u32;
                let allow = pick(bit, view) | pick(bit + 1, speak);
                layers.add(layer, allow, pick(bit + 2, view) | pick(bit + 3, speak));
            }
            let says = |p| layers.decides(p).map_or(held.contains(p), |(_, allowed)| allowed);
            let result = layers.apply(held);
            assert_eq!(result.contains(view), says(view), "{case:b}");
            assert_eq!(result.contains(speak), says(view) && says(speak), "{case:b}");
        }
    }
}
