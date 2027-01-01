use serde_json::{Value, json};

use super::*;

struct Table {
    game: SecretRoles,
    start: Instant,
    lead: Uuid,
    /// Everyone but whoever leads.
    people: Vec<Uuid>,
}

fn new_game(value: Value) -> Result<Roles> {
    serde_json::from_value::<NewGame>(value).unwrap().check()
}

fn werewolves() -> Roles {
    new_game(json!({
        "roles": [
            { "name": "Werewolf", "count": 2, "know_each_other": true, "picks": true },
            { "name": "Seer", "count": 1, "picks": true },
        ],
        "others": "Villager",
    }))
    .unwrap()
}

impl Table {
    /// Six people have joined.
    fn asking() -> Self {
        let (start, lead) = (Instant::now(), Uuid::new_v4());
        let mut game = SecretRoles::new(lead, werewolves(), start);
        let people: Vec<Uuid> = (0..6).map(|_| Uuid::new_v4()).collect();
        for person in &people {
            assert!(game.join(*person, start).unwrap());
        }
        Self { game, start, lead, people }
    }

    fn dealt() -> Self {
        let mut table = Self::asking();
        table.game.deal(table.lead).unwrap();
        table
    }

    fn at_night() -> Self {
        let mut table = Self::dealt();
        table.game.start_night(table.lead, table.start).unwrap();
        table
    }

    fn at(&self, second: u64) -> Instant {
        self.start + Duration::from_secs(second)
    }

    fn sees(&self, user: Uuid) -> Value {
        serde_json::to_value(self.game.show(user, self.start, false)).unwrap()
    }

    fn with_role(&self, role: usize) -> Vec<Uuid> {
        self.game.dealt.iter().filter(|(_, r)| **r == role).map(|(user, _)| *user).collect()
    }

    fn everyone(&self) -> HashSet<Uuid> {
        self.people.iter().copied().chain([self.lead]).collect()
    }

    fn notice(&mut self, is_leader_there: bool, second: u64) -> bool {
        let mut connected = self.everyone();
        if !is_leader_there {
            connected.remove(&self.lead);
        }
        let now = self.at(second);
        self.game.notice(&connected, now)
    }
}

#[test]
fn roles_are_checked() {
    let role = |name: &str, count: usize| json!({ "name": name, "count": count });
    let check = |roles: Vec<Value>, others: &str| {
        new_game(json!({ "roles": roles, "others": others })).map(|roles| roles.needed())
    };
    assert_eq!(check(vec![role("Spy", 2)], "Agent").unwrap(), 3);
    assert!(check(vec![], "Agent").is_err());
    assert!(check(vec![role("Spy", 0)], "Agent").is_err());
    assert!(check(vec![role("Spy", usize::MAX), role("Mole", 2)], "Agent").is_err());
    assert!(check(vec![role(" ", 1)], "Agent").is_err());
    assert!(check(vec![role(&"a".repeat(31), 1)], "Agent").is_err());
    assert!(check(vec![role("agent", 1)], "Agent").is_err());
    let many = |count| (0..count).map(|n| role(&format!("Role {n}"), 1)).collect::<Vec<_>>();
    assert!(check(many(MOST_ROLES), "Agent").is_ok());
    assert!(check(many(MOST_ROLES + 1), "Agent").is_err());
}

#[test]
fn everyone_gets_one_role_and_the_rest_get_the_last() {
    let table = Table::dealt();
    assert_eq!([0, 1, 2].map(|role| table.with_role(role).len()), [2, 1, 3]);
    assert_eq!(table.game.dealt.len(), 6);
    // Not always the same people.
    let seers: HashSet<usize> = (0..200)
        .map(|_| {
            let table = Table::dealt();
            let seer = table.with_role(1)[0];
            table.people.iter().position(|person| *person == seer).unwrap()
        })
        .collect();
    assert_eq!(seers.len(), 6);
}

#[test]
fn it_waits_for_enough_people_and_then_nobody_joins() {
    let mut table = Table::asking();
    let (lead, people, start) = (table.lead, table.people.clone(), table.start);
    assert!(table.game.join(lead, start).is_err());
    for person in &people[3..] {
        assert!(table.game.leave(*person, start));
    }
    assert!(!table.game.leave(people[3], start));
    assert!(table.game.deal(lead).is_err());
    table.game.join(people[3], start).unwrap();
    assert!(!table.game.join(people[3], start).unwrap());
    assert!(table.game.deal(people[0]).is_err());
    assert!(table.game.start_night(lead, start).is_err());
    assert!(table.game.set_out(lead, people[0], true).is_err());
    table.game.deal(lead).unwrap();
    assert!(table.game.deal(lead).is_err());
    assert!(table.game.join(people[4], start).is_err());
    assert!(table.game.change_roles(lead, werewolves(), start).is_err());
}

#[test]
fn people_see_only_their_own_role_and_those_they_know() {
    let mut table = Table::asking();
    let asked = table.sees(table.lead);
    assert_eq!((&asked["phase"], &asked["needed"]), (&json!("asking"), &json!(4)));
    assert_eq!(asked["people"].as_array().unwrap().len(), 6);
    table.game.deal(table.lead).unwrap();
    let (wolves, seers, villagers) = (table.with_role(0), table.with_role(1), table.with_role(2));

    let wolf = table.sees(wolves[0]);
    assert_eq!(wolf["you"], json!({ "role": 0, "know": [wolves[1]], "picks": true }));
    assert_eq!(table.sees(seers[0])["you"], json!({ "role": 1, "know": [], "picks": true }));
    let villager = table.sees(villagers[0]);
    assert_eq!(villager["you"], json!({ "role": 2, "know": [], "picks": false }));

    // What someone who doesn't play gets is all that a player gets besides `you`.
    let outsider = table.sees(Uuid::new_v4());
    assert_eq!(outsider["you"], Value::Null);
    for person in &table.people {
        let mut seen = table.sees(*person);
        seen.as_object_mut().unwrap().remove("you").unwrap();
        assert_eq!(seen, outsider);
    }
    assert_eq!(
        outsider["roles"],
        json!([
            { "name": "Werewolf", "count": 2 },
            { "name": "Seer", "count": 1 },
            { "name": "Villager" },
        ])
    );
    assert!(outsider.get("all_roles").is_none() && outsider.get("picked").is_none());

    let lead = table.sees(table.lead);
    assert_eq!(lead["all_roles"].as_array().unwrap().len(), 6);
    assert_eq!(lead["roles"][0]["picks"], true);
}

#[test]
fn only_the_group_and_whoever_leads_learn_of_a_pick() {
    let mut table = Table::at_night();
    let (wolves, seer, villagers) = (table.with_role(0), table.with_role(1)[0], table.with_role(2));
    let now = table.start;
    let told = table.game.pick(wolves[0], villagers[0], now).unwrap().unwrap();
    assert_eq!(told, HashSet::from([wolves[0], wolves[1], table.lead]));
    assert!(table.game.pick(wolves[0], villagers[0], now).unwrap().is_none());
    let told = table.game.pick(seer, wolves[0], now).unwrap().unwrap();
    assert_eq!(told, HashSet::from([seer, table.lead]));

    let of_wolf = json!({ "by": wolves[0], "user_id": villagers[0] });
    let of_seer = json!({ "by": seer, "user_id": wolves[0] });
    for wolf in &wolves {
        assert_eq!(table.sees(*wolf)["picked"], json!([of_wolf]));
    }
    assert_eq!(table.sees(seer)["picked"], json!([of_seer]));
    assert_eq!(table.sees(table.lead)["picked"].as_array().unwrap().len(), 2);
    for person in villagers.iter().copied().chain([Uuid::new_v4()]) {
        assert!(table.sees(person).get("picked").is_none());
    }

    // Changing it replaces it.
    table.game.pick(wolves[0], villagers[1], now).unwrap().unwrap();
    assert_eq!(table.sees(wolves[1])["picked"][0]["user_id"], json!(villagers[1]));

    assert!(table.game.pick(villagers[0], wolves[0], now).is_err());
    assert!(table.game.pick(wolves[0], table.lead, now).is_err());
    assert!(table.game.pick(table.lead, wolves[0], now).is_err());

    // They can still be read by day, but not changed. The next night starts empty.
    table.game.end_night(table.lead).unwrap();
    assert!(table.sees(wolves[1]).get("picked").is_some());
    assert!(table.game.pick(wolves[0], villagers[0], now).is_err());
    table.game.start_night(table.lead, now).unwrap();
    assert!(table.sees(table.lead).get("picked").is_none());
    assert_eq!(table.sees(seer)["night"], 2);
}

#[test]
fn the_night_mutes_every_player_alike_and_nobody_else() {
    let mut table = Table::at_night();
    let out = table.with_role(2)[0];
    table.game.set_out(table.lead, out, true).unwrap();
    let now = table.at(299);
    assert!(table.people.iter().all(|person| table.game.mutes(*person, now)));
    assert!(!table.game.mutes(table.lead, now) && !table.game.mutes(Uuid::new_v4(), now));

    // Leaving works at any moment.
    let gone = table.people[0];
    assert!(table.game.leave(gone, now));
    assert!(!table.game.mutes(gone, now));
    table.game.take_out(table.lead, table.people[1], now).unwrap();
    assert!(!table.game.mutes(table.people[1], now));
    assert!(table.game.mutes(table.people[2], now));

    // It is over on time, even if nobody has noticed yet.
    assert!(!table.game.mutes(table.people[2], table.at(300)));
    assert!(table.game.pick(table.with_role(1)[0], table.people[2], table.at(300)).is_err());
    assert!(!table.notice(true, 299));
    assert!(table.notice(true, 300));
    let seen = table.sees(table.people[2]);
    assert_eq!((&seen["phase"], &seen["night_ended"]), (&json!("day"), &json!("time_up")));
    assert!(table.game.end_night(table.lead).is_err());
}

#[test]
fn a_night_ends_thirty_seconds_after_the_leader_is_gone_and_the_game_after_sixty() {
    let mut table = Table::at_night();
    let player = table.people[0];
    assert!(table.notice(false, 10));
    assert!(!table.notice(false, 39));
    assert!(table.game.mutes(player, table.at(39)));
    // Back again, so nothing happens.
    assert!(table.notice(true, 39));
    assert!(!table.notice(true, 100));
    assert!(table.game.mutes(player, table.at(100)));

    assert!(table.notice(false, 101));
    assert!(!table.game.mutes(player, table.at(131)));
    assert!(table.notice(false, 131));
    let seen = serde_json::to_value(table.game.show(player, table.at(131), false)).unwrap();
    assert_eq!((&seen["night_ended"], &seen["kept_seconds"]), (&json!("leader_gone"), &json!(30)));
    assert_eq!(table.game.end(table.at(160)), None);
    assert_eq!(table.game.end(table.at(161)), Some(End::LeaderGone));
}

#[test]
fn a_long_day_does_not_end_the_game_but_asking_does_not_last() {
    let mut table = Table::dealt();
    assert!(!table.notice(true, 5_000));
    assert_eq!(table.game.end(table.at(5_000)), None);
    assert_eq!(table.game.ends_at(table.at(5_000)), table.at(5_600));

    let mut table = Table::asking();
    let late = Uuid::new_v4();
    assert!(table.game.join(late, table.at(599)).is_ok());
    assert_eq!(table.game.end(table.at(1_198)), None);
    assert_eq!(table.game.end(table.at(1_199)), Some(End::TimeUp));
}

#[test]
fn whoever_leaves_the_call_leaves_the_game() {
    let mut table = Table::at_night();
    let (wolves, villagers) = (table.with_role(0), table.with_role(2));
    table.game.pick(wolves[0], villagers[0], table.start).unwrap();
    let mut here = table.everyone();
    assert!(!table.game.follow(&here, table.start));
    here.remove(&villagers[0]);
    assert!(table.game.follow(&here, table.start));
    assert!(!table.game.mutes(villagers[0], table.start));
    // A pick of someone who is gone is no pick.
    assert!(table.sees(table.lead).get("picked").is_none());
    // Coming back does not bring the role back.
    here.insert(villagers[0]);
    assert!(!table.game.follow(&here, table.start));
    assert_eq!(table.sees(villagers[0])["you"], Value::Null);

    assert_eq!(table.game.end(table.start), None);
    table.game.follow(&[table.lead].into(), table.start);
    assert_eq!(table.game.end(table.start), Some(End::Empty));
}

#[test]
fn who_is_out_is_known_to_all_and_picks_nothing() {
    let mut table = Table::at_night();
    let (wolves, villager) = (table.with_role(0), table.with_role(2)[0]);
    let (lead, now) = (table.lead, table.start);
    table.game.pick(wolves[0], villager, now).unwrap();
    assert!(table.game.set_out(wolves[0], wolves[1], true).is_err());
    assert!(table.game.set_out(lead, wolves[0], true).unwrap());
    assert!(!table.game.set_out(lead, wolves[0], true).unwrap());
    let seen = table.sees(Uuid::new_v4());
    assert!(
        seen["people"]
            .as_array()
            .unwrap()
            .contains(&json!({ "user_id": wolves[0], "is_out": true }))
    );
    assert!(table.sees(lead).get("picked").is_none());
    assert_eq!(table.sees(wolves[0])["you"]["picks"], false);
    assert!(table.game.pick(wolves[0], villager, now).is_err());
    assert!(table.game.pick(wolves[1], wolves[0], now).is_err());
    assert!(table.game.set_out(lead, wolves[0], false).unwrap());
    assert!(table.game.pick(wolves[0], villager, now).is_ok());
}

#[test]
fn at_the_end_those_who_played_read_all_roles() {
    let mut table = Table::dealt();
    let left = table.people[0];
    table.game.leave(left, table.start);
    let all = |user: Uuid| {
        let seen = serde_json::to_value(table.game.show(user, table.start, true)).unwrap();
        seen.get("all_roles").map(|all| all.as_array().unwrap().len())
    };
    assert_eq!([left, table.people[1], table.lead].map(all), [Some(6); 3]);
    assert_eq!(all(Uuid::new_v4()), None);
}
