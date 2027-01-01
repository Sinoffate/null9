//! Who meets whom in a tournament, worked out from the number of entrants alone. So only the
//! results have to be stored.

/// Who takes one side of a match. Entrants and matches are numbered from 0.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Source {
    Entrant(usize),
    WinnerOf(usize),
}

#[derive(Debug, PartialEq)]
pub struct Match {
    /// Counts from 0, in the order they are played.
    pub round: usize,
    /// Its place in the round. A knockout leaves out those of entrants without an opponent.
    pub place: usize,
    pub sides: [Source; 2],
}

/// The loser is out. Entrants are in order of strength: the first ones go on without playing
/// when there are too few for a full round, and the first two can only meet in the final.
pub fn knockout(entrants: usize) -> Vec<Match> {
    // Each time, the weakest half joins opposite the strongest, the weakest facing the first.
    let mut order = vec![0];
    while order.len() < entrants {
        let last = order.len() * 2 - 1;
        order = order.into_iter().flat_map(|e| [e, last - e]).collect();
    }
    let mut matches = Vec::new();
    let mut left: Vec<Option<Source>> =
        order.into_iter().map(|e| (e < entrants).then_some(Source::Entrant(e))).collect();
    for round in 0.. {
        if left.len() < 2 {
            break;
        }
        let pairs = left.chunks(2).enumerate().map(|(place, pair)| match pair {
            &[Some(a), Some(b)] => {
                matches.push(Match { round, place, sides: [a, b] });
                Some(Source::WinnerOf(matches.len() - 1))
            }
            pair => pair.iter().copied().flatten().next(),
        });
        left = pairs.collect();
    }
    matches
}

/// Everyone plays everyone once. In each round, everyone plays at most once.
pub fn everyone(entrants: usize) -> Vec<Match> {
    // The first one stays where they are, and the others move one seat around the table each
    // round. With an odd number, whoever sits opposite the empty seat waits.
    let seats = entrants.next_multiple_of(2);
    let mut matches = Vec::new();
    for round in 0..seats.saturating_sub(1) {
        let at = |seat: usize| if seat == 0 { 0 } else { 1 + (seat - 1 + round) % (seats - 1) };
        let pairs = (0..seats / 2).map(|seat| (at(seat), at(seats - 1 - seat)));
        for (place, (a, b)) in pairs.filter(|(a, b)| *a.max(b) < entrants).enumerate() {
            matches.push(Match { round, place, sides: [Source::Entrant(a), Source::Entrant(b)] });
        }
    }
    matches
}

#[cfg(test)]
mod tests {
    use std::collections::HashSet;

    use super::*;

    /// Plays all matches, and returns who won the last one and how often each has lost.
    fn play(
        matches: &[Match],
        entrants: usize,
        wins: impl Fn(usize, usize) -> bool,
    ) -> (usize, Vec<usize>) {
        let mut winners = Vec::new();
        let mut losses = vec![0; entrants];
        for m in matches {
            let [a, b] = m.sides.map(|side| match side {
                Source::Entrant(e) => e,
                // Fails for a match that comes later.
                Source::WinnerOf(n) => winners[n],
            });
            assert_ne!(a, b);
            let (winner, loser) = if wins(a, b) { (a, b) } else { (b, a) };
            winners.push(winner);
            losses[loser] += 1;
        }
        (*winners.last().unwrap(), losses)
    }

    #[test]
    fn a_knockout_works_for_every_number() {
        for n in 2..=32 {
            let matches = knockout(n);
            assert_eq!(matches.len(), n - 1, "{n}");
            // Whoever is stronger, everyone but the winner loses exactly once.
            for favourite in 0..n {
                let (winner, losses) =
                    play(&matches, n, |a, b| (a + n - favourite) % n < (b + n - favourite) % n);
                assert_eq!(winner, favourite, "{n}");
                assert!((0..n).all(|e| losses[e] == usize::from(e != winner)), "{n}: {losses:?}");
            }
            // Every winner goes on to one match, in the next round, at the place that a drawing
            // of the bracket has for them.
            let rounds = n.next_power_of_two().ilog2() as usize;
            for (number, m) in matches.iter().enumerate() {
                let next: Vec<_> = matches
                    .iter()
                    .filter_map(|next| {
                        let side =
                            next.sides.iter().position(|s| *s == Source::WinnerOf(number))?;
                        Some((next.round, next.place * 2 + side))
                    })
                    .collect();
                let is_final = number == n - 2;
                let expected = if is_final { vec![] } else { vec![(m.round + 1, m.place)] };
                assert_eq!(next, expected, "{n}: match {number}");
                assert_eq!(is_final, m.round == rounds - 1, "{n}");
                assert!(m.place < 1 << (rounds - 1 - m.round), "{n}: match {number}");
            }
        }
    }

    #[test]
    fn the_strongest_meet_last_and_skip_the_first_round() {
        for n in 3..=32usize {
            let matches = knockout(n);
            let free = n.next_power_of_two() - n;
            for m in &matches {
                for side in m.sides {
                    if let Source::Entrant(e) = side {
                        assert_eq!(m.round, usize::from(e < free), "{n}: entrant {e}");
                    }
                }
            }
            let (_, losses) = play(&matches[..n - 2], n, |a, b| a < b);
            assert_eq!((losses[0], losses[1]), (0, 0), "{n}: both reach the final");
        }
    }

    #[test]
    fn a_table_works_for_every_number() {
        for n in 2..=32 {
            let matches = everyone(n);
            let mut met = HashSet::new();
            let mut busy = HashSet::new();
            let mut seen = HashSet::new();
            let mut last = 0;
            for m in &matches {
                let [Source::Entrant(a), Source::Entrant(b)] = m.sides else {
                    panic!("nobody has to win to play")
                };
                assert!(a < n && b < n && a != b, "{n}: {m:?}");
                assert!(met.insert((a.min(b), a.max(b))), "{n}: they met before");
                assert!(busy.insert((m.round, a)) && busy.insert((m.round, b)), "{n}: {m:?}");
                assert!(seen.insert((m.round, m.place)), "{n}: {m:?}");
                assert!(m.round >= last, "{n}: rounds in order");
                last = m.round;
            }
            assert_eq!(met.len(), n * (n - 1) / 2, "{n}");
            assert_eq!(
                last + 1,
                if n % 2 == 0 { n - 1 } else { n },
                "{n}: as few rounds as it takes"
            );
        }
    }
}
