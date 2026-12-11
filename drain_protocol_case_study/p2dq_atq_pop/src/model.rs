#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Pc { Observe, Pop, Use, Done }

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Bad { None, NullDereference }

#[derive(Clone, Copy)]
struct State {
    pc: [Pc; 2],
    queued: u8,
    got_task: [bool; 2],
    bad: Bad,
}

fn step(mut s: State, who: usize, checked: bool) -> State {
    match s.pc[who] {
        Pc::Observe => {
            // The source enters the branch only when this unlocked read is > 0.
            s.pc[who] = if s.queued > 0 { Pc::Pop } else { Pc::Done };
        }
        Pc::Pop => {
            // The successful pop is atomic with its internal empty check. Another
            // consumer can have emptied the ATQ since our external observation.
            s.got_task[who] = s.queued > 0;
            if s.queued > 0 { s.queued -= 1; }
            s.pc[who] = Pc::Use;
        }
        Pc::Use => {
            if !s.got_task[who] {
                if checked {
                    // Proposed guard: a null pop has no task to lose; stop this arm.
                    s.pc[who] = Pc::Done;
                } else {
                    s.bad = Bad::NullDereference;
                    s.pc[who] = Pc::Done;
                }
            } else {
                s.pc[who] = Pc::Done;
            }
        }
        Pc::Done => {}
    }
    s
}

fn explore(s: State, checked: bool, depth: usize, schedules: &mut u64, bad: &mut u64) {
    if depth > 8 { return; }
    if s.pc.iter().all(|pc| *pc == Pc::Done) {
        *schedules += 1;
        if s.bad != Bad::None { *bad += 1; }
        return;
    }
    for who in 0..2 {
        if s.pc[who] != Pc::Done {
            explore(step(s, who, checked), checked, depth + 1, schedules, bad);
        }
    }
}

fn run(checked: bool) -> (u64, u64) {
    let initial = State {
        pc: [Pc::Observe; 2], queued: 1, got_task: [false; 2], bad: Bad::None,
    };
    let (mut schedules, mut bad) = (0, 0);
    explore(initial, checked, 0, &mut schedules, &mut bad);
    (schedules, bad)
}

fn main() {
    let source = run(false);
    let guarded = run(true);
    println!("source check-pop-use: schedules={} null_dereference={}", source.0, source.1);
    println!("null-guard control: schedules={} null_dereference={}", guarded.0, guarded.1);
    assert!(source.1 > 0);
    assert_eq!(guarded.1, 0);
}
