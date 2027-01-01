//! Runs an add-on. All of this happens in the locked program.

use extension_trial::{
    ADD_ON_MEMORY, LARGEST_ANSWER, Right, Stop,
    wire::{Request, Task},
};
use wasmi::{
    Caller, Config, EnforcedLimits, Engine, Error, Extern, Linker, Memory, Module, Store,
    StoreLimits, StoreLimitsBuilder, TrapCode,
    errors::{ErrorKind, InstantiationError},
};

/// The name under which add-ons find our functions.
const NULL9: &str = "null9";
/// Every add-on may give an answer, so this is no right.
const ANSWER: &str = "answer";
/// How much work an add-on can do. One unit is about one simple step.
const WORK: u64 = 500_000_000;

struct Run {
    given: [Option<Vec<u8>>; Right::ALL.len()],
    answer: Vec<u8>,
    limits: StoreLimits,
}

/// The rights as bytes for [`Task::Look`], or the answer of the add-on for [`Task::Run`].
pub fn answer(request: Request) -> Result<Vec<u8>, Stop> {
    let mut config = Config::default();
    config
        .consume_fuel(true)
        .enforced_limits(EnforcedLimits::strict())
        .wasm_multi_memory(false)
        .wasm_custom_page_sizes(false)
        .wasm_wide_arithmetic(false);
    let engine = Engine::new(&config);
    let module = Module::new(&engine, &request.add_on).map_err(|_| Stop::NotAnAddOn)?;
    let rights = rights(&module)?;
    match request.task {
        Task::Look => Ok(rights.into_iter().map(|right| right as u8).collect()),
        Task::Run => {
            if rights.iter().any(|right| request.given[*right as usize].is_none()) {
                return Err(Stop::AsksForMore);
            }
            run(&engine, &module, request.given)
        }
    }
}

/// What the add-on imports. It has no other way to reach anything outside itself.
fn rights(module: &Module) -> Result<Vec<Right>, Stop> {
    let mut rights = Vec::new();
    for import in module.imports() {
        if import.module() != NULL9 {
            return Err(Stop::AsksForUnknown);
        }
        if import.name() == ANSWER {
            continue;
        }
        let right = Right::ALL.into_iter().find(|right| right.name() == import.name());
        let right = right.ok_or(Stop::AsksForUnknown)?;
        if !rights.contains(&right) {
            rights.push(right);
        }
    }
    Ok(rights)
}

fn run(
    engine: &Engine,
    module: &Module,
    given: [Option<Vec<u8>>; Right::ALL.len()],
) -> Result<Vec<u8>, Stop> {
    let limits = StoreLimitsBuilder::new()
        .memory_size(ADD_ON_MEMORY)
        .table_elements(10_000)
        .tables(10)
        .memories(1)
        .instances(1)
        .trap_on_grow_failure(true)
        .build();
    let mut store = Store::new(engine, Run { given, answer: Vec::new(), limits });
    store.limiter(|run| &mut run.limits);
    store.set_fuel(WORK).map_err(why)?;

    let mut linker = Linker::new(engine);
    for right in Right::ALL {
        let get = move |caller: Caller<'_, Run>, at: u32, room: u32| get(caller, right, at, room);
        linker.func_wrap(NULL9, right.name(), get).map_err(|_| Stop::Broke)?;
    }
    linker.func_wrap(NULL9, ANSWER, give).map_err(|_| Stop::Broke)?;

    let instance = linker.instantiate_and_start(&mut store, module).map_err(why)?;
    let run = instance.get_typed_func::<(), ()>(&store, "run").map_err(|_| Stop::NotAnAddOn)?;
    run.call(&mut store, ()).map_err(why)?;
    Ok(store.into_data().answer)
}

/// Writes the text at `at`, as much of it as fits into `room` bytes, and says how long all of
/// it is.
fn get(mut caller: Caller<'_, Run>, right: Right, at: u32, room: u32) -> Result<u32, Error> {
    let memory = memory(&caller)?;
    let (memory, run) = memory.data_and_store_mut(&mut caller);
    let text = run.given[right as usize].as_deref().unwrap_or_default();
    let size = text.len().min(room as usize);
    let place = memory.get_mut(at as usize..).and_then(|rest| rest.get_mut(..size));
    place.ok_or(TrapCode::MemoryOutOfBounds)?.copy_from_slice(&text[..size]);
    // Both ends check that a text is short enough for this.
    Ok(text.len() as u32)
}

/// Takes the answer. A second one replaces the first.
fn give(mut caller: Caller<'_, Run>, at: u32, size: u32) -> Result<(), Error> {
    if size as usize > LARGEST_ANSWER {
        return Err(Error::host(TooLongAnAnswer));
    }
    let memory = memory(&caller)?;
    let (memory, run) = memory.data_and_store_mut(&mut caller);
    let answer = memory.get(at as usize..).and_then(|rest| rest.get(..size as usize));
    run.answer = answer.ok_or(TrapCode::MemoryOutOfBounds)?.to_vec();
    Ok(())
}

fn memory(caller: &Caller<'_, Run>) -> Result<Memory, Error> {
    let memory = caller.get_export("memory").and_then(Extern::into_memory);
    memory.ok_or_else(|| TrapCode::MemoryOutOfBounds.into())
}

#[derive(Debug)]
struct TooLongAnAnswer;

impl std::fmt::Display for TooLongAnAnswer {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("too long an answer")
    }
}

impl wasmi::errors::HostError for TooLongAnAnswer {}

fn why(error: Error) -> Stop {
    if error.downcast_ref::<TooLongAnAnswer>().is_some() {
        return Stop::BadAnswer;
    }
    match error.as_trap_code() {
        Some(TrapCode::OutOfFuel) => return Stop::TooLong,
        Some(TrapCode::GrowthOperationLimited | TrapCode::OutOfSystemMemory) => {
            return Stop::TooMuchMemory;
        }
        _ => {}
    }
    match error.kind() {
        ErrorKind::Instantiation(
            InstantiationError::FailedToInstantiateMemory(_)
            | InstantiationError::FailedToInstantiateTable(_)
            | InstantiationError::TooManyMemories
            | InstantiationError::TooManyTables,
        ) => Stop::TooMuchMemory,
        _ => Stop::Broke,
    }
}
