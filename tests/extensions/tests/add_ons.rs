//! What add-ons can do, and how they are stopped. They are written as text, and the tests turn
//! them into WebAssembly.

use std::time::{Duration, Instant};

use extension_trial::{
    LARGEST_ADD_ON, LARGEST_ANSWER, LARGEST_TEXT, Right, Stop,
    launch::{Given, Launcher},
};

const SHOUT: &str = include_str!("shout.wat");

fn launcher() -> Launcher {
    Launcher::new(env!("CARGO_BIN_EXE_null9-extension"))
}

fn wasm(text: &str) -> Vec<u8> {
    wat::parse_str(text).unwrap()
}

fn typed(text: &str) -> Given<'_> {
    Given { typed: Some(text), ..Given::default() }
}

/// Runs an add-on that has `inside` next to one page of memory.
fn run(inside: &str) -> Result<String, Stop> {
    let text = format!(
        r#"(module
            (import "null9" "answer" (func $answer (param i32 i32)))
            (memory (export "memory") 1)
            {inside})"#
    );
    launcher().run(&wasm(&text), Given::default())
}

/// Runs an add-on that answers with `bytes`.
fn answer(bytes: &[u8]) -> Result<String, Stop> {
    let data: String = bytes.iter().map(|byte| format!("\\{byte:02x}")).collect();
    let size = bytes.len();
    run(&format!(
        r#"(data (i32.const 0) "{data}")
        (func (export "run") (call $answer (i32.const 0) (i32.const {size})))"#
    ))
}

#[test]
fn it_gets_text_and_gives_text() {
    let shout = wasm(SHOUT);
    assert_eq!(launcher().run(&shout, typed("hello, wörld 🎉")).unwrap(), "HELLO, WöRLD 🎉");
    assert_eq!(launcher().run(&shout, typed("")).unwrap(), "");
}

#[test]
fn it_gets_the_words_of_a_message() {
    let quote = wasm(&SHOUT.replace("typed_text", "message_text"));
    let given = Given { typed: None, message: Some("who said that?") };
    assert_eq!(launcher().run(&quote, given).unwrap(), "WHO SAID THAT?");
}

#[test]
fn long_text_is_cut_between_letters() {
    let echo = wasm(
        r#"(module
            (import "null9" "typed_text" (func $typed (param i32 i32) (result i32)))
            (import "null9" "answer" (func $answer (param i32 i32)))
            (memory (export "memory") 2)
            (func (export "run") (local $size i32)
                (local.set $size (call $typed (i32.const 0) (i32.const 131072)))
                (call $answer
                    (i32.sub (local.get $size) (i32.const 5)) (i32.const 5))))"#,
    );
    // One byte, then letters of two bytes, so that the limit falls inside of one.
    let long = format!("a{}", "é".repeat(LARGEST_TEXT));
    assert_eq!(launcher().run(&echo, typed(&long)), Err(Stop::BadAnswer));
    let long = "a".repeat(LARGEST_TEXT + 1);
    assert_eq!(launcher().run(&echo, typed(&long)).unwrap(), "aaaaa");
}

#[test]
fn the_rights_come_from_the_add_on() {
    let look = |text: &str| launcher().look(&wasm(text));
    assert_eq!(look(SHOUT).unwrap(), [Right::TypedText]);
    assert_eq!(look("(module)").unwrap(), []);
    let both = r#"(module
        (import "null9" "message_text" (func (param i32 i32) (result i32)))
        (import "null9" "typed_text" (func (param i32 i32) (result i32)))
        (import "null9" "typed_text" (func (param i32 i32) (result i32))))"#;
    assert_eq!(look(both).unwrap(), [Right::MessageText, Right::TypedText]);
}

#[test]
fn what_is_not_on_the_list_is_refused() {
    for (module, name) in [
        ("null9", "keys"),
        ("null9", "microphone"),
        ("null9", "Typed_text"),
        ("wasi_snapshot_preview1", "fd_write"),
        ("", ""),
    ] {
        // It runs nothing of it, not even a loop at its start.
        let add_on = wasm(&format!(
            r#"(module
                (import "{module}" "{name}" (func))
                (func $start (loop (br 0)))
                (start $start)
                (func (export "run")))"#
        ));
        assert_eq!(launcher().look(&add_on), Err(Stop::AsksForUnknown), "{module} {name}");
        assert_eq!(launcher().run(&add_on, Given::default()), Err(Stop::AsksForUnknown));
    }
    // Something else under a name that is on the list.
    let memory = wasm(r#"(module (import "null9" "typed_text" (memory 1)) (func (export "run")))"#);
    assert_eq!(launcher().run(&memory, typed("")), Err(Stop::Broke));
}

#[test]
fn a_right_that_was_not_given_is_refused() {
    let shout = wasm(SHOUT);
    assert_eq!(launcher().run(&shout, Given::default()), Err(Stop::AsksForMore));
    let only_message = Given { typed: None, message: Some("private") };
    assert_eq!(launcher().run(&shout, only_message), Err(Stop::AsksForMore));
}

#[test]
fn endless_loops_are_stopped() {
    let start = Instant::now();
    assert_eq!(run(r#"(func (export "run") (loop (br 0)))"#), Err(Stop::TooLong));
    // Before it is even asked to run.
    let at_start = r#"(func $s (loop (br 0))) (start $s) (func (export "run"))"#;
    assert_eq!(run(at_start), Err(Stop::TooLong));
    // Work that takes the engine long for each step.
    let fill = r#"(func (export "run") (loop
        (memory.fill (i32.const 0) (i32.const 1) (i32.const 65536)) (br 0)))"#;
    assert_eq!(run(fill), Err(Stop::TooLong));
    let ask = r#"(func (export "run") (loop
        (call $answer (i32.const 0) (i32.const 16384)) (br 0)))"#;
    assert_eq!(run(ask), Err(Stop::TooLong));
    assert!(start.elapsed() < Duration::from_secs(25));
}

#[test]
fn too_much_memory_is_stopped() {
    let grow = r#"(func (export "run") (loop
        (drop (memory.grow (i32.const 1))) (br 0)))"#;
    assert_eq!(run(grow), Err(Stop::TooMuchMemory));
    let table = r#"(table $t 1 funcref) (func (export "run") (loop
        (drop (table.grow $t (ref.null func) (i32.const 1000))) (br 0)))"#;
    assert_eq!(run(table), Err(Stop::TooMuchMemory));
    let large = wasm(r#"(module (memory (export "memory") 1000) (func (export "run")))"#);
    assert_eq!(launcher().run(&large, Given::default()), Err(Stop::TooMuchMemory));
}

#[test]
fn mistakes_end_only_the_run() {
    for inside in [
        r#"(func (export "run") unreachable)"#,
        r#"(func $f (export "run") (call $f))"#,
        r#"(func (export "run") (drop (i32.div_u (i32.const 1) (i32.const 0))))"#,
        r#"(func (export "run") (drop (i32.load (i32.const 65536))))"#,
        r#"(func (export "run") (call $answer (i32.const 65530) (i32.const 10)))"#,
        r#"(func (export "run") (call $answer (i32.const -1) (i32.const 10)))"#,
    ] {
        assert_eq!(run(inside), Err(Stop::Broke), "{inside}");
    }
}

#[test]
fn what_is_no_add_on_is_refused() {
    let no_run = wasm("(module)");
    assert_eq!(launcher().run(&no_run, Given::default()), Err(Stop::NotAnAddOn));
    let shout = wasm(SHOUT);
    let half = &shout[..shout.len() / 2];
    // The text form counts as damaged too.
    for bytes in [b"".as_slice(), b"\0asm", SHOUT.as_bytes(), half] {
        assert_eq!(launcher().look(bytes), Err(Stop::NotAnAddOn));
    }
    assert_eq!(launcher().look(&vec![0; LARGEST_ADD_ON + 1]), Err(Stop::NotAnAddOn));
}

/// Damages one byte after the other. Whatever comes out, the launcher gets a clear end.
#[test]
fn damaged_add_ons_do_no_harm() {
    let shout = wasm(SHOUT);
    for place in 0..shout.len() {
        let mut damaged = shout.clone();
        damaged[place] ^= 0x55;
        let end = launcher().run(&damaged, typed("a"));
        assert!(!matches!(end, Err(Stop::NotLocked | Stop::Ended)), "{place}: {end:?}");
    }
}

#[test]
fn only_plain_text_comes_back() {
    assert_eq!(answer("Two\nlines 👩‍🚀".as_bytes()).unwrap(), "Two\nlines 👩‍🚀");
    for bad in
        ["\u{1b}[31mred", "a\0b", "a\rb", "a\u{202E}b", "a\u{200B}b", "\u{FEFF}", "a\u{13430}b"]
    {
        assert_eq!(answer(bad.as_bytes()), Err(Stop::BadAnswer), "{bad:?}");
    }
    assert_eq!(answer(b"\xff\xfe"), Err(Stop::BadAnswer));
    let long = LARGEST_ANSWER + 1;
    let long = format!(r#"(func (export "run") (call $answer (i32.const 0) (i32.const {long})))"#);
    assert_eq!(run(&long), Err(Stop::BadAnswer));
}

#[test]
fn each_run_starts_fresh() {
    // It adds one to a number in its memory and answers with it.
    let count = r#"(data (i32.const 0) "0")
        (func (export "run")
            (i32.store8 (i32.const 0) (i32.add (i32.load8_u (i32.const 0)) (i32.const 1)))
            (call $answer (i32.const 0) (i32.const 1)))"#;
    assert_eq!(run(count).unwrap(), "1");
    assert_eq!(run(count).unwrap(), "1");
}

#[test]
fn without_the_program_nothing_runs() {
    let nowhere = Launcher::new("/nowhere/null9-extension");
    assert_eq!(nowhere.look(&wasm(SHOUT)), Err(Stop::NotLocked));
}
