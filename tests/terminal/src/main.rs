//! A trial for sharing a terminal as text (#618). Thrown away afterwards.
mod checks;
mod rows;
mod seal;
mod share;
mod term;

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match args.first().map(String::as_str) {
        Some("harmful") => checks::harmful(),
        Some("growth") => checks::growth(&args[1]),
        Some("shell") => checks::shell(),
        Some("child") => checks::child(),
        Some("seal") => checks::sealing(),
        Some("read") => checks::reader(),
        Some("sizes") => checks::sizes(),
        Some("share") => share::run(&args[1..]),
        Some("mark") => share::mark(&args[1..]),
        Some("flood") => share::flood(&args[1..]),
        _ => eprintln!("harmful | growth <kind> | shell | seal | read | sizes | share <seconds> <now|tick> <program...>"),
    }
}
