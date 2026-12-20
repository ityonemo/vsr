module

public import Refine.DidDvc

@[expose] public section

/-! What START-VIEW did (§6.4): a backup takes it, moving to the view, in
status normal, with the log of the START-VIEW, and sends PREPARE-OK to the
primary for its op-number when it has commands not yet committed. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config}

/-- A START-VIEW of view `w`, `k` on the network for `p` is an event `p`
takes, a START-VIEW of `w`, `k` in the model's network with a log as long. -/
theorem OnNet.startView {d : Dispatcher} {ids : Vrr.Replica c → Term} {cs : Cluster c} {s : Vrr.Sys c Term}
    {p : Vrr.Replica c} {w k : Nat} {cmds : List Term} (rel : ClusterRel d ids cs s)
    (on : OnNet ids cs.net p (.startView w cmds k)) :
    ∃ e Ll cmds', Delivered ids p cs.net e ∧ StartViewEvent e w Ll cmds' k ∧ cmds'.length = cmds.length ∧
      .startView w cmds' k ∈ s.msgs := by
  obtain ⟨m, tag, mem, tagged, struct, abs⟩ := on
  obtain ⟨M, abs', sent⟩ := rel.net _ _ mem _ tagged struct
  simp only [MsgAbs, reduceCtorEq, and_false, exists_false, false_or, or_false, exists_const,
    Vrr.Msg.startView.injEq] at abs
  obtain ⟨w₀, L₀, cmds₀, k₀, struct₀, view₀, log₀, entries₀, -, commit₀, rfl, rfl, rfl⟩ := abs
  obtain ⟨w', L', cmds', k', view', log', entries', commit', rfl⟩ := abs'.startView_of struct₀
  have hw := bound_same view' view₀
  have hk := bound_same commit' commit₀
  simp only [Term.integer.injEq] at hw hk
  obtain rfl : w' = w := by omega
  obtain rfl : k' = k := by omega
  obtain rfl := list_inj (bound_same log' log₀)
  exact ⟨m, L', cmds', .message mem tagged struct, ⟨struct₀, view', log', entries', commit'⟩,
    by rw [← entries'.length, entries₀.length], sent⟩

/-- A backup takes a START-VIEW of view `w` on the network, for a later view
or its own in view change (§6.4): it is in `w`, in status normal, with
op-number that of the START-VIEW's log, and when it had commands not yet
committed, PREPARE-OK for that op-number is on the network for the primary. -/
theorem take_start_view (depth : Nat) {ids : Vrr.Replica c → Term} {cs : Cluster c} {s : Vrr.Sys c Term}
    {p : Vrr.Replica c} {w k : Nat} {cmds : List Term} (live : LiveRel depth ids cs s)
    (on : OnNet ids cs.net p (.startView w cmds k)) (backup : Vrr.primary c w ≠ p)
    (acc : (s.procs p).viewNum < w ∨ ((s.procs p).viewNum = w ∧ (s.procs p).status = .viewChange)) :
    ∃ e r' E, Clean e ∧ Delivered ids p cs.net e ∧
      Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) (cs.reps p) e = .ok (.tuple #[r', Term.list E]) ∧
      ∃ s', LiveRel depth ids (afterStep cs p r' E) s' ∧ (∀ x, x ≠ p → s'.procs x = s.procs x) ∧
        Bound "view_number" r' (.integer w) ∧ Bound "status" r' (statusTerm .normal) ∧
        Bound "op_number" r' (.integer cmds.length) ∧
        (max (s.procs p).commitNum k < cmds.length →
          OnNet ids (afterStep cs p r' E).net (Vrr.primary c w) (.prepareOk w cmds.length p.val)) := by
  have holds := live.rel.holds p
  have reach := live.rel.reach
  obtain ⟨e, Ll, cmds', delivered, event, len, sent⟩ := on.startView live.rel
  obtain ⟨L, C, base⟩ := holds.base
  obtain ⟨VL, inv⟩ := Vrr.reachable_inv reach
  obtain ⟨-, -, -, le, -⟩ := inv.msg_inv _ sent
  have hC : C = (s.procs p).commitNum := by
    have := bound_unique base.commit holds.abs.commit
    simp only [Term.integer.injEq] at this; omega
  subst hC
  obtain ⟨L', log', logAbs⟩ := holds.abs.log
  have hL := list_inj (bound_unique base.log log')
  subst hL
  have route := (start_view_post (A := Asked e) depth event holds.named base holds.abs holds.mem holds.effects
    sent le (inv.commit_le p) (fun s' st => (Vrr.monotone reach ⟨p, .inl st⟩ p).2.2)
    (G := True) fun _ => ⟨live.good, ⟨_, base.log⟩, holds.write⟩).yields trivial
  rw [← route_start_view depth event] at route
  have clean : Clean e := clean_of_struct event.struct (by decide) (by decide)
  obtain ⟨r', E, stepped, s', live', steps, v, did, carry, emitted⟩ :=
    take_did depth live delivered clean
      (route.mono fun _ h => ⟨h.1, h.2⟩)
  obtain ⟨view, status, op, sends⟩ := did backup acc
  rw [len] at op sends
  refine ⟨e, r', E, clean, delivered, stepped, s', live', (steps.frame reach).2, carry _ (by decide) (by decide) _ view,
    carry _ (by decide) (by decide) _ status, carry _ (by decide) (by decide) _ op, fun behind => ?_⟩
  obtain ⟨m, abs, has⟩ := sends behind
  exact OnNet.of_effect (emitted _ has) abs

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
