//! The arithmetic of shared costs. All amounts are whole numbers of the smallest unit.

use serde::Serialize;
use time::{Date, Month};
use uuid::Uuid;

/// Splits an amount evenly. What is left over goes to whoever paid. If they have no part in it,
/// the first people take one unit more each.
pub fn split(amount: i64, people: &[Uuid], paid_by: Uuid) -> Vec<i64> {
    let count = people.len() as i64;
    let (each, left) = (amount / count, amount % count);
    let payer = people.iter().position(|person| *person == paid_by);
    let extra = |at: usize| match payer {
        Some(payer) if payer == at => left,
        Some(_) => 0,
        None => i64::from((at as i64) < left),
    };
    (0..people.len()).map(|at| each + extra(at)).collect()
}

/// Money that someone should give to someone else, so that all is even.
#[derive(Debug, PartialEq, Serialize)]
pub struct Transfer {
    from: Uuid,
    to: Uuid,
    amount: i64,
}

/// How to get even with as few payments as possible. The balances add up to 0, and above 0
/// means that someone gets money.
///
/// A group of people whose balances add up to 0 gets even with one payment fewer than it has
/// people. So the most such groups give the fewest payments. This looks at every choice of
/// people, which takes a few milliseconds for the 15 that a list can have.
pub fn transfers(balances: &[(Uuid, i64)]) -> Vec<Transfer> {
    let open: Vec<(Uuid, i64)> =
        balances.iter().copied().filter(|(_, balance)| *balance != 0).collect();
    let choices = 1_usize << open.len();
    let mut sums = vec![0_i64; choices];
    // How many groups at most are even in the order that leads to each choice.
    let mut groups = vec![0_u8; choices];
    let members = |choice: usize| (0..open.len()).filter(move |at| choice >> at & 1 == 1);
    for choice in 1..choices {
        let first = choice.trailing_zeros() as usize;
        sums[choice] = sums[choice & (choice - 1)] + open[first].1;
        let before = members(choice).map(|at| groups[choice ^ 1 << at]).max().unwrap_or(0);
        groups[choice] = before + u8::from(sums[choice] == 0);
    }

    let mut transfers = Vec::new();
    let mut group = Vec::new();
    let mut choice = choices - 1;
    while choice != 0 {
        let best = groups[choice] - u8::from(sums[choice] == 0);
        let Some(last) = members(choice).find(|at| groups[choice ^ 1 << at] == best) else { break };
        group.push(open[last]);
        choice ^= 1 << last;
        if sums[choice] == 0 {
            settle(std::mem::take(&mut group), &mut transfers);
        }
    }
    transfers
}

/// Gets one group even. Each payment but the last makes one person even, the last one two.
fn settle(mut group: Vec<(Uuid, i64)>, transfers: &mut Vec<Transfer>) {
    loop {
        let highest = (0..group.len()).max_by_key(|at| group[*at].1);
        let lowest = (0..group.len()).min_by_key(|at| group[*at].1);
        let (Some(to), Some(from)) = (highest, lowest) else { return };
        let amount = group[to].1.min(-group[from].1);
        if amount <= 0 {
            return;
        }
        group[to].1 -= amount;
        group[from].1 += amount;
        transfers.push(Transfer { from: group[from].0, to: group[to].0, amount });
    }
}

/// The same day of the next month, or its last day if that is earlier.
pub fn a_month_later(date: Date, day: u8) -> Date {
    let month = date.month().next();
    let year = date.year() + i32::from(month == Month::January);
    let day = day.min(month.length(year));
    Date::from_calendar_date(year, month, day).unwrap_or(date)
}

/// The first time that something from `date` comes again after today.
pub fn next_after(date: Date, today: Date) -> Date {
    let mut next = a_month_later(date, date.day());
    while next <= today {
        next = a_month_later(next, date.day());
    }
    next
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::tasks;

    fn people(count: u128) -> Vec<Uuid> {
        (1..=count).map(Uuid::from_u128).collect()
    }

    #[test]
    fn parts_add_up_to_the_whole() {
        for count in 1..=15 {
            let all = people(count);
            for amount in [1, 2, 7, 100, 1000, 999_999_999] {
                for payer in [all[0], *all.last().unwrap(), Uuid::from_u128(99)] {
                    let parts = split(amount, &all, payer);
                    assert_eq!(parts.iter().sum::<i64>(), amount);
                    assert!(parts.iter().all(|part| *part >= 0));
                }
            }
        }
        let all = people(3);
        assert_eq!(split(1000, &all, all[1]), [333, 334, 333]);
        assert_eq!(split(1001, &all, all[1]), [333, 335, 333]);
        assert_eq!(split(1001, &all, Uuid::from_u128(9)), [334, 334, 333]);
        assert_eq!(split(1, &all, Uuid::from_u128(9)), [1, 0, 0]);
    }

    /// Makes the payments, checks that all is even then, and returns how many there were.
    fn even_after(balances: &[i64]) -> usize {
        let mut open: Vec<_> = people(15).into_iter().zip(balances.iter().copied()).collect();
        let transfers = transfers(&open);
        for transfer in &transfers {
            assert!(transfer.amount > 0);
            for (person, balance) in &mut open {
                if *person == transfer.from {
                    *balance += transfer.amount;
                } else if *person == transfer.to {
                    *balance -= transfer.amount;
                }
            }
        }
        assert!(open.iter().all(|(_, balance)| *balance == 0), "{balances:?}: {transfers:?}");
        transfers.len()
    }

    #[test]
    fn as_few_payments_as_possible() {
        assert_eq!(even_after(&[]), 0);
        assert_eq!(even_after(&[0, 0]), 0);
        assert_eq!(even_after(&[5, -5]), 1);
        assert_eq!(even_after(&[10, -4, -6]), 2);
        // Paying the largest sums first would take four here.
        assert_eq!(even_after(&[6, 3, -4, -2, -3]), 3);
        assert_eq!(even_after(&[9, -9, 7, -7, 0, 1, -1]), 3);
        let many = [14, 13, 12, 11, 10, 9, 8, -14, -13, -12, -11, -10, -9, -1, -7];
        assert_eq!(even_after(&many), 8);
        assert_eq!(even_after(&[14, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1]), 14);
    }

    fn day(value: &str) -> Date {
        tasks::day(value).unwrap()
    }

    #[test]
    fn a_month_later_is_the_same_day_or_the_last_one() {
        assert_eq!(a_month_later(day("2027-01-31"), 31), day("2027-02-28"));
        assert_eq!(a_month_later(day("2027-02-28"), 31), day("2027-03-31"));
        assert_eq!(a_month_later(day("2027-12-05"), 5), day("2028-01-05"));
        assert_eq!(next_after(day("2027-01-31"), day("2027-01-31")), day("2027-02-28"));
        assert_eq!(next_after(day("2026-10-31"), day("2027-02-28")), day("2027-03-31"));
    }
}
