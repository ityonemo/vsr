module

public import Refine.Install

@[expose] public section

/-! A step on NEW-STATE refines the model's `acceptNewState` (§7). -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config} {A : Term → Prop} {r₀ : Term}

/-- The event NEW-STATE `v, cmds, n, k`. Its commit-number is at most its
op-number, as in every NEW-STATE the model sends. -/
structure NewStateEvent (e : Term) (v : Nat) (cmds : List Term) (n k : Nat) : Prop where
  struct : Bound "__struct__" e (.atom "Elixir.Vsr.Message.NewState")
  view : Bound "view" e (.integer v)
  log : ∃ Ll, Bound "log" e (Term.list Ll) ∧ LogAbs (n - cmds.length + 1) Ll cmds
  op : Bound "op_number" e (.integer n)
  commit : Bound "commit_number" e (.integer k)

theorem status_eq (a b : Vrr.Status) :
    Erlang.erlang.«==/2» (statusTerm a) (statusTerm b) = .ok (if a = b then Term.true else Term.false) := by
  cases a <;> cases b <;> rfl

theorem statusTerm_normal : Term.atom "normal" = statusTerm .normal := rfl
theorem statusTerm_viewChange : Term.atom "view_change" = statusTerm .viewChange := rfl

open Elixir.Vsr.Replica in
theorem new_state_post (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {s : Vrr.Sys c Term} {r e : Term} {v n k : Nat} {cmds L : List Term}
    (event : NewStateEvent e v cmds n k) (named : Named (disp (depth + 2)) ids p r)
    (base : Base r L L.length (.integer (s.procs p).commitNum)) (C_le : (s.procs p).commitNum ≤ L.length)
    (abs : Abs r (s.procs p)) (mem : Mem ids p r s) (effects : Bound "effects" r .nil)
    (sent : .newState v cmds n k p.val ∈ s.msgs) (k_le : k ≤ n)
    (normal_lnv : (s.procs p).status = .normal → (s.procs p).lastNormalView = (s.procs p).viewNum) {G : Prop}
    (strict : G → Vrr.CmdsOk CmdGood s ∧ Begun r) :
    Ret G (Post A ids p r s) («new_state_impl/2» (disp (depth + 2)) e r) := by
  obtain ⟨E, rfl⟩ := abs.map
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons event.struct
  obtain ⟨Ll, logged, after⟩ := event.log
  obtain ⟨L', log', logAbs⟩ := abs.log
  have hL : L = L' := list_inj (bound_unique base.log log')
  subst hL
  have hlen := logAbs.length
  have hll := after.length
  unfold «new_state_impl/2»
  simp only [event.struct, event.view, event.op, logged, abs.view, abs.status, base.op, base.commit, log',
    Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«length/1_list», Erlang.erlang.«-/2_integers»,
    Erlang.erlang.«==/2_integers», Erlang.erlang.«/=/2_integers», Erlang.erlang.«</2_integers»]
  have unchanged : Ret G (Post A ids p (.map E) s) (.ok (.map E)) := by
    simp only [Ret_ok]; exact ⟨s, PostAt.start abs mem effects⟩
  have live := abs.live
  by_cases drop : v ≠ (s.procs p).viewNum ∨ n < Ll.length
  · have cond : Except.orElse (Except.ok (if (v : Int) = (s.procs p).viewNum then Term.false else Term.true))
        (Except.ok (if (n : Int) - Ll.length < 0 then Term.true else Term.false)) = .ok (.atom "true") := by
      rcases drop with hv | hn
      · have : ¬ (v : Int) = (s.procs p).viewNum := by omega
        simp [this, Term.true]
      · by_cases hv : (v : Int) = (s.procs p).viewNum
        · have : (n : Int) - Ll.length < 0 := by omega
          simp [hv, this, Term.true, Term.false]
        · simp [hv, Term.true]
    rw [cond]
    simpa using unchanged
  have hv : v = (s.procs p).viewNum := by omega
  have hn : Ll.length ≤ n := by omega
  subst hv
  have cond : Except.orElse (Except.ok (if ((s.procs p).viewNum : Int) = (s.procs p).viewNum then Term.false
      else Term.true)) (Except.ok (if (n : Int) - Ll.length < 0 then Term.true else Term.false)) =
      .ok (.atom "false") := by
    have : ¬ (n : Int) - Ll.length < 0 := by omega
    simp [this, Term.false, Except.orElse]
  rw [cond]
  simp only [Except.ok_bind]
  have hcl : cmds.length = Ll.length := hll.symm
  -- The model's NEW-STATE step, given the state it leaves.
  have accept : ∀ ps₁ : Vrr.ProcState Term,
      (((s.procs p).status = .normal ∧ n - cmds.length = (s.procs p).log.length ∧
          ps₁ = { s.procs p with log := (s.procs p).log ++ cmds, commitNum := max (s.procs p).commitNum k }) ∨
        ((s.procs p).status = .viewChange ∧ n - cmds.length = (s.procs p).commitNum ∧
          ps₁ = { s.procs p with
            log := (s.procs p).log.take (s.procs p).commitNum ++ cmds
            status := .normal
            lastNormalView := (s.procs p).viewNum
            commitNum := max (s.procs p).commitNum k })) →
      Vrr.Step p s ⟨Vrr.update s.procs p ps₁, s.msgs ++ [.prepareOk (s.procs p).viewNum n p.val]⟩ := by
    intro ps₁ cases
    refine Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <|
      Or.inr <| Or.inr <| Or.inr <| Or.inr ⟨cmds, n, k, sent, by omega, ?_, rfl⟩
    rcases cases with ⟨h1, h2, rfl⟩ | ⟨h1, h2, rfl⟩
    · exact Or.inl ⟨h1, h2, rfl⟩
    · exact Or.inr ⟨h1, h2, rfl⟩
  have after' : ∀ j, n - Ll.length = j → LogAbs (j + 1) Ll cmds := fun j h => by
    rw [← h, ← hcl]; exact after
  cases hs : (s.procs p).status with
  | recovering => exact absurd hs live
  | normal =>
    by_cases same : n - Ll.length = L.length
    · have eq : (n : Int) - Ll.length = L.length := by omega
      simp only [statusTerm_normal, statusTerm_viewChange, status_eq, eq, ↓reduceIte, Term.true, Term.false,
        Except.andAlso_true, reduceCtorEq, Except.ok_bind]
      exact install_post depth named abs mem effects base event.op logged event.commit logAbs (after' _ same)
        (by omega) k_le C_le
        { s.procs p with log := (s.procs p).log ++ cmds, commitNum := max (s.procs p).commitNum k }
        rfl (by simp [hs]) rfl (normal_lnv hs) rfl rfl rfl (accept _ (Or.inl ⟨hs, by omega, rfl⟩)) fun g =>
        ⟨fun x hx => (List.mem_append.mp hx).elim (fun h => (strict g).1.log p x h)
          (fun h => (strict g).1.msg sent x (by simpa [Vrr.Msg.cmds] using h)), (strict g).2⟩
    · have ne : ¬ (n : Int) - Ll.length = L.length := by omega
      simp only [statusTerm_normal, statusTerm_viewChange, status_eq, ne, ↓reduceIte, Term.true, Term.false,
        Except.andAlso_true, Except.andAlso_false, reduceCtorEq, Except.ok_bind]
      simpa using unchanged
  | viewChange =>
    simp only [statusTerm_normal, statusTerm_viewChange, status_eq, ↓reduceIte, Term.true, Term.false,
      Except.andAlso_true, Except.andAlso_false, reduceCtorEq, Except.ok_bind]
    by_cases same : n - Ll.length = (s.procs p).commitNum
    · have eq : (n : Int) - Ll.length = (s.procs p).commitNum := by omega
      simp only [eq, ↓reduceIte, Except.ok_bind, take_eq _ L _ (Int.natCast_nonneg _), Int.toNat_natCast]
      have taken : (L.take (s.procs p).commitNum).length = (s.procs p).commitNum := by
        simp; omega
      exact install_post depth named abs mem effects base event.op logged event.commit (logAbs.take _)
        (by rw [taken]; exact after' _ same) (by omega) k_le (by omega)
        { s.procs p with
          log := (s.procs p).log.take (s.procs p).commitNum ++ cmds
          status := .normal
          lastNormalView := (s.procs p).viewNum
          commitNum := max (s.procs p).commitNum k } rfl rfl rfl rfl rfl rfl (by rw [List.take_take, Nat.min_self])
        (accept _ (Or.inr ⟨hs, by omega, rfl⟩)) fun g =>
        ⟨fun x hx => (List.mem_append.mp hx).elim (fun h => (strict g).1.log p x (List.mem_of_mem_take h))
          (fun h => (strict g).1.msg sent x (by simpa [Vrr.Msg.cmds] using h)), (strict g).2⟩
    · have ne : ¬ (n : Int) - Ll.length = (s.procs p).commitNum := by omega
      simp only [ne, ↓reduceIte, Except.ok_bind]
      simpa using unchanged

open Elixir.Vsr.Replica in
theorem route_new_state (depth : Nat) {r e : Term} {v n k : Nat} {cmds : List Term}
    (event : NewStateEvent e v cmds n k) :
    «route/2» (disp (depth + 2)) e r = «new_state_impl/2» (disp (depth + 2)) e r := by
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons event.struct
  unfold «route/2»
  simp only [event.struct]

/-- A step on NEW-STATE `v, cmds, n, k` for `p` refines the model, given that
message is on the network. -/
theorem new_state_refines (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {r e r' effs : Term} {v n k : Nat} {cmds L : List Term} {C : Nat}
    (event : NewStateEvent e v cmds n k) (named : Named (disp (depth + 2)) ids p r)
    (base : Base r L L.length (.integer C)) (C_le : C ≤ L.length) (effects : Bound "effects" r .nil)
    (k_le : k ≤ n)
    (stepped : Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) r e = .ok (.tuple #[r', effs]))
    (s : Vrr.Sys c Term) (abs : Abs r (s.procs p)) (mem : Mem ids p r s) (sent : .newState v cmds n k p.val ∈ s.msgs)
    (normal_lnv : (s.procs p).status = .normal → (s.procs p).lastNormalView = (s.procs p).viewNum) :
    ∃ s', Steps A p s s' ∧ Abs r' (s'.procs p) ∧ Mem ids p r' s' ∧ Sent ids effs s'.msgs (Vrr.committed (s'.procs p)) ∧ FixedKeys r r' ∧
      Bound "effects" r' .nil ∧ Bound "log_write" r' (.atom "nil") ∧ DiskStep r r' effs := by
  have hC : C = (s.procs p).commitNum := by
    have := bound_unique base.commit abs.commit
    simp only [Term.integer.injEq] at this; omega
  subst hC
  refine refines_at abs ?_ stepped
  rw [route_new_state depth event]
  exact (new_state_post depth event named base C_le abs mem effects sent k_le normal_lnv (G := False)
    False.elim).returns

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
