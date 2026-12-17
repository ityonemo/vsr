/-
Liveness over time (SPECIFICATION.md §9.3, L1 and L2).

A behaviour is an infinite sequence of states, each step a step of the
protocol (or no change). The assumptions, from some time `T` on, are those of
partial synchrony once the network has settled:

* only the replicas of a set `G` of at least `f + 1` act; any replica may
  restart from disk (§8), which changes nothing;
* timers are accurate: a replica of `G` times out only when its view's
  primary is outside `G`, and then it eventually does (§6.1);
* weak fairness: a step a replica of `G` can keep taking, it eventually takes.
  This applies to handling each kind of message, starting a view, committing,
  and the primary's COMMIT heartbeat (§5.6).

The conclusion: eventually there is a view `V` whose primary is in `G`, with
all of `G` normal in `V` from then on, and every operation the primary of `V`
holds is eventually committed at every replica of `G`. Since `G` may be
any replicas that communicate, beyond a quorum, this covers L3: a replica
that can communicate with a quorum catches up with it. `Vrr/Fairness.lean`
shows behaviours meeting these assumptions exist from every reachable state.

The proof:

1. After `T` views stay below a bound: a timeout moves past a view whose
   primary is outside `G`, and views led by `G` are not timed out. Views only
   grow, so each replica's view settles.
2. The settled views are equal: a replica below the highest settled view
   would move up on its START-VIEW-CHANGE or START-VIEW. Its primary is in
   `G`, or `G` would time out.
3. The view starts: each replica sends DO-VIEW-CHANGE once it has the others'
   START-VIEW-CHANGEs, and then the primary starts the view. Each backup
   installs it.
4. Each backup catches up through PREPAREs, which acknowledges what it
   holds. The primary commits, and its COMMIT brings the backups up.
-/

import Vrr.Auxiliary

set_option linter.unusedSectionVars false

namespace Vrr

open VsrTla (card update prefix_self)

variable {c : Config} {Cmd : Type} [DecidableEq Cmd]

/-! ## Behaviours, assumptions -/

/-- §6.1: a timeout in a view whose primary is outside `G`. -/
def guardedTimeout (G : List (Replica c)) (p : Replica c) (s s' : Sys c Cmd) : Prop :=
  timeout p s s' ∧ primary c (s.procs p).viewNum ∉ G

/-- A step of `p` in which its timer fires only when its view's primary is outside `G`. -/
def StepT (G : List (Replica c)) (p : Replica c) (s s' : Sys c Cmd) : Prop :=
  clientRequest p s s' ∨ sendCommit p s s' ∨ commitOps p s s' ∨ acceptPrepare p s s' ∨
    acceptCommit p s s' ∨ guardedTimeout G p s s' ∨ higherViewChange p s s' ∨
    sendDoViewChange p s s' ∨ startView p s s' ∨ acceptStartView p s s' ∨
    laterView p s s' ∨ requestState p s s' ∨ answerGetState p s s' ∨
    acceptNewState p s s'

/-- §6.1: moving to view `w` on a START-VIEW-CHANGE or DO-VIEW-CHANGE for it. -/
def hvcTo (p : Replica c) (w : Nat) (s s' : Sys c Cmd) : Prop :=
  ((∃ j, Msg.startViewChange w j ∈ s.msgs) ∨
      (∃ log lnv k j, Msg.doViewChange w log lnv k j ∈ s.msgs)) ∧
    startViewChange p s s' w

/-- §6.4: installing a START-VIEW for view `w`. -/
def acceptStartViewTo (p : Replica c) (w : Nat) (s s' : Sys c Cmd) : Prop :=
  let ps := s.procs p
  ps.status ≠ .recovering ∧
    ∃ log k, Msg.startView w log k ∈ s.msgs ∧ primary c w ≠ p ∧
      (ps.viewNum < w ∨ (ps.viewNum = w ∧ ps.status = .viewChange)) ∧
      s'.procs = update s.procs p
        { ps with
          log := log
          viewNum := w
          status := .normal
          lastNormalView := w
          commitNum := max ps.commitNum k } ∧
      s'.msgs = s.msgs ++ (if k < log.length then [.prepareOk w log.length p.val] else [])

/-- Weak fairness: an action enabled from some time on is eventually taken. -/
def WF (σ : Nat → Sys c Cmd) (A : Sys c Cmd → Sys c Cmd → Prop) : Prop :=
  ∀ i, (∀ j, i ≤ j → ∃ t, A (σ j) t) → ∃ j, i ≤ j ∧ A (σ j) (σ (j + 1))

/-- A behaviour of the protocol that, from time `T` on, is driven by `G` with accurate timers. -/
structure Run (G : List (Replica c)) (σ : Nat → Sys c Cmd) (T : Nat) : Prop where
  init : Init (σ 0)
  next : ∀ i, σ (i + 1) = σ i ∨ Next (σ i) (σ (i + 1))
  after : ∀ i, T ≤ i → σ (i + 1) = σ i ∨ (∃ p, restart p (σ i) (σ (i + 1))) ∨
    ∃ p ∈ G, StepT G p (σ i) (σ (i + 1))

/-- Weak fairness for the replicas of `G`. -/
structure Fair (G : List (Replica c)) (σ : Nat → Sys c Cmd) : Prop where
  timeout : ∀ p ∈ G, WF σ (guardedTimeout G p)
  hvc : ∀ p ∈ G, ∀ w, WF σ (hvcTo p w)
  dvc : ∀ p ∈ G, WF σ (sendDoViewChange p)
  startView : ∀ p ∈ G, WF σ (startView p)
  acceptStartView : ∀ p ∈ G, ∀ w, WF σ (acceptStartViewTo p w)
  acceptPrepare : ∀ p ∈ G, WF σ (acceptPrepare p)
  commitOps : ∀ p ∈ G, WF σ (commitOps p)
  acceptCommit : ∀ p ∈ G, WF σ (acceptCommit p)
  sendCommit : ∀ p ∈ G, WF σ (sendCommit p)

theorem StepT.step {G : List (Replica c)} {p : Replica c} {s s' : Sys c Cmd}
    (h : StepT G p s s') : Step p s s' := by
  rcases h with h | h | h | h | h | h | h | h | h | h | h | h | h | h
  all_goals first
    | exact Step.ofTimeout h.1
    | simp only [Step, h, true_or, or_true]

theorem hvcTo.step {p : Replica c} {w : Nat} {s s' : Sys c Cmd} (h : hvcTo p w s s') :
    Step p s s' :=
  Step.ofHigherViewChange ⟨w, h⟩

theorem acceptStartViewTo.step {p : Replica c} {w : Nat} {s s' : Sys c Cmd}
    (h : acceptStartViewTo p w s s') : Step p s s' := by
  obtain ⟨hnr, log, k, h⟩ := h
  exact Step.ofAcceptStartView ⟨hnr, w, log, k, h⟩

/-! ## Sequences of numbers -/

theorem mono_of_succ {f : Nat → Nat} {T : Nat} (h : ∀ i, T ≤ i → f i ≤ f (i + 1)) :
    ∀ i j, T ≤ i → i ≤ j → f i ≤ f j := by
  intro i j hi hij
  induction j with
  | zero =>
    have : i = 0 := by omega
    subst this
    exact Nat.le_refl _
  | succ j ih =>
    rcases Nat.lt_or_ge j i with hj | hj
    · have : i = j + 1 := by omega
      subst this
      exact Nat.le_refl _
    · exact Nat.le_trans (ih hj) (h j (by omega))

/-- A sequence that only grows and stays bounded settles. -/
theorem stabilizes {f : Nat → Nat} {T B : Nat} (hmono : ∀ i, T ≤ i → f i ≤ f (i + 1))
    (hb : ∀ i, T ≤ i → f i ≤ B) : ∃ T', T ≤ T' ∧ ∀ i, T' ≤ i → f i = f T' := by
  have key : ∀ d S, T ≤ S → B - f S = d → ∃ T', S ≤ T' ∧ ∀ i, T' ≤ i → f i = f T' := by
    intro d
    induction d using Nat.strongRecOn with
    | _ d ih =>
      intro S hS hd
      by_cases hall : ∀ i, S ≤ i → f i = f S
      · exact ⟨S, Nat.le_refl _, hall⟩
      · obtain ⟨i, hi⟩ := Classical.not_forall.mp hall
        have hSi : S ≤ i := Classical.byContradiction fun h => hi (fun h' => absurd h' h)
        have hne : f i ≠ f S := fun e => hi (fun _ => e)
        have hle := mono_of_succ hmono S i hS hSi
        have hbi := hb i (Nat.le_trans hS hSi)
        obtain ⟨T', hT', h⟩ := ih (B - f i) (by omega) i (Nat.le_trans hS hSi) rfl
        exact ⟨T', Nat.le_trans hSi hT', h⟩
  exact key _ T (Nat.le_refl _) rfl

/-- What holds from some time on for each member of a list holds from some time on for all. -/
theorem eventually_all {α : Type} (l : List α) {P : α → Nat → Prop} {T : Nat}
    (h : ∀ a ∈ l, ∃ j, T ≤ j ∧ ∀ i, j ≤ i → P a i) :
    ∃ J, T ≤ J ∧ ∀ a ∈ l, ∀ i, J ≤ i → P a i := by
  induction l with
  | nil => exact ⟨T, Nat.le_refl _, fun _ h => by cases h⟩
  | cons a l ih =>
    obtain ⟨j, hj, ha⟩ := h a (List.mem_cons_self ..)
    obtain ⟨J, hJ, hl⟩ := ih (fun b hb => h b (List.mem_cons_of_mem _ hb))
    refine ⟨max j J, Nat.le_trans hj (Nat.le_max_left _ _), fun b hb i hi => ?_⟩
    rcases List.mem_cons.mp hb with rfl | hb
    · exact ha i (Nat.le_trans (Nat.le_max_left _ _) hi)
    · exact hl b hb i (Nat.le_trans (Nat.le_max_right _ _) hi)

/-! ## Facts about runs -/

section run

variable {G : List (Replica c)} {σ : Nat → Sys c Cmd} {T : Nat}

theorem Run.reachable (h : Run G σ T) : ∀ i, Reachable (σ i) := by
  intro i
  induction i with
  | zero => exact .init h.init
  | succ i ih =>
    rcases h.next i with he | hn
    · rw [he]
      exact ih
    · exact .step ih hn

/-- Each step keeps the messages, and every replica progresses. -/
theorem Run.succ (h : Run G σ T) (i : Nat) :
    (∀ m ∈ (σ i).msgs, m ∈ (σ (i + 1)).msgs) ∧
      ∀ q, Progress ((σ i).procs q) ((σ (i + 1)).procs q) := by
  rcases h.next i with he | ⟨p, hs | ⟨_, hps, hms⟩⟩
  · rw [he]
    exact ⟨fun _ h => h, fun q => Progress.refl _⟩
  · obtain ⟨VL, hinv⟩ := reachable_inv (h.reachable i)
    obtain ⟨_, _, hf, _⟩ := inv_step hinv hs
    exact ⟨fun _ hm => hf.mem hm, hf.procs_progress⟩
  · rw [hps, hms]
    exact ⟨fun _ h => h, fun q => Progress.refl _⟩

theorem Run.msgs_mono (h : Run G σ T) {i j : Nat} (hij : i ≤ j) {m : Msg Cmd}
    (hm : m ∈ (σ i).msgs) : m ∈ (σ j).msgs := by
  induction j with
  | zero =>
    have : i = 0 := by omega
    subst this
    exact hm
  | succ j ih =>
    rcases Nat.lt_or_ge j i with hj | hj
    · have : i = j + 1 := by omega
      subst this
      exact hm
    · exact (h.succ j).1 _ (ih hj)

theorem Run.view_mono (h : Run G σ T) (q : Replica c) {i j : Nat} (hij : i ≤ j) :
    ((σ i).procs q).viewNum ≤ ((σ j).procs q).viewNum :=
  mono_of_succ (f := fun i => ((σ i).procs q).viewNum) (T := 0)
    (fun i _ => ((h.succ i).2 q).view) i j (Nat.zero_le _) hij

theorem Run.lnv_mono (h : Run G σ T) (q : Replica c) {i j : Nat} (hij : i ≤ j) :
    ((σ i).procs q).lastNormalView ≤ ((σ j).procs q).lastNormalView :=
  mono_of_succ (f := fun i => ((σ i).procs q).lastNormalView) (T := 0)
    (fun i _ => ((h.succ i).2 q).lnv) i j (Nat.zero_le _) hij

theorem Run.commit_mono (h : Run G σ T) (q : Replica c) {i j : Nat} (hij : i ≤ j) :
    ((σ i).procs q).commitNum ≤ ((σ j).procs q).commitNum :=
  mono_of_succ (f := fun i => ((σ i).procs q).commitNum) (T := 0)
    (fun i _ => ((h.succ i).2 q).commit) i j (Nat.zero_le _) hij

theorem Run.started_mono (h : Run G σ T) {i j : Nat} (hij : i ≤ j) {v : Nat}
    (hs : Started (σ i) v) : Started (σ j) v :=
  Vrr.started_mono (fun _ hm => h.msgs_mono hij hm) hs

theorem Run.inv (h : Run G σ T) (i : Nat) : ∃ VL, Inv (σ i) VL := reachable_inv (h.reachable i)

theorem Run.aux (h : Run G σ T) (i : Nat) (q : Replica c) : AuxP (σ i) q :=
  aux_reachable (h.reachable i) q

/-- With its view settled, a replica's log only grows while its last normal view stays. -/
theorem Run.log_mono (h : Run G σ T) (q : Replica c) {i j : Nat} (hij : i ≤ j)
    (hl : ((σ j).procs q).lastNormalView = ((σ i).procs q).lastNormalView) :
    ((σ i).procs q).log <+: ((σ j).procs q).log := by
  induction j with
  | zero =>
    have : i = 0 := by omega
    subst this
    exact prefix_self _
  | succ j ih =>
    rcases Nat.lt_or_ge j i with hj | hj
    · have : i = j + 1 := by omega
      subst this
      exact prefix_self _
    · have h1 := h.lnv_mono q hj
      have h2 := ((h.succ j).2 q).lnv
      have hlj : ((σ j).procs q).lastNormalView = ((σ i).procs q).lastNormalView := by omega
      exact (ih hj hlj).trans (((h.succ j).2 q).log (by omega))

end run

/-! ## 1. Views settle -/

/-- The view a message is about. -/
def msgView : Msg Cmd → Nat
  | .prepare v _ _ _ => v
  | .prepareOk v _ _ => v
  | .commit v _ => v
  | .startViewChange v _ => v
  | .doViewChange v _ _ _ _ => v
  | .startView v _ _ => v
  | .getState v _ _ => v
  | .newState v _ _ _ _ => v
  | .recovery _ _ => 0
  | .recoveryResponse v _ _ _ _ => v

theorem msgView_of_normal {m : Msg Cmd} {w : Nat} (h : normalMsgView m = some w) :
    msgView m = w := by
  cases m <;> simp_all [normalMsgView, msgView]

/-- No replica of `G` and no message is past view `B`. -/
def Bounded (G : List (Replica c)) (B : Nat) (s : Sys c Cmd) : Prop :=
  (∀ q ∈ G, (s.procs q).viewNum ≤ B) ∧ ∀ m ∈ s.msgs, msgView m ≤ B

section bound

variable {G : List (Replica c)} {B : Nat} {s s' : Sys c Cmd} {p : Replica c}

theorem bounded_of (hB : Bounded G B s) (hother : ∀ q, q ≠ p → s'.procs q = s.procs q)
    (hv : (s'.procs p).viewNum ≤ B) {new : List (Msg Cmd)} (hms : s'.msgs = s.msgs ++ new)
    (hnew : ∀ m ∈ new, msgView m ≤ B) : Bounded G B s' := by
  refine ⟨fun q hq => ?_, fun m hm => ?_⟩
  · by_cases hqp : q = p
    · subst hqp
      exact hv
    · rw [hother q hqp]
      exact hB.1 q hq
  · rw [hms] at hm
    rcases List.mem_append.mp hm with hm | hm
    · exact hB.2 m hm
    · exact hnew m hm

theorem single_le {x : Msg Cmd} (h : msgView x ≤ B) : ∀ m ∈ [x], msgView m ≤ B := by
  intro m hm
  rw [mem_single_msg hm]
  exact h

/-- A step of `G` with accurate timers stays within the bound, if `G` leads view `B`. -/
theorem bounded_step (hr : Reachable s) (hB : Bounded G B s) (hPB : primary c B ∈ G)
    (hp : p ∈ G) (hstep : StepT G p s s') : Bounded G B s' := by
  have hother := (step_frame hr hstep.step).2
  have hvp := hB.1 p hp
  rcases hstep with hs | hs | hs | hs | hs | hs | hs | hs | hs | hs | hs | hs | hs | hs
  · obtain ⟨_, _, _, _, hps, hms⟩ := hs
    obtain ⟨hself, _⟩ := procs_of_update hps
    exact bounded_of hB hother (by rw [hself]; exact hvp) hms (single_le hvp)
  · obtain ⟨_, _, hps, hms⟩ := hs
    exact bounded_of hB hother (by rw [hps]; exact hvp) hms (single_le hvp)
  · obtain ⟨_, _, _, _, _, _, hps, hms⟩ := hs
    obtain ⟨hself, _⟩ := procs_of_update hps
    exact bounded_of hB hother (by rw [hself]; exact hvp) (by rw [hms, List.append_nil])
      (fun _ h => by cases h)
  · obtain ⟨_, _, _, _, _, _, _, hps, hms⟩ := hs
    obtain ⟨hself, _⟩ := procs_of_update hps
    exact bounded_of hB hother (by rw [hself]; exact hvp) hms (single_le hvp)
  · obtain ⟨_, _, _, _, _, _, hps, hms⟩ := hs
    obtain ⟨hself, _⟩ := procs_of_update hps
    exact bounded_of hB hother (by rw [hself]; exact hvp) (by rw [hms, List.append_nil])
      (fun _ h => by cases h)
  · obtain ⟨⟨_, _, _, hps, hms⟩, hout⟩ := hs
    obtain ⟨hself, _⟩ := procs_of_update hps
    have hne : (s.procs p).viewNum ≠ B := fun e => hout (e ▸ hPB)
    have hle : (s.procs p).viewNum + 1 ≤ B := by omega
    exact bounded_of hB hother (by rw [hself]; exact hle) hms (single_le hle)
  · obtain ⟨w, hmsg, _, _, hps, hms⟩ := hs
    obtain ⟨hself, _⟩ := procs_of_update hps
    have hw : w ≤ B := by
      rcases hmsg with ⟨j, hm⟩ | ⟨log, lnv, k, j, hm⟩
      · exact hB.2 _ hm
      · exact hB.2 _ hm
    exact bounded_of hB hother (by rw [hself]; exact hw) hms (single_le hw)
  · obtain ⟨_, _, _, hps, hms⟩ := hs
    obtain ⟨hself, _⟩ := procs_of_update hps
    exact bounded_of hB hother (by rw [hself]; exact hvp) hms (single_le hvp)
  · obtain ⟨_, _, _, _, _, _, _, _, _, _, _, _, _, hps, hms⟩ := hs
    obtain ⟨hself, _⟩ := procs_of_update hps
    exact bounded_of hB hother (by rw [hself]; exact hvp) hms (single_le hvp)
  · obtain ⟨_, w, log, k, hsv, _, _, hps, hms⟩ := hs
    obtain ⟨hself, _⟩ := procs_of_update hps
    have hw : w ≤ B := hB.2 _ hsv
    refine bounded_of hB hother (by rw [hself]; exact hw) hms ?_
    intro m hm
    by_cases hk : k < log.length
    · simp only [hk, ↓reduceIte] at hm
      rw [mem_single_msg hm]
      exact hw
    · simp only [hk, ↓reduceIte] at hm
      cases hm
  · obtain ⟨_, m, w, hm, hnv, _, hps, hms⟩ := hs
    obtain ⟨hself, _⟩ := procs_of_update hps
    have hw : w ≤ B := msgView_of_normal hnv ▸ hB.2 _ hm
    exact bounded_of hB hother (by rw [hself]; exact hw) hms (single_le hw)
  · obtain ⟨_, hps, hms⟩ := hs
    exact bounded_of hB hother (by rw [hps]; exact hvp) hms (single_le hvp)
  · obtain ⟨_, _, _, _, _, _, hps, hms⟩ := hs
    exact bounded_of hB hother (by rw [hps]; exact hvp) hms (single_le hvp)
  · obtain ⟨l, n, k, _, _, hcase, hms⟩ := hs
    rcases hcase with ⟨_, _, hps⟩ | ⟨_, _, hps⟩
    · obtain ⟨hself, _⟩ := procs_of_update hps
      exact bounded_of hB hother (by rw [hself]; exact hvp) hms (single_le hvp)
    · obtain ⟨hself, _⟩ := procs_of_update hps
      exact bounded_of hB hother (by rw [hself]; exact hvp) hms (single_le hvp)

end bound

section settle

variable {G : List (Replica c)} {σ : Nat → Sys c Cmd} {T : Nat}

theorem exists_mem_of_length {G : List (Replica c)} (hlen : c.f + 1 ≤ G.length) :
    ∃ g, g ∈ G := by
  cases G with
  | nil => simp at hlen
  | cons g _ => exact ⟨g, List.mem_cons_self ..⟩

/-- A restart from disk leaves the state as it was (§8). -/
theorem restart_eq {p : Replica c} {s s' : Sys c Cmd} (h : restart p s s') : s' = s := by
  obtain ⟨_, hps, hms⟩ := h
  cases s
  cases s'
  simp only at hps hms
  subst hps hms
  rfl

/-- A list that names every replica of `G` but `P` has at least `f` distinct entries. -/
theorem card_ge_of_others' {G : List (Replica c)} (hnd : G.Nodup) (hlen : c.f + 1 ≤ G.length)
    {P : Replica c} (hP : P ∈ G) {l : List Nat} (hmem : ∀ q ∈ G, q ≠ P → q.val ∈ l) :
    card l ≥ c.f := by
  have hnd' : ((G.erase P).map Fin.val).Nodup :=
    VsrTla.nodup_map_of_inj (hnd.erase P) (fun _ _ _ _ e => Fin.ext e)
  have hsub : ∀ x ∈ (G.erase P).map Fin.val, x ∈ l.eraseDups := by
    intro x hx
    obtain ⟨q, hq, rfl⟩ := List.mem_map.mp hx
    obtain ⟨hne, hq⟩ := (hnd.mem_erase_iff).mp hq
    exact List.mem_eraseDups.mpr (hmem q hq hne)
  have := VsrTla.length_le_of_nodup_subset hnd' (VsrTla.nodup_eraseDups l) hsub
  rw [List.length_map, List.length_erase_of_mem hP] at this
  show c.f ≤ card l
  unfold card
  omega

/-- After `T` views stay below a bound, a view led by `G`. -/
theorem Run.bounded (h : Run G σ T) (hlen : c.f + 1 ≤ G.length) :
    ∃ B, primary c B ∈ G ∧ ∀ i, T ≤ i → Bounded G B (σ i) := by
  obtain ⟨g, hg⟩ := exists_mem_of_length hlen
  let B₀ := max ((G.map fun q => ((σ T).procs q).viewNum).foldl max 0)
    (((σ T).msgs.map msgView).foldl max 0)
  let B := c.n * (B₀ + 1) + g.val
  have hPB : primary c B = g := by
    apply Fin.ext
    show (c.n * (B₀ + 1) + g.val) % c.n = g.val
    rw [Nat.mul_add_mod, Nat.mod_eq_of_lt g.isLt]
  have hB₀ : B₀ ≤ B := by
    have := Nat.le_mul_of_pos_left (B₀ + 1) c.n_pos
    show B₀ ≤ c.n * (B₀ + 1) + g.val
    omega
  have hbase : Bounded G B (σ T) := by
    refine ⟨fun q hq => ?_, fun m hm => ?_⟩
    · have := le_foldl_max (List.mem_map_of_mem (f := fun q => ((σ T).procs q).viewNum) hq) 0
      exact Nat.le_trans this (Nat.le_trans (Nat.le_max_left _ _) hB₀)
    · have := le_foldl_max (List.mem_map_of_mem (f := msgView) hm) 0
      exact Nat.le_trans this (Nat.le_trans (Nat.le_max_right _ _) hB₀)
  refine ⟨B, hPB ▸ hg, ?_⟩
  have key : ∀ d, Bounded G B (σ (T + d)) := by
    intro d
    induction d with
    | zero => exact hbase
    | succ d ih =>
      rcases h.after (T + d) (by omega) with he | ⟨p, hre⟩ | ⟨p, hp, hst⟩
      · rw [← Nat.add_assoc, he]
        exact ih
      · rw [← Nat.add_assoc, restart_eq hre]
        exact ih
      · rw [← Nat.add_assoc]
        exact bounded_step (h.reachable _) ih (hPB ▸ hg) hp hst
  intro i hi
  have := key (i - T)
  rwa [Nat.add_sub_cancel' hi] at this

/-- After `T`, the views of `G` settle. -/
theorem Run.views_settle (h : Run G σ T) (hlen : c.f + 1 ≤ G.length) :
    ∃ T₁, T ≤ T₁ ∧ ∀ q ∈ G, ∀ i, T₁ ≤ i → ((σ i).procs q).viewNum = ((σ T₁).procs q).viewNum := by
  obtain ⟨B, _, hB⟩ := h.bounded hlen
  obtain ⟨J, hJ, hall⟩ := eventually_all G (T := T)
    (P := fun q i => ∀ i', i ≤ i' → ((σ i').procs q).viewNum = ((σ i).procs q).viewNum) (by
      intro q hq
      obtain ⟨T', hT', hst⟩ := stabilizes (f := fun i => ((σ i).procs q).viewNum) (T := T) (B := B)
        (fun i _ => h.view_mono q (Nat.le_succ i)) (fun i hi => (hB i hi).1 q hq)
      refine ⟨T', hT', fun i hi i' hii' => ?_⟩
      rw [hst i' (Nat.le_trans hi hii'), hst i hi])
  exact ⟨J, hJ, fun q hq i hi => hall q hq J (Nat.le_refl _) i hi⟩

/-- An action enabled from time `i` on but never taken contradicts weak fairness. -/
theorem wf_contra {A : Sys c Cmd → Sys c Cmd → Prop} (hwf : WF σ A) {i : Nat}
    (hen : ∀ j, i ≤ j → ∃ t, A (σ j) t) (hno : ∀ j, i ≤ j → ¬ A (σ j) (σ (j + 1))) : False := by
  obtain ⟨j, hij, hA⟩ := hwf i hen
  exact hno j hij hA

/-- A view-change status means a view past 0 (§6). -/
theorem view_pos_of_viewChange {VL : Nat → List Cmd} {s : Sys c Cmd} (hinv : Inv s VL)
    {q : Replica c} (hvc : (s.procs q).status = .viewChange) : 0 < (s.procs q).viewNum := by
  have h1 := hinv.lnv_le_view q
  have h2 : (s.procs q).lastNormalView ≠ (s.procs q).viewNum := by
    intro e
    have := (hinv.normal_iff q).mpr e
    rw [hvc] at this
    cases this
  omega

theorem status_cases {VL : Nat → List Cmd} {s : Sys c Cmd} (hinv : Inv s VL) (q : Replica c) :
    (s.procs q).status = .normal ∨ (s.procs q).status = .viewChange := by
  have := hinv.not_recovering q
  cases h : (s.procs q).status
  · exact Or.inl rfl
  · exact Or.inr rfl
  · exact absurd h this

/-- **2.** The settled views are one view, led by `G`. -/
theorem Run.one_view (h : Run G σ T) (hf : Fair G σ) (hlen : c.f + 1 ≤ G.length) :
    ∃ T₁ M, T ≤ T₁ ∧ primary c M ∈ G ∧ ∀ q ∈ G, ∀ i, T₁ ≤ i → ((σ i).procs q).viewNum = M := by
  obtain ⟨T₁, hT₁, hset⟩ := h.views_settle hlen
  have hne : G ≠ [] := by
    intro e
    rw [e] at hlen
    simp at hlen
  obtain ⟨hM, hMG, hmax'⟩ := exists_lex_max G hne (fun q => ((σ T₁).procs q).viewNum) (fun _ => 0)
  let M := ((σ T₁).procs hM).viewNum
  have hmax : ∀ q ∈ G, ((σ T₁).procs q).viewNum ≤ M := by
    intro q hq
    rcases hmax' q hq with h | ⟨h, _⟩ <;> omega
  -- Every replica of `G` reaches `M`.
  have hall : ∀ q ∈ G, ((σ T₁).procs q).viewNum = M := by
    intro q hq
    apply Classical.byContradiction
    intro hneq
    have hlt : ((σ T₁).procs q).viewNum < M := Nat.lt_of_le_of_ne (hmax q hq) hneq
    obtain ⟨VL, hinv⟩ := h.inv T₁
    have hann : (∃ j, Msg.startViewChange M j ∈ (σ T₁).msgs) ∨
        ∃ L k, Msg.startView M L k ∈ (σ T₁).msgs := by
      have hst : Started (σ T₁) M → ∃ L k, Msg.startView M L k ∈ (σ T₁).msgs := by
        rintro (h0 | hs)
        · omega
        · exact hs
      rcases status_cases hinv hM with hn | hvc
      · exact Or.inr (hst (started_of_normal hinv hn))
      · rcases (h.aux T₁ hM).own_svc hvc with hs | hs
        · exact Or.inl ⟨_, hs⟩
        · exact Or.inr (hst hs)
    have hv : ∀ j, T₁ ≤ j → ((σ j).procs q).viewNum = ((σ T₁).procs q).viewNum :=
      hset q hq
    rcases hann with ⟨jj, hsvc⟩ | ⟨L, k, hsv⟩
    · refine wf_contra (hf.hvc q hq M) (i := T₁) (fun j hj => ?_) (fun j hj hA => ?_)
      · refine ⟨doSVC (σ j) q M, Or.inl ⟨jj, h.msgs_mono hj hsvc⟩,
          not_recovering_of (h.reachable j) q, by rw [hv j hj]; exact hlt, rfl, rfl⟩
      · obtain ⟨_, _, hlt', hps, _⟩ := hA
        obtain ⟨hself, _⟩ := procs_of_update hps
        have h1 := hv (j + 1) (by omega)
        have h2 := hv j hj
        rw [hself] at h1
        dsimp only at h1
        omega
    · have hpq : primary c M ≠ q := by
        intro e
        obtain ⟨VL, hinv⟩ := h.inv T₁
        have h1 := hinv.leader_started q M (Or.inr ⟨L, k, hsv⟩) e
        have h2 := hinv.lnv_le_view q
        omega
      refine wf_contra (hf.acceptStartView q hq M) (i := T₁) (fun j hj => ?_) (fun j hj hA => ?_)
      · exact ⟨doAcceptStartView (σ j) q M L k, not_recovering_of (h.reachable j) q, L, k,
          h.msgs_mono hj hsv, hpq, Or.inl (by rw [hv j hj]; exact hlt), rfl, rfl⟩
      · obtain ⟨_, _, _, _, _, hcase, hps, _⟩ := hA
        obtain ⟨hself, _⟩ := procs_of_update hps
        have h1 := hv (j + 1) (by omega)
        have h2 := hv j hj
        rw [hself] at h1
        dsimp only at h1
        omega
  have hconst : ∀ q ∈ G, ∀ i, T₁ ≤ i → ((σ i).procs q).viewNum = M := by
    intro q hq i hi
    rw [hset q hq i hi, hall q hq]
  refine ⟨T₁, M, hT₁, ?_, hconst⟩
  -- Its primary is in `G`, or `G` would time out.
  apply Classical.byContradiction
  intro hout
  refine wf_contra (hf.timeout hM hMG) (i := T₁) (fun j hj => ?_) (fun j hj hA => ?_)
  · have hvj := hconst hM hMG j hj
    refine ⟨doSVC (σ j) hM (((σ j).procs hM).viewNum + 1), ⟨?_, ?_⟩, ?_⟩
    · rintro ⟨_, hp⟩
      have : primary c ((σ j).procs hM).viewNum = hM := hp
      rw [hvj] at this
      exact hout (this ▸ hMG)
    · exact ⟨not_recovering_of (h.reachable j) hM, Nat.lt_succ_self _, rfl, rfl⟩
    · rw [hvj]
      exact hout
  · obtain ⟨⟨_, _, _, hps, _⟩, _⟩ := hA
    obtain ⟨hself, _⟩ := procs_of_update hps
    have h1 := hconst hM hMG (j + 1) (by omega)
    have h2 := hconst hM hMG j hj
    rw [hself] at h1
    dsimp only at h1
    omega

end settle

/-! ## 3. The view starts -/

section start

variable {G : List (Replica c)} {σ : Nat → Sys c Cmd} {T : Nat}

/-- With its view settled, a normal replica stays normal. -/
theorem Run.normal_forever (h : Run G σ T) {q : Replica c} {T₁ M : Nat}
    (hconst : ∀ i, T₁ ≤ i → ((σ i).procs q).viewNum = M) {j : Nat} (hj : T₁ ≤ j)
    (hn : ((σ j).procs q).status = .normal) : ∀ i, j ≤ i → ((σ i).procs q).status = .normal := by
  intro i hi
  induction i with
  | zero =>
    have : j = 0 := by omega
    subst this
    exact hn
  | succ i ih =>
    rcases Nat.lt_or_ge i j with hij | hij
    · have : j = i + 1 := by omega
      subst this
      exact hn
    · obtain ⟨VL, hinv⟩ := h.inv i
      obtain ⟨VL', hinv'⟩ := h.inv (i + 1)
      have h1 := (hinv.normal_iff q).mp (ih hij)
      have h2 := ((h.succ i).2 q).lnv
      have h3 := hinv'.lnv_le_view q
      have h4 := hconst i (by omega)
      have h5 := hconst (i + 1) (by omega)
      exact (hinv'.normal_iff q).mpr (by omega)

/-- **3.** The settled view starts, and every replica of `G` becomes normal in it. -/
theorem Run.all_normal (h : Run G σ T) (hf : Fair G σ) (hnd : G.Nodup)
    (hlen : c.f + 1 ≤ G.length) {T₁ M : Nat} (hPM : primary c M ∈ G)
    (hconst : ∀ q ∈ G, ∀ i, T₁ ≤ i → ((σ i).procs q).viewNum = M) :
    ∃ T₃, T₁ ≤ T₃ ∧ ∀ q ∈ G, ∀ i, T₃ ≤ i → ((σ i).procs q).status = .normal := by
  have hne : G ≠ [] := by
    intro e
    rw [e] at hlen
    simp at hlen
  let P := primary c M
  -- The view starts.
  have hstart : ∃ T₂, T₁ ≤ T₂ ∧ Started (σ T₂) M := by
    apply Classical.byContradiction
    intro hns'
    have hns : ∀ j, T₁ ≤ j → ¬ Started (σ j) M := fun j hj hs => hns' ⟨j, hj, hs⟩
    have hvc : ∀ q ∈ G, ∀ j, T₁ ≤ j → ((σ j).procs q).status = .viewChange := by
      intro q hq j hj
      obtain ⟨VL, hinv⟩ := h.inv j
      rcases status_cases hinv q with hn | hvc
      · exact absurd (hconst q hq j hj ▸ started_of_normal hinv hn) (hns j hj)
      · exact hvc
    have hsvc : ∀ q ∈ G, ∀ j, T₁ ≤ j → Msg.startViewChange M q.val ∈ (σ j).msgs := by
      intro q hq j hj
      rcases (h.aux j q).own_svc (hvc q hq j hj) with hs | hs
      · rw [hconst q hq j hj] at hs
        exact hs
      · exact absurd (hconst q hq j hj ▸ hs) (hns j hj)
    -- Each replica of `G` sends DO-VIEW-CHANGE (§6.2).
    have hdvc : ∀ q ∈ G, ∃ j, T₁ ≤ j ∧ ∀ i, j ≤ i → ∃ x : List Cmd × Nat × Nat,
        Msg.doViewChange M x.1 x.2.1 x.2.2 q.val ∈ (σ i).msgs := by
      intro q hq
      apply Classical.byContradiction
      intro hno'
      have hno : ∀ j, T₁ ≤ j → ∀ x : List Cmd × Nat × Nat,
          Msg.doViewChange M x.1 x.2.1 x.2.2 q.val ∉ (σ j).msgs := by
        intro j hj x hx
        exact hno' ⟨j, hj, fun i hi => ⟨x, h.msgs_mono hi hx⟩⟩
      have hds : ∀ j, T₁ ≤ j → ((σ j).procs q).dvcSent = false := by
        intro j hj
        obtain ⟨VL, hinv⟩ := h.inv j
        cases hd : ((σ j).procs q).dvcSent with
        | false => rfl
        | true =>
          obtain ⟨k, _, hm⟩ := hinv.own_dvc q (hvc q hq j hj) hd
          rw [hconst q hq j hj] at hm
          exact absurd hm (hno j hj (_, _, k))
      refine wf_contra (hf.dvc q hq) (i := T₁) (fun j hj => ?_) (fun j hj hA => ?_)
      · refine ⟨doDVC (σ j) q, hvc q hq j hj, hds j hj, ?_, rfl, rfl⟩
        rw [hconst q hq j hj]
        apply card_ge_of_others' hnd hlen hq
        intro r hr hrq
        have hrq' : r.val ≠ q.val := fun e => hrq (Fin.ext e)
        exact List.mem_filterMap.mpr ⟨_, hsvc r hr j hj, by simp [svcFrom, hrq']⟩
      · obtain ⟨_, _, _, _, hms⟩ := hA
        have hm := mem_new_of_append hms (List.mem_singleton_self _)
        rw [hconst q hq j hj] at hm
        exact hno (j + 1) (by omega) (_, _, _) hm
    obtain ⟨J, hJ, hallD⟩ := eventually_all G (T := T₁) hdvc
    have hD : ∀ q ∈ G, ∃ x : List Cmd × Nat × Nat,
        Msg.doViewChange M x.1 x.2.1 x.2.2 q.val ∈ (σ J).msgs :=
      fun q hq => hallD q hq J (Nat.le_refl _)
    let F : Replica c → List Cmd × Nat × Nat := fun q =>
      if hq : q ∈ G then Classical.choose (hD q hq) else ([], 0, 0)
    have hF : ∀ q ∈ G, Msg.doViewChange M (F q).1 (F q).2.1 (F q).2.2 q.val ∈ (σ J).msgs := by
      intro q hq
      simp only [F, hq, ↓reduceDIte]
      exact Classical.choose_spec (hD q hq)
    obtain ⟨m, hmG, hmmax⟩ := exists_lex_max G hne (fun q => (F q).2.1) (fun q => (F q).1.length)
    let dvcOf : Replica c → Msg Cmd := fun q => .doViewChange M (F q).1 (F q).2.1 (F q).2.2 q.val
    let Q := G.map dvcOf
    have hsenders : Q.map dvcSender = G.map Fin.val := by
      simp only [Q, List.map_map]
      rfl
    -- Then the primary starts the view (§6.3).
    refine wf_contra (hf.startView P hPM) (i := J) (fun j hj => ?_) (fun j hj hA => ?_)
    · have hvP := hconst P hPM j (by omega)
      refine ⟨doStartView (σ j) P Q (F m).1, hvc P hPM j (by omega),
        by show primary c ((σ j).procs P).viewNum = P; rw [hvP], Q, ?_, ?_, ?_, ?_,
        (F m).1, (F m).2.1, (F m).2.2, m.val, ?_, ?_, rfl, rfl⟩
      · intro x hx
        obtain ⟨q, hq, rfl⟩ := List.mem_map.mp hx
        refine ⟨h.msgs_mono hj (hF q hq), ?_⟩
        simp [dvcOf, isDoViewChangeFor, hvP]
      · rw [hsenders]
        exact VsrTla.nodup_map_of_inj hnd (fun _ _ _ _ e => Fin.ext e)
      · simpa [Q] using hlen
      · rw [hsenders]
        exact List.mem_map_of_mem hPM
      · rw [hvP]
        exact List.mem_map_of_mem (f := dvcOf) hmG
      · intro L₂ lnv₂ k₂ j₂ h₂
        rw [hvP] at h₂
        obtain ⟨q, hq, hqe⟩ := List.mem_map.mp h₂
        simp only [dvcOf, Msg.doViewChange.injEq] at hqe
        obtain ⟨_, rfl, rfl, _, _⟩ := hqe
        exact hmmax q hq
    · obtain ⟨_, _, _, _, _, _, _, log, lnv, k, jj, _, _, _, hms⟩ := hA
      have hm := mem_new_of_append hms (List.mem_singleton_self _)
      rw [hconst P hPM j (by omega)] at hm
      exact hns (j + 1) (by omega) (Or.inr ⟨_, _, hm⟩)
  obtain ⟨T₂, hT₂, hs₂⟩ := hstart
  -- Every replica of `G` becomes normal in it (§6.4).
  obtain ⟨T₃, hT₃, hall⟩ := eventually_all G (T := T₂)
    (P := fun q i => ((σ i).procs q).status = .normal) (by
      intro q hq
      suffices ∃ j, T₂ ≤ j ∧ ((σ j).procs q).status = .normal by
        obtain ⟨j, hj, hn⟩ := this
        exact ⟨j, hj, h.normal_forever (hconst q hq) (by omega) hn⟩
      by_cases hqP : q = P
      · obtain ⟨VL, hinv⟩ := h.inv T₂
        have hv := hconst q hq T₂ hT₂
        refine ⟨T₂, Nat.le_refl _, normal_of_started hinv ?_ ?_⟩
        · rw [hv, hqP]
        · rw [hv]
          exact hs₂
      · apply Classical.byContradiction
        intro hno'
        have hvc : ∀ j, T₂ ≤ j → ((σ j).procs q).status = .viewChange := by
          intro j hj
          obtain ⟨VL, hinv⟩ := h.inv j
          rcases status_cases hinv q with hn | hvc
          · exact absurd ⟨j, hj, hn⟩ hno'
          · exact hvc
        obtain ⟨L, k, hsv⟩ : ∃ L k, Msg.startView M L k ∈ (σ T₂).msgs := by
          rcases hs₂ with h0 | hs
          · obtain ⟨VL, hinv⟩ := h.inv T₂
            have := view_pos_of_viewChange hinv (hvc T₂ (Nat.le_refl _))
            rw [hconst q hq T₂ hT₂] at this
            omega
          · exact hs
        have hPq : P ≠ q := fun e => hqP e.symm
        refine wf_contra (hf.acceptStartView q hq M) (i := T₂) (fun j hj => ?_) (fun j hj hA => ?_)
        · exact ⟨doAcceptStartView (σ j) q M L k, not_recovering_of (h.reachable j) q, L, k,
            h.msgs_mono hj hsv, hPq, Or.inr ⟨hconst q hq j (by omega), hvc j hj⟩, rfl, rfl⟩
        · obtain ⟨_, _, _, _, _, _, hps, _⟩ := hA
          obtain ⟨hself, _⟩ := procs_of_update hps
          have := hvc (j + 1) (by omega)
          rw [hself] at this
          cases this)
  exact ⟨T₃, Nat.le_trans hT₂ hT₃, hall⟩

end start

/-! ## 4. Committing -/

section commit

variable {G : List (Replica c)} {σ : Nat → Sys c Cmd} {T : Nat}

/-- The setting of step 4: from `T₃` on, all of `G` are normal in view `M`, led by `G`. -/
structure Settled (G : List (Replica c)) (σ : Nat → Sys c Cmd) (T₃ M : Nat) : Prop where
  lead : primary c M ∈ G
  view : ∀ q ∈ G, ∀ i, T₃ ≤ i → ((σ i).procs q).viewNum = M
  normal : ∀ q ∈ G, ∀ i, T₃ ≤ i → ((σ i).procs q).status = .normal

variable {T₃ M : Nat}

theorem Settled.lnv (hs : Settled G σ T₃ M) (h : Run G σ T) {q : Replica c} (hq : q ∈ G)
    {i : Nat} (hi : T₃ ≤ i) : ((σ i).procs q).lastNormalView = M := by
  obtain ⟨VL, hinv⟩ := h.inv i
  rw [(hinv.normal_iff q).mp (hs.normal q hq i hi), hs.view q hq i hi]

/-- A backup's log is a prefix of the primary's. -/
theorem Settled.prefix (hs : Settled G σ T₃ M) (h : Run G σ T) {q : Replica c} (hq : q ∈ G)
    {i : Nat} (hi : T₃ ≤ i) : ((σ i).procs q).log <+: ((σ i).procs (primary c M)).log := by
  obtain ⟨VL, hinv⟩ := h.inv i
  have h1 := hinv.log_prefix q
  have h2 := hinv.leader_log (primary c M) (by rw [hs.lnv h hs.lead hi])
  rw [hs.lnv h hq hi] at h1
  rw [hs.lnv h hs.lead hi] at h2
  rw [h2]
  exact h1

theorem Settled.grow (hs : Settled G σ T₃ M) (h : Run G σ T) {q : Replica c} (hq : q ∈ G)
    {i j : Nat} (hi : T₃ ≤ i) (hij : i ≤ j) : ((σ i).procs q).log <+: ((σ j).procs q).log :=
  h.log_mono q hij (by rw [hs.lnv h hq hi, hs.lnv h hq (Nat.le_trans hi hij)])

theorem Settled.isPrimary (hs : Settled G σ T₃ M) {i : Nat} (hi : T₃ ≤ i) :
    isPrimary (σ i) (primary c M) := by
  show primary c ((σ i).procs (primary c M)).viewNum = primary c M
  rw [hs.view _ hs.lead i hi]

theorem Settled.not_primary (hs : Settled G σ T₃ M) {q : Replica c} (hq : q ∈ G)
    (hqP : q ≠ primary c M) {i : Nat} (hi : T₃ ≤ i) : primary c ((σ i).procs q).viewNum ≠ q := by
  rw [hs.view q hq i hi]
  exact fun e => hqP e.symm

/-- Each backup catches up with what the primary holds, through PREPAREs (§5.3). -/
theorem Settled.catchup (hs : Settled G σ T₃ M) (h : Run G σ T) (hf : Fair G σ)
    {t n : Nat} (ht : T₃ ≤ t) (hn : n ≤ ((σ t).procs (primary c M)).log.length)
    {b : Replica c} (hb : b ∈ G) : ∃ j, t ≤ j ∧ ∀ i, j ≤ i → n ≤ ((σ i).procs b).log.length := by
  let P := primary c M
  have hPn : ∀ i, t ≤ i → n ≤ ((σ i).procs P).log.length := fun i hi =>
    Nat.le_trans hn (hs.grow h hs.lead ht hi).length_le
  obtain ⟨T', hT', hst⟩ := stabilizes (f := fun i => min ((σ i).procs b).log.length n) (T := t)
    (B := n) (fun i hi => by
      have := (hs.grow h hb (Nat.le_trans ht hi) (Nat.le_add_right i 1)).length_le
      omega) (fun i _ => Nat.min_le_right _ _)
  by_cases hfn : min ((σ T').procs b).log.length n = n
  · refine ⟨T', hT', fun i hi => ?_⟩
    have e := hst i hi
    omega
  · exfalso
    let m := min ((σ T').procs b).log.length n
    have hm : m < n := by omega
    have hlen : ∀ i, T' ≤ i → ((σ i).procs b).log.length = m := by
      intro i hi
      have e := hst i hi
      omega
    have hbP : b ≠ P := by
      intro e
      have := hPn T' hT'
      have := hlen T' (Nat.le_refl _)
      rw [e] at *
      omega
    refine wf_contra (hf.acceptPrepare b hb) (i := T') (fun j hj => ?_) (fun j hj hA => ?_)
    · have hjT : T₃ ≤ j := by omega
      have hlP : m < ((σ j).procs P).log.length := Nat.lt_of_lt_of_le hm (hPn j (by omega))
      obtain ⟨VL, hinv⟩ := h.inv j
      obtain ⟨L, hsl, hL⟩ := hinv.start_log b
      rw [hs.lnv h hb hjT] at hsl
      have hLm : L.length ≤ m := by
        have := hL.length_le
        rw [hlen j hj] at this
        exact this
      have hget : ((σ j).procs P).log[m]? = some ((σ j).procs P).log[m] :=
        List.getElem?_eq_getElem hlP
      obtain ⟨k, hk⟩ := (h.aux j P).prepared (hs.normal P hs.lead j hjT) (hs.isPrimary hjT) L
        (by rw [hs.view P hs.lead j hjT]; exact hsl) m _ hLm hget
      refine ⟨doAcceptPrepare (σ j) b ((σ j).procs P).log[m] k, hs.normal b hb j hjT,
        hs.not_primary hb hbP hjT, ((σ j).procs P).log[m], _, k, ?_, rfl, rfl, rfl⟩
      rw [hlen j hj, hs.view b hb j hjT]
      rw [hs.view P hs.lead j hjT] at hk
      exact hk
    · obtain ⟨_, _, cmd, _, _, _, _, hps, _⟩ := hA
      obtain ⟨hself, _⟩ := procs_of_update hps
      have h1 := hlen (j + 1) (by omega)
      have h2 := hlen j hj
      rw [hself] at h1
      simp only [List.length_append, List.length_singleton] at h1
      omega

/-- The primary commits what it holds, on its backups' PREPARE-OKs (§5.4). -/
theorem Settled.primary_commits (hs : Settled G σ T₃ M) (h : Run G σ T) (hf : Fair G σ)
    (hnd : G.Nodup) (hlen : c.f + 1 ≤ G.length)
    {t n : Nat} (ht : T₃ ≤ t) (hn : n ≤ ((σ t).procs (primary c M)).log.length) :
    ∃ j, t ≤ j ∧ ∀ i, j ≤ i → n ≤ ((σ i).procs (primary c M)).commitNum := by
  let P := primary c M
  obtain ⟨J, hJ, hlogs⟩ := eventually_all G (T := t)
    (P := fun b i => n ≤ ((σ i).procs b).log.length) (fun b hb => hs.catchup h hf ht hn hb)
  obtain ⟨T', hT', hst⟩ := stabilizes (f := fun i => min ((σ i).procs P).commitNum n) (T := J)
    (B := n) (fun i _ => by
      have := h.commit_mono P (Nat.le_add_right i 1)
      omega) (fun i _ => Nat.min_le_right _ _)
  by_cases hfn : min ((σ T').procs P).commitNum n = n
  · refine ⟨T', by omega, fun i hi => ?_⟩
    show n ≤ ((σ i).procs P).commitNum
    have e := hst i hi
    omega
  · exfalso
    let c₀ := min ((σ T').procs P).commitNum n
    have hc₀ : c₀ < n := by omega
    have hcom : ∀ i, T' ≤ i → ((σ i).procs P).commitNum = c₀ := by
      intro i hi
      have e := hst i hi
      omega
    refine wf_contra (hf.commitOps P hs.lead) (i := T') (fun j hj => ?_) (fun j hj hA => ?_)
    · have hjT : T₃ ≤ j := by omega
      have hjJ : J ≤ j := by omega
      refine ⟨doSetCommit (σ j) P n, hs.normal P hs.lead j hjT, hs.isPrimary hjT, n,
        by rw [hcom j hj]; exact hc₀, hlogs P hs.lead j hjJ, ?_, rfl, rfl⟩
      rw [hs.view P hs.lead j hjT]
      apply card_ge_of_others' hnd hlen hs.lead
      intro b hb hbP
      have hbn := hlogs b hb j hjJ
      have hne : b.val ≠ P.val := fun e => hbP (Fin.ext e)
      rcases (h.aux j b).acked (hs.normal b hb j hjT) (hs.not_primary hb hbP hjT) with
        he | hok | ⟨k, hk, hsv⟩
      · rw [he] at hbn
        simp at hbn
        omega
      · rw [hs.view b hb j hjT] at hok
        exact mem_ackers.mpr ⟨_, hok, hbn, hne⟩
      · have := (h.aux j P).leader_commit (hs.normal P hs.lead j hjT) (hs.isPrimary hjT) _ k
          (by rw [hs.view P hs.lead j hjT, ← hs.view b hb j hjT]; exact hsv)
        rw [hcom j hj] at this
        omega
    · obtain ⟨_, _, k, hlt, _, _, hps, _⟩ := hA
      obtain ⟨hself, _⟩ := procs_of_update hps
      have h1 := hcom (j + 1) (by omega)
      have h2 := hcom j hj
      rw [hself] at h1
      dsimp only at h1
      omega

/-- The backups apply the primary's COMMIT (§5.5, §5.6). -/
theorem Settled.all_commit (hs : Settled G σ T₃ M) (h : Run G σ T) (hf : Fair G σ)
    (hnd : G.Nodup) (hlen : c.f + 1 ≤ G.length)
    {t n : Nat} (ht : T₃ ≤ t) (hn : n ≤ ((σ t).procs (primary c M)).log.length) :
    ∃ j, ∀ q ∈ G, n ≤ ((σ j).procs q).commitNum := by
  let P := primary c M
  obtain ⟨j₀, hj₀, hcP⟩ := hs.primary_commits h hf hnd hlen ht hn
  -- The primary sends its commit-number.
  obtain ⟨j₁, hj₁, hA⟩ := hf.sendCommit P hs.lead j₀ (fun j hj =>
    ⟨doSendCommit (σ j) P, hs.normal P hs.lead j (by omega), hs.isPrimary (by omega), rfl, rfl⟩)
  obtain ⟨_, _, _, hms⟩ := hA
  let K := ((σ j₁).procs P).commitNum
  have hKn : n ≤ K := hcP j₁ hj₁
  have hK : Msg.commit M K ∈ (σ (j₁ + 1)).msgs := by
    have := mem_new_of_append hms (List.mem_singleton_self _)
    rw [hs.view P hs.lead j₁ (by omega)] at this
    exact this
  have hKl : K ≤ ((σ j₁).procs P).log.length := by
    obtain ⟨VL, hinv⟩ := h.inv j₁
    exact hinv.commit_le P
  obtain ⟨J, _, hall⟩ := eventually_all G (T := j₁ + 1)
    (P := fun b i => n ≤ ((σ i).procs b).commitNum) (by
      intro b hb
      by_cases hbP : b = P
      · subst hbP
        exact ⟨j₁ + 1, Nat.le_refl _, fun i hi => hcP i (by omega)⟩
      obtain ⟨jb, hjb, hlb⟩ := hs.catchup h hf (by omega) hKl hb
      obtain ⟨T', hT', hst⟩ := stabilizes (f := fun i => min ((σ i).procs b).commitNum n)
        (T := max jb (j₁ + 1)) (B := n) (fun i _ => by
          have := h.commit_mono b (Nat.le_add_right i 1)
          omega) (fun i _ => Nat.min_le_right _ _)
      by_cases hfn : min ((σ T').procs b).commitNum n = n
      · refine ⟨T', by omega, fun i hi => ?_⟩
        have e := hst i hi
        omega
      · exfalso
        let c₀ := min ((σ T').procs b).commitNum n
        have hc₀ : c₀ < n := by omega
        have hcom : ∀ i, T' ≤ i → ((σ i).procs b).commitNum = c₀ := by
          intro i hi
          have e := hst i hi
          omega
        refine wf_contra (hf.acceptCommit b hb) (i := T') (fun j hj => ?_) (fun j hj hA => ?_)
        · have hjT : T₃ ≤ j := by omega
          refine ⟨doSetCommit (σ j) b K, hs.normal b hb j hjT, hs.not_primary hb hbP hjT, K,
            ?_, by rw [hcom j hj]; omega, hlb j (by omega), rfl, rfl⟩
          rw [hs.view b hb j hjT]
          exact h.msgs_mono (by omega) hK
        · obtain ⟨_, _, k, _, hlt, _, hps, _⟩ := hA
          obtain ⟨hself, _⟩ := procs_of_update hps
          have h1 := hcom (j + 1) (by omega)
          have h2 := hcom j hj
          rw [hself] at h1
          dsimp only at h1
          omega)
  exact ⟨J, fun q hq => hall q hq J (Nat.le_refl _)⟩

end commit

/-! ## The theorem -/

/--
**Liveness (L1, L2, L3).** In a behaviour where, from some time on, only
the replicas of `G`, at least `f + 1` of them, act (restarts aside), with
accurate timers and weak fairness,
eventually a view `V` led by `G` has all of `G` normal in it for good, and
every operation its primary holds is eventually committed at all of `G`.
-/
theorem eventually_commits {G : List (Replica c)} {σ : Nat → Sys c Cmd} {T : Nat}
    (hnd : G.Nodup) (hlen : c.f + 1 ≤ G.length) (h : Run G σ T) (hf : Fair G σ) :
    ∃ V T', primary c V ∈ G ∧
      (∀ i, T' ≤ i → ∀ q ∈ G, ((σ i).procs q).viewNum = V ∧ ((σ i).procs q).status = .normal) ∧
      ∀ t n, T' ≤ t → n ≤ ((σ t).procs (primary c V)).log.length →
        ∃ j, ∀ q ∈ G, n ≤ ((σ j).procs q).commitNum := by
  obtain ⟨T₁, M, _, hPM, hconst⟩ := h.one_view hf hlen
  obtain ⟨T₃, hT₃, hnorm⟩ := h.all_normal hf hnd hlen hPM hconst
  have hs : Settled G σ T₃ M :=
    ⟨hPM, fun q hq i hi => hconst q hq i (by omega), hnorm⟩
  refine ⟨M, T₃, hPM, fun i hi q hq => ⟨hs.view q hq i hi, hs.normal q hq i hi⟩, ?_⟩
  intro t n ht hn
  exact hs.all_commit h hf hnd hlen ht hn

end Vrr
