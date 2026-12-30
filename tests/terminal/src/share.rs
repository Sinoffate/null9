//! The whole way: shell, rows, sealing, a passing-on server, viewers.
use crate::{rows::{self, Screen}, seal::Member, term};
use alacritty_terminal::{event_loop::Msg, grid::Dimensions};
use std::{collections::VecDeque, io::Write, net::{TcpListener, TcpStream}, sync::{Arc, Mutex, mpsc}, thread, time::{Duration, Instant, SystemTime}};
use tungstenite::{Message, accept, client};

fn micros() -> u64 { SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).unwrap().as_micros() as u64 }

/// Prints a line with the time, at uneven moments.
pub fn mark(args: &[String]) {
    let seconds: u64 = args[0].parse().unwrap();
    let start = Instant::now();
    let mut n = 0u64;
    while start.elapsed() < Duration::from_secs(seconds) {
        n += 1;
        println!("@{}@ line {n}", micros());
        thread::sleep(Duration::from_micros(130_000 + n * 7919 % 240 * 1000));
    }
}

/// Prints as fast as it can.
pub fn flood(args: &[String]) {
    let seconds: u64 = args[0].parse().unwrap();
    let start = Instant::now();
    let mut out = std::io::stdout().lock();
    let mut n = 0u64;
    while start.elapsed() < Duration::from_secs(seconds) {
        let mut b = String::new();
        for _ in 0..50 {
            n += 1;
            b += &format!("@{}@ \x1b[3{}mCompiling\x1b[0m something-{n} v0.{}.1 (/home/someone/project/something)\r\n", micros(), n % 7 + 1, n % 90);
        }
        if out.write_all(b.as_bytes()).is_err() { break }
    }
}

pub fn run(args: &[String]) {
    let seconds: u64 = args[0].parse().unwrap();
    let at_once = args[1] == "now";
    let program: Vec<&str> = args[3..].iter().map(String::as_str).collect();
    let me = std::env::current_exe().unwrap();
    let program_name = if args[2] == "self" { me.to_str().unwrap() } else { &args[2] };
    let viewers: usize = std::env::var("VIEWERS").ok().and_then(|v| v.parse().ok()).unwrap_or(10);

    // The server: passes on what the first connection sends to all others.
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let address = listener.local_addr().unwrap();
    let outs: Arc<Mutex<Vec<mpsc::SyncSender<Message>>>> = Default::default();
    let to = outs.clone();
    thread::Builder::new().name("server".into()).spawn(move || {
        let (s, _) = listener.accept().unwrap();
        s.set_nodelay(true).unwrap();
        let mut from = accept(s).unwrap();
        for _ in 0..viewers {
            let (s, _) = listener.accept().unwrap();
            s.set_nodelay(true).unwrap();
            let mut ws = accept(s).unwrap();
            let (tx, rx) = mpsc::sync_channel::<Message>(64);
            to.lock().unwrap().push(tx);
            thread::Builder::new().name("server".into()).spawn(move || for m in rx { if ws.send(m).is_err() { break } }).unwrap();
        }
        while let Ok(m) = from.read() { for o in to.lock().unwrap().iter() { let _ = o.try_send(m.clone()); } }
        to.lock().unwrap().clear();
    }).unwrap();
    let connect = || {
        let s = TcpStream::connect(address).unwrap();
        s.set_nodelay(true).unwrap();
        client(format!("ws://{address}/"), s).unwrap().0
    };
    let mut up = connect();
    let mut sharer = Member::create();
    let (members, _) = sharer.add(viewers, 0);
    let ages: Arc<Mutex<Vec<u64>>> = Default::default();
    let mut reading = vec![];
    for mut member in members {
        let mut ws = connect();
        let ages = ages.clone();
        reading.push(thread::Builder::new().name("viewer".into()).spawn(move || {
            let mut last = 0;
            while let Ok(m) = ws.read() {
                if !m.is_binary() { continue }
                let Some(text) = member.open(&m.into_data()).unwrap() else { continue };
                let (_, rows, gone) = rows::read(&text).expect("a good message");
                let now = micros();
                // Each time that was not seen before counts for a slow program, the newest for a fast one.
                let mut times: Vec<u64> = rows.iter().map(|r| &r.1).chain(&gone)
                    .filter_map(|r| r.split('@').nth(1)?.parse().ok()).filter(|t| *t > last).collect();
                times.sort();
                if times.len() > 20 { times = times.split_off(times.len() - 1) }
                if let Some(t) = times.last() { last = *t }
                ages.lock().unwrap().extend(times.iter().map(|t| now.saturating_sub(*t)));
            }
        }).unwrap());
    }
    while outs.lock().unwrap().len() < viewers { thread::sleep(Duration::from_millis(5)) }

    const HISTORY: usize = 200;
    let (cols, lines) = (120, 40);
    let shell = term::start(Some((program_name, &program)), cols, lines, HISTORY).unwrap();
    let start = Instant::now();
    let tick = Duration::from_millis(100);
    let (mut before, mut last_sent, mut last_whole): (Option<Screen>, Instant, Instant) = (None, start - tick, start);
    let mut waiting: VecDeque<rows::Row> = VecDeque::new();
    let (mut number, mut plain, mut filled, mut sealed, mut largest, mut missing) = (0u32, 0, 0, 0, 0, 0usize);
    let (mut gaps, mut sent_at) = (vec![], Instant::now());
    let (mut work, mut lock) = (Duration::ZERO, vec![]);
    let limit: f64 = std::env::var("KB").ok().and_then(|v| v.parse::<f64>().ok()).unwrap_or(30.0) * 1024.0;
    let mut tokens = limit * 4.0;
    let mut filled_up = Instant::now();
    let mut second = vec![0usize; seconds as usize + 1];
    while start.elapsed() < Duration::from_secs(seconds) {
        // "now" sends a change at once if nothing went out for 100 ms, "tick" on a fixed beat.
        thread::sleep(if at_once { Duration::from_millis(5) } else { tick.saturating_sub(last_sent.elapsed()) });
        if last_sent.elapsed() < tick { continue }
        if !at_once { last_sent = Instant::now() }
        let t = Instant::now();
        let (now, left) = {
            let mut term = shell.term.lock();
            lock.push(t.elapsed().as_micros() as u64);
            let left = term.grid().history_size();
            if left >= HISTORY { missing += 1 }
            let lines: Vec<_> = (1..=left as i32).rev().map(|l| rows::row(&term, -l)).collect();
            term.grid_mut().clear_history();
            (rows::screen(&term), lines)
        };
        waiting.extend(left);
        while waiting.len() > HISTORY { waiting.pop_front(); }
        let whole = last_whole.elapsed() > Duration::from_secs(5);
        let changed = before.as_ref().is_none_or(|b| b.rows != now.rows || b.cursor != now.cursor);
        tokens = (tokens + limit * filled_up.elapsed().as_secs_f64()).min(limit * 4.0);
        filled_up = Instant::now();
        if !changed || tokens < 0.0 { work += t.elapsed(); continue }
        number += 1;
        let base = rows::message(number, &now, if whole { None } else { before.as_ref() }, &[]).len();
        // Lines that left fill what is free up to 16 KB, the newest first.
        // Less when much was sent already, so that the screen itself stays fresh.
        let mut room = if tokens > limit * 2.0 { 16384usize } else if base <= 1024 { 1024 } else { 4096 }.saturating_sub(base);
        let mut from = waiting.len();
        while from > 0 && waiting[from - 1].len() + 4 <= room { from -= 1; room -= waiting[from].len() + 4 }
        let gone: Vec<_> = waiting.drain(..).skip(from).collect();
        let m = rows::message(number, &now, if whole { None } else { before.as_ref() }, &gone);
        plain += m.len();
        let Some(m) = rows::fill(m) else { println!("too large"); continue };
        filled += m.len();
        largest = largest.max(m.len());
        let s = sharer.seal(&m);
        sealed += s.len();
        tokens -= s.len() as f64;
        second[start.elapsed().as_secs() as usize] += s.len();
        up.send(Message::binary(s)).unwrap();
        gaps.push(sent_at.elapsed().as_micros() as u64);
        sent_at = Instant::now();
        last_sent = sent_at;
        if whole { last_whole = last_sent }
        before = Some(now);
        work += t.elapsed();
    }
    #[cfg(target_os = "linux")]
    cpu(seconds);
    let _ = shell.to.send(Msg::Shutdown);
    let _ = up.close(None);
    let _ = up.flush();
    drop(up);
    thread::sleep(Duration::from_millis(500));
    let s = seconds as f64;
    println!("{number} messages, {:.1} a second; rows {:.1} KB/s, filled {:.1} KB/s, sealed {:.1} KB/s, to {viewers} viewers {:.1} KB/s", number as f64 / s, plain as f64 / s / 1024., filled as f64 / s / 1024., sealed as f64 / s / 1024., (sealed * viewers) as f64 / s / 1024.);
    println!("largest message {largest}, busiest second {} KB, own work {:.2}% of one core, looks with more than {HISTORY} lines gone: {missing}", second.iter().max().unwrap() >> 10, work.as_secs_f64() / s * 100.);
    percent("between two messages, ms", &mut gaps);
    percent("wait for the library's lock, ms", &mut lock);
    percent("printed until read by a viewer, ms", &mut ages.lock().unwrap());
}

fn percent(name: &str, v: &mut Vec<u64>) {
    v.sort();
    if v.is_empty() { println!("{name}: none"); return }
    let at = |p: f64| v[((v.len() - 1) as f64 * p) as usize] as f64 / 1000.;
    println!("{name}: median {:.1}, 95% {:.1}, 99% {:.1}, most {:.1} ({} values)", at(0.5), at(0.95), at(0.99), at(1.0), v.len());
}

#[cfg(target_os = "linux")]
fn cpu(seconds: u64) {
    let mut all = std::collections::BTreeMap::<String, u64>::new();
    for t in std::fs::read_dir("/proc/self/task").unwrap().flatten() {
        let s = std::fs::read_to_string(t.path().join("stat")).unwrap_or_default();
        let Some((name, rest)) = s.split_once('(').and_then(|s| s.1.rsplit_once(") ")) else { continue };
        let f: Vec<u64> = rest.split(' ').skip(11).take(2).filter_map(|n| n.parse().ok()).collect();
        *all.entry(name.into()).or_default() += f.iter().sum::<u64>();
    }
    for (n, t) in all { println!("processor, {n}: {:.1}% of one core", t as f64 / seconds as f64) }
}
