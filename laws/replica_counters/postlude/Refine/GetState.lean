module

public import Refine.Commit

@[expose] public section

/-! A step on GET-STATE refines the model's `answerGetState` (§7). -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config} {A : Term → Prop} {r₀ : Term}

theorem filter_list_eq (d : Dispatcher) (f : Term) (b : Term → Bool) :
    ∀ l : List Term, (∀ x ∈ l, d.pure f #[x] = .ok (boolTerm (b x))) →
      Elixir.Enum.«filter_list/2» d (Term.list l) f = .ok (Term.list (l.filter b))
  | [], _ => by unfold Elixir.Enum.«filter_list/2»; simp [Term.list]
  | x :: rest, each => by
    unfold Elixir.Enum.«filter_list/2»
    have tail := filter_list_eq d f b rest fun y h => each y (List.mem_cons_of_mem _ h)
    simp only [Term.list, List.foldr_cons] at tail ⊢
    rw [each x List.mem_cons_self]
    cases hb : b x <;>
      simp [boolTerm, Except.guard_ok, tail, hb, List.filter_cons, Term.list, Term.isMember]

theorem nonsender {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term}
    (named : Named d ids p r) (q q' : Vrr.Replica c) :
    Erlang.erlang.«/=/2» (ids q) (ids q') = .ok (boolTerm (decide (q ≠ q'))) := by
  have h := named.distinct q q'
  simp only [Erlang.erlang.«==/2», Erlang.erlang.«/=/2», Except.ok.injEq] at h ⊢
  by_cases same : q = q' <;> simp_all [boolTerm, Term.true, Term.false] <;> split at h <;> simp_all

/-- The entries numbered from `m`, filtered from `j ≤ m` on, all stay. -/
theorem from_keep (depth : Nat) (j : Nat) :
    ∀ {m : Nat} {L cmds : List Term}, LogAbs m L cmds → j ≤ m →
      Elixir.Enum.«filter_list/2» (disp depth) (Term.list L)
        (.function false "Elixir.Vsr.Replica" "-log_entries_from/2-fun-0-" 1 #[.integer j]) =
        .ok (Term.list L)
  | _, [], [], _, _ => by unfold Elixir.Enum.«filter_list/2»; simp [Term.list]
  | m, e :: es, cmd :: cmds, ⟨⟨client, request, op, opn, _⟩, rest⟩, le => by
    unfold Elixir.Enum.«filter_list/2»
    have tail := from_keep depth j rest (by omega)
    simp only [Term.list, List.foldr_cons] at tail ⊢
    rw [Erlang.program.«Elixir.Vsr.Replica:-log_entries_from/2-fun-0-/1».pure]
    unfold Elixir.Vsr.Replica.«-log_entries_from/2-fun-0-/2»
    have le' : (j : Int) ≤ m := by omega
    simp [opn, le', Term.isMember, tail, Except.guard_ok]
  | _, [], _ :: _, h, _ => h.elim
  | _, _ :: _, [], h, _ => h.elim

/-- Filtering the entries numbered from `m` from `j ≥ m` on leaves those
numbered from `j`. -/
theorem from_drop (depth : Nat) (j : Nat) :
    ∀ {m : Nat} {L cmds : List Term}, LogAbs m L cmds → m ≤ j →
      ∃ L', Elixir.Enum.«filter_list/2» (disp depth) (Term.list L)
        (.function false "Elixir.Vsr.Replica" "-log_entries_from/2-fun-0-" 1 #[.integer j]) =
        .ok (Term.list L') ∧ LogAbs j L' (cmds.drop (j - m))
  | _, [], [], _, _ => ⟨[], by unfold Elixir.Enum.«filter_list/2»; simp [Term.list], by simp [LogAbs]⟩
  | m, e :: es, cmd :: cmds, abs@⟨⟨client, request, op, opn, _⟩, rest⟩, le => by
    by_cases eq : m = j
    · subst eq
      exact ⟨_, from_keep depth m abs (Nat.le_refl _), by simpa using abs⟩
    obtain ⟨L', filtered, abs'⟩ := from_drop depth j rest (by omega)
    refine ⟨L', ?_, ?_⟩
    · unfold Elixir.Enum.«filter_list/2»
      simp only [Term.list, List.foldr_cons] at filtered ⊢
      rw [Erlang.program.«Elixir.Vsr.Replica:-log_entries_from/2-fun-0-/1».pure]
      unfold Elixir.Vsr.Replica.«-log_entries_from/2-fun-0-/2»
      have lt : ¬ (j : Int) ≤ m := by omega
      simp [opn, lt, Term.isMember, filtered, Except.guard_ok]
    · have : j - m = (j - (m + 1)) + 1 := by omega
      rw [this, List.drop_succ_cons]; exact abs'
  | _, [], _ :: _, h, _ => h.elim
  | _, _ :: _, [], h, _ => h.elim

/-- The event GET-STATE `v, n, q`. -/
structure GetStateEvent (ids : Vrr.Replica c → Term) (e : Term) (v n : Nat) (q : Vrr.Replica c) : Prop where
  struct : Bound "__struct__" e (.atom "Elixir.Vsr.Message.GetState")
  view : Bound "view" e (.integer v)
  op : Bound "op_number" e (.integer n)
  sender : Bound "sender" e (ids q)

open Elixir.Vsr.Replica in
theorem get_state_post (depth : Nat) {ids : Vrr.Replica c → Term} {p q : Vrr.Replica c}
    {s : Vrr.Sys c Term} {r e : Term} {v n : Nat} {L : List Term} {C : Int}
    (event : GetStateEvent ids e v n q) (named : Named (disp (depth + 2)) ids p r)
    (base : Base r L L.length (.integer C)) (abs : Abs r (s.procs p)) (mem : Mem ids p r s)
    (effects : Bound "effects" r .nil) (sent : .getState v n q.val ∈ s.msgs) :
    Yields (Post A ids p r s) («get_state_impl/2» (disp (depth + 2)) e r) := by
  obtain ⟨E, rfl⟩ := abs.map
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons event.struct
  obtain ⟨L', log', logAbs⟩ := abs.log
  have hL : L = L' := list_inj (bound_unique base.log log')
  subst hL
  have hlen := logAbs.length
  unfold «get_state_impl/2»
  simp only [event.struct, event.view, event.op, event.sender, abs.status, abs.view, base.op, named.self,
    nonsender named, Except.pure_eq_ok, Except.ok_bind]
  have live := abs.live
  by_cases ok : (s.procs p).status = .normal ∧ v = (s.procs p).viewNum ∧ q ≠ p ∧ n ≤ L.length
  case neg =>
    have cond : Except.andAlso (Except.andAlso (Except.andAlso
        (Erlang.erlang.«==/2» (statusTerm (s.procs p).status) (.atom "normal"))
        (Erlang.erlang.«==/2» (.integer v) (.integer (s.procs p).viewNum)))
        (.ok (boolTerm (decide (q ≠ p))))) (Erlang.erlang.«=</2» (.integer n) (.integer L.length)) =
        .ok (.atom "false") := by
      cases h : (s.procs p).status <;> simp_all [statusTerm, Erlang.erlang.«==/2»] <;>
        by_cases hv : v = (s.procs p).viewNum <;> simp_all [Term.true, Term.false] <;>
        by_cases hq : q = p <;> simp_all [boolTerm] <;> omega
    rw [cond]
    simp only [Except.ok_bind, Yields_ok]
    exact ⟨s, PostAt.start abs mem effects⟩
  obtain ⟨normal, rfl, ne, le⟩ := ok
  have cond : Except.andAlso (Except.andAlso (Except.andAlso
      (Erlang.erlang.«==/2» (statusTerm (s.procs p).status) (.atom "normal"))
      (Erlang.erlang.«==/2» (.integer (s.procs p).viewNum) (.integer (s.procs p).viewNum)))
      (.ok (boolTerm (decide (q ≠ p))))) (Erlang.erlang.«=</2» (.integer n) (.integer L.length)) =
      .ok (.atom "true") := by
    have le' : (n : Int) ≤ L.length := by omega
    simp [normal, statusTerm, Erlang.erlang.«==/2», ne, boolTerm, le', Term.true]
  rw [cond]
  simp only [Except.ok_bind, log', abs.commit, Erlang.erlang.«+/2_integers», Except.pure_eq_ok]
  obtain ⟨L₁, filtered, logAbs₁⟩ := from_drop (depth + 2) (n + 1) logAbs (by omega)
  have entries : «log_entries_from/2» (disp (depth + 2)) (Term.list L) (.integer ((n : Int) + 1)) =
      .ok (Term.list L₁) := by
    unfold «log_entries_from/2» Elixir.Enum.«filter/2»
    simp only [Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«is_list/1_list», Except.guard_ok, Term.true]
    exact_mod_cast filtered
  rw [entries, Except.ok_bind]
  let ps := s.procs p
  let M : Vrr.Msg Term := .newState ps.viewNum (ps.log.drop n) ps.log.length ps.commitNum q.val
  let s₁ : Vrr.Sys c Term := ⟨s.procs, s.msgs ++ [M]⟩
  have step : Vrr.Step p s s₁ :=
    Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <|
      Or.inr <| Or.inr <| Or.inl ⟨normal, n, q.val, sent, fun h => ne (Fin.ext h), by omega, rfl, rfl⟩
  have post₁ : PostAt A ids p (.map E) s s₁ (.map E) :=
    ⟨Steps.one step (by intro _ _ _ _ h; simp [s₁] at h), abs, mem.mono rfl fun _ h => List.mem_append_left _ h, Fixed.refl _, [], effects,
      SendsOk.nil _ _ _⟩
  unfold «send_to/3»
  refine (emit_send (M := M) post₁ ?_ (by simp [s₁])).mono fun _ h => h.post
  have drop1 : n + 1 - 1 = n := by omega
  rw [drop1] at logAbs₁
  have start : ps.log.length - (ps.log.drop n).length + 1 = n + 1 := by
    show (s.procs p).log.length - ((s.procs p).log.drop n).length + 1 = n + 1
    rw [List.length_drop]; omega
  refine Or.inr (Or.inr (Or.inr (Or.inr (Or.inr (Or.inr (Or.inr ⟨ps.viewNum, L₁, ps.log.drop n, ps.log.length,
    ps.commitNum, q, ?_, ?_, ?_, by rw [start]; exact logAbs₁, ?_, ?_, rfl, rfl⟩)))))) <;>
    simp [Bound, Term.getMapKeys_map, Term.mapLookup, hlen, ps]

open Elixir.Vsr.Replica in
theorem route_get_state (depth : Nat) {ids : Vrr.Replica c → Term} {r e : Term} {v n : Nat}
    {q : Vrr.Replica c} (event : GetStateEvent ids e v n q) :
    «route/2» (disp (depth + 2)) e r = «get_state_impl/2» (disp (depth + 2)) e r := by
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons event.struct
  unfold «route/2»
  simp only [event.struct]

/-- A step on GET-STATE `v, n` from `q` refines the model, given that message
is on the network. -/
theorem get_state_refines (depth : Nat) {ids : Vrr.Replica c → Term} {p q : Vrr.Replica c}
    {r e r' effs : Term} {v n : Nat} {L : List Term} {C : Int}
    (event : GetStateEvent ids e v n q) (named : Named (disp (depth + 2)) ids p r)
    (base : Base r L L.length (.integer C)) (effects : Bound "effects" r .nil)
    (stepped : Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) r e = .ok (.tuple #[r', effs])) :
    Refines A ids p [.getState v n q.val] r r' effs :=
  refines_of_route (fun s abs mem known => by
    rw [route_get_state depth event]
    exact (get_state_post depth event named base abs mem effects (known _ (by simp))).returns) stepped

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
