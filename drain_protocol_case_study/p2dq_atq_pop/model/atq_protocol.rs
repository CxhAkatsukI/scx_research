// SPDX-License-Identifier: GPL-2.0
// Fragment-level Verus model of p2dq's ATQ observe-pop-use protocol.
// nr_queued() observes but does not reserve; pop() atomically transfers at most
// one task; use requires a successful pop. This is not a model of the whole ATQ.
#![no_std]
use vstd::prelude::*;

verus! {

#[derive(PartialEq, Eq)]
pub enum Pc { Observe, Pop, Use, Done }

pub struct State {
    pub pc0: Pc,
    pub pc1: Pc,
    pub queued: bool,
    pub got0: bool,
    pub got1: bool,
    pub null_use: bool,
}

pub open spec fn initial() -> State {
    State {
        pc0: Pc::Observe,
        pc1: Pc::Observe,
        queued: true,
        got0: false,
        got1: false,
        null_use: false,
    }
}

// The external observation does not reserve an element or advance the consumer
// when the queue is empty.
pub open spec fn observe(pc: Pc, queued: bool) -> Pc {
    if queued { Pc::Pop } else { Pc::Done }
}

pub open spec fn pop(s: State, who: nat) -> State {
    if who == 0 {
        State {
            pc0: Pc::Use,
            got0: s.queued,
            queued: false,
            ..s
        }
    } else {
        State {
            pc1: Pc::Use,
            got1: s.queued,
            queued: false,
            ..s
        }
    }
}

// The guard changes only the empty-result arm. A failed pop owns no task, so
// there is no task to lose in this fragment.
pub open spec fn use_result(s: State, who: nat, guarded: bool) -> State {
    let got = if who == 0 { s.got0 } else { s.got1 };
    if who == 0 {
        State {
            pc0: Pc::Done,
            null_use: s.null_use || (!got && !guarded),
            ..s
        }
    } else {
        State {
            pc1: Pc::Done,
            null_use: s.null_use || (!got && !guarded),
            ..s
        }
    }
}

pub open spec fn step(s: State, who: nat, guarded: bool) -> State {
    let pc = if who == 0 { s.pc0 } else { s.pc1 };
    match pc {
        Pc::Observe => {
            let next = observe(pc, s.queued);
            if who == 0 { State { pc0: next, ..s } }
            else { State { pc1: next, ..s } }
        },
        Pc::Pop => pop(s, who),
        Pc::Use => use_result(s, who, guarded),
        Pc::Done => s,
    }
}

// Both consumers observe one queued task. Consumer 0 then acquires it before
// consumer 1 pops. Consumer 1 receives no task but reaches the unchecked use.
pub open spec fn witness(guarded: bool) -> State {
    let s0 = initial();
    let s1 = step(s0, 0, guarded); // consumer 0: observe Q=1
    let s2 = step(s1, 1, guarded); // consumer 1: observe Q=1
    let s3 = step(s2, 0, guarded); // consumer 0: pop task, Q=0
    let s4 = step(s3, 1, guarded); // consumer 1: pop NULL
    let s5 = step(s4, 1, guarded); // consumer 1: use result
    s5
}

pub proof fn unchecked_witness_has_null_use()
    ensures witness(false).null_use
{
    assert(witness(false).null_use);
}

pub proof fn unchecked_witness_transfers_task_to_consumer_zero()
    ensures witness(false).got0 && !witness(false).got1 && !witness(false).queued
{
    assert(witness(false).got0);
    assert(!witness(false).got1);
    assert(!witness(false).queued);
}

pub proof fn guarded_witness_has_no_null_use()
    ensures !witness(true).null_use
{
    assert(!witness(true).null_use);
}

// One-step safety preservation is sufficient for every finite interleaving:
// guarded use never sets null_use, and all other transitions preserve it.
pub proof fn guarded_step_preserves_no_null_use(s: State, who: nat)
    requires !s.null_use
    ensures !step(s, who, true).null_use
{
    assert(!step(s, who, true).null_use);
}

pub proof fn pop_on_empty_cannot_acquire(s: State, who: nat)
    requires !s.queued
    ensures ({
        let next = pop(s, who);
        !next.queued && !(if who == 0 { next.got0 } else { next.got1 })
    })
{
    let next = pop(s, who);
    assert(!(if who == 0 { next.got0 } else { next.got1 }));
}

}
