module

/-
The assumptions of `Vrr/Temporal.lean` can be met: from any reachable state,
a scheduler that offers each fair action its turn infinitely often, and
takes it when it is enabled, produces a behaviour that satisfies `Run` and
`Fair`. So `eventually_commits` is not vacuous.

The fair actions are numbered by slots, a slot naming a kind of action, a
replica and a view. Time is divided into blocks `0, 1, 2, …`, block `b`
offering slots `0 … b` in order, so every slot comes up in every block past
its number.
-/

public import Vrr.Temporal

@[expose] public section

set_option linter.unusedSectionVars false

namespace Vrr

variable {c : Config} {Cmd : Type} [DecidableEq Cmd]

/-! ## A schedule that offers every slot infinitely often -/

/-- The block and the slot offered at each time. -/
def blk : Nat → Nat × Nat
  | 0 => (0, 0)
  | i + 1 => if (blk i).2 < (blk i).1 then ((blk i).1, (blk i).2 + 1) else ((blk i).1 + 1, 0)

def slot (i : Nat) : Nat := (blk i).2

theorem blk_le (i : Nat) : (blk i).2 ≤ (blk i).1 := by
  induction i with
  | zero => exact Nat.le_refl _
  | succ i ih =>
    simp only [blk]
    split
    · simp only
      omega
    · simp only
      omega

theorem blk_walk (i : Nat) : ∀ d, (blk i).2 + d ≤ (blk i).1 →
    blk (i + d) = ((blk i).1, (blk i).2 + d) := by
  intro d
  induction d with
  | zero => intro _; rfl
  | succ d ih =>
    intro hd
    have h := ih (by omega)
    rw [← Nat.add_assoc]
    show (if (blk (i + d)).2 < (blk (i + d)).1 then ((blk (i + d)).1, (blk (i + d)).2 + 1)
      else ((blk (i + d)).1 + 1, 0)) = _
    rw [h]
    dsimp only
    simp only [show (blk i).2 + d < (blk i).1 by omega, ↓reduceIte, Nat.add_assoc]

theorem blk_next (i : Nat) : ∃ i', i ≤ i' ∧ blk i' = ((blk i).1 + 1, 0) := by
  have hw := blk_walk i ((blk i).1 - (blk i).2) (by have := blk_le i; omega)
  have he : (blk i).2 + ((blk i).1 - (blk i).2) = (blk i).1 := by have := blk_le i; omega
  rw [he] at hw
  refine ⟨i + ((blk i).1 - (blk i).2) + 1, by omega, ?_⟩
  simp only [blk, hw]
  split
  · omega
  · rfl

theorem blk_reach (m i : Nat) : ∃ i', i ≤ i' ∧ blk i' = ((blk i).1 + 1 + m, 0) := by
  induction m with
  | zero => exact blk_next i
  | succ m ih =>
    obtain ⟨i₁, h₁, e₁⟩ := ih
    obtain ⟨i₂, h₂, e₂⟩ := blk_next i₁
    rw [e₁] at e₂
    refine ⟨i₂, Nat.le_trans h₁ h₂, ?_⟩
    rw [e₂]
    simp only [Prod.mk.injEq, and_true]
    omega

/-- Every slot comes up after any time. -/
theorem slot_visits (k i : Nat) : ∃ j, i ≤ j ∧ slot j = k := by
  obtain ⟨i', hi', e⟩ := blk_reach k i
  have hw := blk_walk i' k (by rw [e]; simp only; omega)
  refine ⟨i' + k, by omega, ?_⟩
  simp only [slot, hw, e]
  omega

/-! ## Slots -/

section slots

variable (G : List (Replica c))

/-- The fair action of each kind. -/
def kindAct (kind : Nat) (p : Replica c) (w : Nat) (s s' : Sys c Cmd) : Prop :=
  match kind with
  | 0 => guardedTimeout G p s s'
  | 1 => hvcTo p w s s'
  | 2 => sendDoViewChange p s s'
  | 3 => startView p s s'
  | 4 => acceptStartViewTo p w s s'
  | 5 => acceptPrepare p s s'
  | 6 => commitOps p s s'
  | 7 => acceptCommit p s s'
  | _ => sendCommit p s s'

def decode (k : Nat) : Nat × Replica c × Nat :=
  (k % 9, ⟨(k / 9) % c.n, Nat.mod_lt _ c.n_pos⟩, (k / 9) / c.n)

def code (kind : Nat) (p : Replica c) (w : Nat) : Nat := 9 * (p.val + c.n * w) + kind

/-- The action of a slot, if its replica is in `G`. -/
def act (k : Nat) (s s' : Sys c Cmd) : Prop :=
  (decode (c := c) k).2.1 ∈ G ∧
    kindAct G (decode (c := c) k).1 (decode (c := c) k).2.1 (decode (c := c) k).2.2 s s'

theorem decode_code {kind : Nat} (hk : kind < 9) (p : Replica c) (w : Nat) :
    decode (code kind p w) = (kind, p, w) := by
  have h9 : (9 * (p.val + c.n * w) + kind) / 9 = p.val + c.n * w := by omega
  have hmod : (p.val + c.n * w) % c.n = p.val := by
    rw [Nat.add_mul_mod_self_left, Nat.mod_eq_of_lt p.isLt]
  have hdiv : (p.val + c.n * w) / c.n = w := by
    rw [Nat.add_mul_div_left _ _ c.n_pos, Nat.div_eq_of_lt p.isLt, Nat.zero_add]
  simp only [decode, code, h9, hmod, hdiv]
  congr 1
  omega

theorem act_code {kind : Nat} (hk : kind < 9) (p : Replica c) (w : Nat) (s s' : Sys c Cmd) :
    act G (code kind p w) s s' ↔ p ∈ G ∧ kindAct G kind p w s s' := by
  unfold act
  rw [decode_code hk]

theorem kindAct_step {kind : Nat} {p : Replica c} {w : Nat} {s s' : Sys c Cmd}
    (h : kindAct G kind p w s s') : StepT G p s s' := by
  unfold kindAct at h
  split at h
  · simp only [StepT, h, true_or, or_true]
  · exact Or.inr (Or.inr (Or.inr (Or.inr (Or.inr (Or.inr (Or.inl ⟨w, h⟩))))))
  · simp only [StepT, h, true_or, or_true]
  · simp only [StepT, h, true_or, or_true]
  · obtain ⟨hnr, log, k, h⟩ := h
    simp only [StepT, show acceptStartView p s s' from ⟨hnr, w, log, k, h⟩, true_or, or_true]
  · simp only [StepT, h, true_or, or_true]
  · simp only [StepT, h, true_or, or_true]
  · simp only [StepT, h, true_or, or_true]
  · simp only [StepT, h, true_or, or_true]

theorem act_step {k : Nat} {s s' : Sys c Cmd} (h : act G k s s') :
    ∃ p ∈ G, StepT G p s s' :=
  ⟨_, h.1, kindAct_step G h.2⟩

end slots

/-! ## The scheduler -/

/-- A reachable state is the end of a finite run. -/
theorem reachable_path {s : Sys c Cmd} (h : Reachable s) :
    ∃ (n : Nat) (π : Nat → Sys c Cmd), Init (π 0) ∧ π n = s ∧ ∀ i, i < n → Next (π i) (π (i + 1)) := by
  induction h with
  | init hi => exact ⟨0, fun _ => _, hi, rfl, fun _ h => absurd h (Nat.not_lt_zero _)⟩
  | @step s s' _ hnext ih =>
    obtain ⟨n, π, h0, hn, hsteps⟩ := ih
    refine ⟨n + 1, fun i => if i ≤ n then π i else s', ?_, ?_, ?_⟩
    · simp only [Nat.zero_le, ↓reduceIte]
      exact h0
    · show (if n + 1 ≤ n then π (n + 1) else s') = s'
      simp only [show ¬ n + 1 ≤ n by omega, ↓reduceIte]
    · intro i hi
      by_cases hin : i + 1 ≤ n
      · simp only [show i ≤ n by omega, hin, ↓reduceIte]
        exact hsteps i (by omega)
      · have : i = n := by omega
        subst this
        simp only [Nat.le_refl, ↓reduceIte, show ¬ i + 1 ≤ i by omega]
        rw [hn]
        exact hnext

section scheduler

variable (G : List (Replica c))

open Classical in
/-- At time `i`, take the action of slot `i` if it is enabled. -/
noncomputable def stepFn (i : Nat) (s : Sys c Cmd) : Sys c Cmd :=
  if h : ∃ t, act G (slot i) s t then Classical.choose h else s

/-- Follow `π` up to time `n`, then the scheduler. -/
noncomputable def sched (π : Nat → Sys c Cmd) (n : Nat) : Nat → Sys c Cmd
  | 0 => π 0
  | i + 1 => if i + 1 ≤ n then π (i + 1) else stepFn G i (sched π n i)

theorem sched_prefix (π : Nat → Sys c Cmd) (n : Nat) : ∀ i, i ≤ n → sched G π n i = π i := by
  intro i hi
  cases i with
  | zero => rfl
  | succ i => simp only [sched, hi, ↓reduceIte]

theorem sched_after (π : Nat → Sys c Cmd) {n i : Nat} (hi : n ≤ i) :
    sched G π n (i + 1) = stepFn G i (sched G π n i) := by
  simp only [sched, show ¬ i + 1 ≤ n by omega, ↓reduceIte]

theorem stepFn_cases (i : Nat) (s : Sys c Cmd) :
    stepFn G i s = s ∨ act G (slot i) s (stepFn G i s) := by
  unfold stepFn
  split
  · rename_i h
    exact Or.inr (Classical.choose_spec h)
  · exact Or.inl rfl

theorem stepFn_enabled {i : Nat} {s : Sys c Cmd} (h : ∃ t, act G (slot i) s t) :
    act G (slot i) s (stepFn G i s) := by
  unfold stepFn
  simp only [h, ↓reduceDIte]
  exact Classical.choose_spec h

end scheduler

/--
**The assumptions can be met.** From any reachable state, for any `G`, there
is a behaviour through that state that is driven by `G` from then on with
accurate timers, and is weakly fair to `G`.
-/
theorem fair_run_exists (G : List (Replica c)) {s₀ : Sys c Cmd} (hr : Reachable s₀) :
    ∃ (σ : Nat → Sys c Cmd) (T : Nat), σ T = s₀ ∧ Run G σ T ∧ Fair G σ := by
  obtain ⟨n, π, h0, hn, hsteps⟩ := reachable_path hr
  let σ := sched G π n
  have hpre := sched_prefix G π n
  have hafter : ∀ i, n ≤ i → σ (i + 1) = σ i ∨ ∃ p ∈ G, StepT G p (σ i) (σ (i + 1)) := by
    intro i hi
    show sched G π n (i + 1) = _ ∨ ∃ p ∈ G, StepT G p _ (sched G π n (i + 1))
    rw [sched_after G π hi]
    rcases stepFn_cases G i (sched G π n i) with he | ha
    · exact Or.inl he
    · exact Or.inr (act_step G ha)
  have hrun : Run G σ n := by
    refine ⟨?_, fun i => ?_, fun i hi => ?_⟩
    · show Init (sched G π n 0)
      exact h0
    · by_cases hi : i + 1 ≤ n
      · right
        show Next (sched G π n i) (sched G π n (i + 1))
        rw [hpre i (by omega), hpre (i + 1) hi]
        exact hsteps i (by omega)
      · rcases hafter i (by omega) with he | ⟨p, _, hs⟩
        · exact Or.inl he
        · exact Or.inr ⟨p, Or.inl hs.step⟩
    · rcases hafter i hi with he | hs
      · exact Or.inl he
      · exact Or.inr (Or.inr hs)
  -- Weak fairness: the action's slot comes up while it is enabled.
  have hwf : ∀ (kind : Nat), kind < 9 → ∀ p ∈ G, ∀ w (A : Sys c Cmd → Sys c Cmd → Prop),
      (∀ s s', A s s' ↔ kindAct G kind p w s s') → WF σ A := by
    intro kind hk p hp w A hA i hen
    obtain ⟨j, hj, hslot⟩ := slot_visits (code kind p w) (max i n)
    have hact : ∃ t, act G (slot j) (σ j) t := by
      obtain ⟨t, ht⟩ := hen j (by omega)
      exact ⟨t, by rw [hslot, act_code G hk]; exact ⟨hp, (hA _ _).mp ht⟩⟩
    refine ⟨j, by omega, ?_⟩
    have := stepFn_enabled G hact
    rw [hslot, act_code G hk] at this
    show A (sched G π n j) (sched G π n (j + 1))
    rw [sched_after G π (by omega : n ≤ j)]
    exact (hA _ _).mpr this.2
  refine ⟨σ, n, by show sched G π n n = s₀; rw [hpre n (Nat.le_refl _), hn], hrun, ?_⟩
  exact ⟨fun p hp => hwf 0 (by omega) p hp 0 _ (fun _ _ => Iff.rfl),
    fun p hp w => hwf 1 (by omega) p hp w _ (fun _ _ => Iff.rfl),
    fun p hp => hwf 2 (by omega) p hp 0 _ (fun _ _ => Iff.rfl),
    fun p hp => hwf 3 (by omega) p hp 0 _ (fun _ _ => Iff.rfl),
    fun p hp w => hwf 4 (by omega) p hp w _ (fun _ _ => Iff.rfl),
    fun p hp => hwf 5 (by omega) p hp 0 _ (fun _ _ => Iff.rfl),
    fun p hp => hwf 6 (by omega) p hp 0 _ (fun _ _ => Iff.rfl),
    fun p hp => hwf 7 (by omega) p hp 0 _ (fun _ _ => Iff.rfl),
    fun p hp => hwf 8 (by omega) p hp 0 _ (fun _ _ => Iff.rfl)⟩

end Vrr
