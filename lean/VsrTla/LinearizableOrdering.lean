/-
Lean port of `LinearizableOrdering.tla` from
https://github.com/pkj415/ViewStamped-Replication-TLA (commit 9c0685b),
by pkj415. The original carries no license.

The "what" specification: a sequence of client commands that may only be
extended, by appending a non-empty batch of commands not yet in it, in any
order.
-/

namespace VsrTla

variable {Cmd : Type} [DecidableEq Cmd]

/-- `LnInit`: the ordering starts empty. -/
def LnInit (ordering : List Cmd) : Prop := ordering = []

/--
`LnNext`: append a permutation of a non-empty set of commands, none of
which is in the ordering yet. A permutation of a finite set is exactly a
non-empty duplicate-free list, so the set and its permutation are one value
here.
-/
def LnNext (ordering ordering' : List Cmd) : Prop :=
  ∃ batch : List Cmd,
    batch ≠ [] ∧ batch.Nodup ∧ (∀ cmd ∈ batch, cmd ∉ ordering) ∧
      ordering' = ordering ++ batch

/-- `LnTypeOK`: the ordering never repeats a command. -/
def LnTypeOK (ordering : List Cmd) : Prop := ordering.Nodup

end VsrTla
