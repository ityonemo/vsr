module

public import Counters.Decode
public import Elixir.Vsr.Laws.ReplicaCountersTest
public import Erlang.program

@[expose] public section

/-! Every step of a well-formed replica keeps its counters consistent. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest

open Elixir.Vsr.Replica in
theorem get_request_number_impl_base {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) (event : Term) :
    Returns (Base · L O C) («get_request_number_impl/2» event v) := by
  obtain ⟨entries, rfl⟩ := base.map
  unfold «get_request_number_impl/2»
  dsimp only
  split
  · read
    refine Returns.bind (Q := fun _ => True) ?_ fun _ _ => ?_
    · simp only [Erlang.maps.«find/2»]
      repeat' (first | (simp_all; done) | (simp only [Except.ok_bind]) | split)
    read
    exact emit_base base _
  · simp

open Elixir.Vsr.Replica in
theorem route_final (depth : Nat) {r e : Term}
    (holds : Elixir.Vsr.Laws.ReplicaProperties.«well_formed?/2» r e = .ok Term.true)
    (effects : Bound "effects" r .nil) :
    Returns Final («route/2» (disp (depth + 2)) e r) := by
  obtain ⟨L, O, C, N, D0, mk_base, good, node, dvcs0, event, agree, own, covers⟩ := decode_well_formed holds
  have base := mk_base effects
  have rep : Rep r := ⟨L, O, C, base, good⟩
  have of_base : ∀ v, Base v L O (.integer C) → Final v := fun _ b => Final.of_good b good
  have of_weak : ∀ v, Weak v → Final v := fun _ w => w.final
  unfold «route/2»
  dsimp only
  split
  · rename_i struct_keys
    split
    · exact request_impl_final depth rep e
    · exact (get_request_number_impl_base base e).mono of_base
    · obtain ⟨k, opn⟩ := prepare_true (event_prepare struct_keys event)
      exact (prepare_impl_weak depth rep opn).mono of_weak
    · exact prepare_ok_impl_final depth rep e
    · exact (commit_impl_weak depth rep e).mono of_weak
    · exact (start_view_change_impl_base _ base e).mono of_base
    · obtain ⟨S, agreeing, held, arriving, own'⟩ := decode_dvc base node dvcs0 struct_keys agree own
      exact (do_view_change_impl_weak depth base good node dvcs0 agreeing held arriving own').mono of_weak
    · obtain ⟨SL, n, logged, committed, -, n_le⟩ := start_view_true (event_start_view struct_keys event)
      have C_le := decode_covers base struct_keys logged covers
      exact (start_view_impl_weak depth base good.2.1 (Weak.of_rep rep) logged committed n_le C_le).mono of_weak
    · exact (get_state_impl_base _ base e).mono of_base
    · obtain ⟨k, l, opn, logged⟩ := new_state_true (event_new_state struct_keys event)
      exact (new_state_impl_weak depth rep opn logged).mono of_weak
    · obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons struct_keys
      simp
  · split
    · exact (heartbeat_tick_base _ base).mono of_base
    · exact (primary_inactivity_timeout_base _ base).mono of_base
    · simp

/-- The law `step_keeps_counters`: a step of a well-formed replica, for a
well-formed event, keeps its counters consistent or crashes. -/
theorem step_law (replica event : Term)
    (requires : «step_keeps_counters:requires/2» replica event = Except.ok Term.true) :
    ∃ bound : Nat, ∀ depth : Nat, bound ≤ depth →
      Lynx.apply «step_keeps_counters:ensures/2» Erlang.program.fun_table depth replica event =
        Except.ok Term.true := by
  refine ⟨2, fun depth at_least => ?_⟩
  obtain ⟨k, rfl⟩ : ∃ k, depth = k + 2 := ⟨depth - 2, by omega⟩
  exact keeps_of_returns _ _ _ (step_of_route _ fun _ _ effects => route_final k requires effects)

end Elixir.Vsr.Laws.ReplicaCountersTest
