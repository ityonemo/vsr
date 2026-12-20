module

public import Refine.DidSvc

@[expose] public section

/-! What DO-VIEW-CHANGE did (§6.3): the primary of a view, in view change in
it, remembers each DO-VIEW-CHANGE it takes, and starts the view, sending
START-VIEW to every other replica, once it has those of `f + 1` replicas, its
own among them. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config}

/-- A DO-VIEW-CHANGE of view `w` from `q` on the network for `p` is an event
`p` takes, a DO-VIEW-CHANGE of `w` from `q` in the model's network. -/
theorem OnNet.dvc {d : Dispatcher} {ids : Vrr.Replica c → Term} {cs : Cluster c} {s : Vrr.Sys c Term}
    {p q : Vrr.Replica c} {w lnv k : Nat} {cmds : List Term} (rel : ClusterRel d ids cs s)
    (on : OnNet ids cs.net p (.doViewChange w cmds lnv k q.val)) :
    ∃ e cmds' lnv' k', Delivered ids p cs.net e ∧ MsgAbs ids (ids p) e (.doViewChange w cmds' lnv' k' q.val) ∧
      .doViewChange w cmds' lnv' k' q.val ∈ s.msgs := by
  obtain ⟨m, tag, mem, tagged, struct, abs⟩ := on
  obtain ⟨M, abs', sent⟩ := rel.net _ _ mem _ tagged struct
  simp only [MsgAbs, reduceCtorEq, and_false, exists_false, false_or, or_false, exists_const,
    Vrr.Msg.doViewChange.injEq] at abs
  obtain ⟨w₀, L₀, cmds₀, lnv₀, k₀, q₀, struct₀, view₀, -, -, -, -, -, from₀, rfl, -, -, -, hq₀⟩ := abs
  have keep := abs'
  rcases abs' with ⟨_, _, _, _, h, -⟩ | ⟨_, _, _, h, -⟩ | ⟨_, _, h, -⟩ | ⟨_, _, h, -⟩ |
      ⟨w', L', cmds', lnv', k', q', h, view, -, -, -, -, -, from', rfl⟩ |
      ⟨_, _, _, _, h, -⟩ | ⟨_, _, _, h, -⟩ | ⟨_, _, _, _, _, _, h, -⟩
  case inr.inr.inr.inr.inl =>
    have hw := bound_same view view₀
    simp only [Term.integer.injEq] at hw
    obtain rfl : w' = w := by omega
    obtain rfl := (rel.holds p).named.inj (bound_same from' from₀)
    obtain rfl : q' = q := Fin.ext hq₀.symm
    exact ⟨m, cmds', lnv', k', .message mem tagged struct, keep, sent⟩
  all_goals have := bound_same h struct₀; simp at this


/-- The replica `r` of `p` has started view `w` as its primary: it is in `w`,
in status normal, with op-number that of the log in a START-VIEW on the
network for every other replica. -/
def StartedOn (ids : Vrr.Replica c → Term) (net : List (Term × Term)) (p : Vrr.Replica c) (w : Nat) (r : Term) :
    Prop :=
  Bound "view_number" r (.integer w) ∧ Bound "status" r (statusTerm .normal) ∧
    ∃ cmds K, Bound "op_number" r (.integer cmds.length) ∧ ∀ x, x ≠ p → OnNet ids net x (.startView w cmds K)

theorem Started.after {ids : Vrr.Replica c → Term} {cs : Cluster c} {p : Vrr.Replica c} {w : Nat}
    {v r' : Term} {E : List Term} (st : Started ids p w v) (carry : Carry v r') (emitted : ∀ x, Has x v → x ∈ E) :
    StartedOn ids (afterStep cs p r' E).net p w r' := by
  obtain ⟨view, status, m, cmds, K, abs, op, has⟩ := st
  exact ⟨carry _ (by decide) (by decide) _ view, carry _ (by decide) (by decide) _ status, cmds, K,
    carry _ (by decide) (by decide) _ op, fun x hx => OnNet.of_effect (emitted _ (has x hx)) (abs _)⟩

/-- The primary `p` of view `w`, in view change in `w`, takes a
DO-VIEW-CHANGE of `w` from `q` on the network (§6.3): it starts the view, or
it remembers `q`'s and those it had, and is not yet due to start. -/
theorem take_dvc (depth : Nat) {ids : Vrr.Replica c → Term} {cs : Cluster c} {s : Vrr.Sys c Term}
    {p q : Vrr.Replica c} {w lnv k : Nat} {cmds : List Term} (live : LiveRel depth ids cs s)
    (on : OnNet ids cs.net p (.doViewChange w cmds lnv k q.val)) (hw : (s.procs p).viewNum = w)
    (vc : (s.procs p).status = .viewChange) (pr : p = Vrr.primary c w) :
    ∃ e r' E, Clean e ∧ Delivered ids p cs.net e ∧
      Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) (cs.reps p) e = .ok (.tuple #[r', Term.list E]) ∧
      ∃ s', LiveRel depth ids (afterStep cs p r' E) s' ∧ (∀ x, x ≠ p → s'.procs x = s.procs x) ∧
        (StartedOn ids (afterStep cs p r' E).net p w r' ∨
          (s'.procs p).viewNum = w ∧ (s'.procs p).status = .viewChange ∧
          ∃ D', Bound "do_view_changes" r' (.map D') ∧
            (∀ D, Bound "do_view_changes" (cs.reps p) (.map D) → ∀ key, (Term.mapLookup D key).isSome →
              (Term.mapLookup D' key).isSome) ∧
            (Term.mapLookup D' (ids q)).isSome ∧
            ¬ (c.f < (Term.mapEntries D').length ∧ (Term.mapLookup D' (ids p)).isSome = true)) := by
  have holds := live.rel.holds p
  have reach := live.rel.reach
  obtain ⟨e, cmds', lnv', k', delivered, event, sent⟩ := on.dvc live.rel
  obtain ⟨L, C, base⟩ := holds.base
  have route := (dvc_post (A := Asked e) depth event holds.named base holds.abs holds.mem holds.effects sent
    (fun s' steps => own_dvc_of_reachable (steps.reachable reach)) (fun s' steps => steps.reachable reach)
    (G := True) fun _ => ⟨live.good, ⟨_, base.log⟩, holds.write⟩).yields trivial
  rw [← route_dvc depth event] at route
  obtain ⟨_, struct⟩ := event.tagged
  have clean : Clean e := clean_of_struct struct.2 (by
    intro h; rw [h] at struct; simp [modelled] at struct) (by
    intro h; rw [h] at struct; simp [modelled] at struct)
  obtain ⟨r', E, stepped, s', live', steps, v, did, carry, emitted⟩ :=
    take_did depth live delivered clean
      (route.mono fun _ h => ⟨h.1, h.2⟩)
  refine ⟨e, r', E, clean, delivered, stepped, s', live', (steps.frame reach).2, ?_⟩
  rcases did hw.symm vc pr with started | ⟨D', dvcs, view, status, sub, has, idle⟩
  · exact .inl (started.after carry emitted)
  · have holds' : Holds (disp (depth + 2)) ids p r' s' := by
      simpa [afterStep, Vrr.update] using live'.rel.holds p
    exact .inr ⟨holds_view holds' (carry _ (by decide) (by decide) _ view),
      holds_status holds' (carry _ (by decide) (by decide) _ status),
      D', carry _ (by decide) (by decide) _ dvcs, sub, has, idle⟩

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
