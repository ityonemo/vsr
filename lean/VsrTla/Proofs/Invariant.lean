/-
The inductive invariant for behaviours without failures, and what it
implies: `TypeOK`'s duplicate-free logs, `PrefixLogConsistency` and
`ViewNumCommitNumInv`.

The invariant is stated about a state together with a ghost `VL : Nat →
List Cmd`, the log of each view: what the leader of view `v` holds while it
is normal in `v`, and frozen once it leaves. The protocol never stores it;
a reachable state has some `VL` for which the invariant holds.

The argument is VR Revisited §8.1. An entry is *chosen* in view `w` once a
majority (the leader and `n / 2` PREPAREOKs) holds it (`Chosen`). The
DO-VIEW-CHANGE quorum of any later view shares a process with that
majority, so the log the new view starts from contains the entry
(`chosen_prefix`).
-/

import VsrTla.Proofs.Counting

set_option linter.unusedSectionVars false

namespace VsrTla

variable {c : Config} {Cmd : Type} [DecidableEq Cmd]

/-! ## Prefix lemmas -/

theorem take_eq_of_prefix {α : Type} {A B : List α} (h : A <+: B) {k : Nat}
    (hk : k ≤ A.length) : B.take k = A.take k := by
  obtain ⟨t, rfl⟩ := h
  exact List.take_append_of_le_length hk

theorem take_length_of_prefix {α : Type} {A B : List α} (h : A <+: B) :
    B.take A.length = A := by
  obtain ⟨t, rfl⟩ := h
  simp

theorem getElem?_of_prefix {α : Type} {A B : List α} (h : A <+: B) {i : Nat}
    (hi : i < A.length) : B[i]? = A[i]? := by
  obtain ⟨t, rfl⟩ := h
  exact List.getElem?_append_left hi

/-- Two prefixes of one list: one is a prefix of the other. -/
theorem prefix_comparable {α : Type} {A B C : List α} (ha : A <+: C) (hb : B <+: C) :
    A <+: B ∨ B <+: A := by
  rcases Nat.le_total A.length B.length with h | h
  · exact Or.inl (List.prefix_of_prefix_length_le ha hb h)
  · exact Or.inr (List.prefix_of_prefix_length_le hb ha h)

/-! ## Definitions -/

/-- View `v` has started: it is view 0, or its START-VIEW was sent. -/
def Started (s : Sys c Cmd) (v : Nat) : Prop :=
  v = 0 ∨ ∃ L cn, Msg.startView L v cn ∈ s.msgs

/-- View `v` started from log `L`. -/
def StartLog (s : Sys c Cmd) (v : Nat) (L : List Cmd) : Prop :=
  (v = 0 ∧ L = []) ∨ ∃ cn, Msg.startView L v cn ∈ s.msgs

/--
The first `k` entries of view `w`'s log are chosen: the leader and `n / 2`
PREPAREOKs for entry `k` hold them.
-/
def Chosen (s : Sys c Cmd) (VL : Nat → List Cmd) (w k : Nat) : Prop :=
  k = 0 ∨
    (Started s w ∧ k ≤ (VL w).length ∧
      card (s.msgs.filter (isPrepareOkFor w k)) ≥ c.numProcesses / 2)

/-- What each message in the network attests. -/
def MsgInv (s : Sys c Cmd) (VL : Nat → List Cmd) : Msg Cmd → Prop
  | .prepare cmd v cn ln =>
    Started s v ∧ 1 ≤ ln ∧ ln ≤ (VL v).length ∧ (VL v)[ln - 1]? = some cmd ∧ cn < ln ∧
      ∃ w ≤ v, Chosen s VL w cn
  | .prepareOk q w k =>
    ∃ p : Fin c.numProcesses, p.val = q ∧ q ≠ w % c.numProcesses ∧ Started s w ∧
      k ≤ (VL w).length ∧ w ≤ (s.procs p).lastActiveViewNum ∧
      ((s.procs p).lastActiveViewNum = w → k ≤ (s.procs p).log.length)
  | .commit v cn => ∃ w ≤ v, Chosen s VL w cn
  | .startViewChange _ _ => True
  | .doViewChange q v L cn lav =>
    ∃ p : Fin c.numProcesses, p.val = q ∧ lav < v ∧ v ≤ (s.procs p).viewNum ∧
      L <+: VL lav ∧ (lav % c.numProcesses = q → L = VL lav) ∧
      (∃ L₀, StartLog s lav L₀ ∧ L₀ <+: L) ∧ cn ≤ L.length ∧
      (∃ w ≤ lav, Chosen s VL w cn) ∧
      (∀ w k, Msg.prepareOk q w k ∈ s.msgs → w < v → w ≤ lav ∧ (w = lav → k ≤ L.length)) ∧
      (∀ w, Started s w → w % c.numProcesses = q → w < v → w ≤ lav) ∧
      (∀ L' cn' lav', Msg.doViewChange q v L' cn' lav' ∈ s.msgs →
        L' = L ∧ cn' = cn ∧ lav' = lav)
  | .startView L v cn =>
    0 < v ∧ L <+: VL v ∧
      (∀ L' cn', Msg.startView L' v cn' ∈ s.msgs → L' = L ∧ cn' = cn) ∧
      ∃ Q : List (Msg Cmd), (∀ m ∈ Q, m ∈ s.msgs ∧ isDoViewChangeFor v m = true) ∧
        card Q ≥ c.numProcesses / 2 + 1 ∧
        ∃ d lavd, Msg.doViewChange d v L cn lavd ∈ Q ∧
          ∀ q L₂ cn₂ lav₂, Msg.doViewChange q v L₂ cn₂ lav₂ ∈ Q →
            lavd > lav₂ ∨ (lavd = lav₂ ∧ L.length ≥ L₂.length)
  | .recovery _ _ => False
  | .recoveryResponseLeader .. => False
  | .recoveryResponse .. => False

/-- The inductive invariant, for behaviours without failures. -/
structure Inv (s : Sys c Cmd) (VL : Nat → List Cmd) : Prop where
  not_recovering : ∀ p, (s.procs p).status ≠ .recovering
  lav_le_view : ∀ p, (s.procs p).lastActiveViewNum ≤ (s.procs p).viewNum
  normal_iff : ∀ p,
    (s.procs p).status = .normal ↔ (s.procs p).lastActiveViewNum = (s.procs p).viewNum
  log_prefix : ∀ p, (s.procs p).log <+: VL (s.procs p).lastActiveViewNum
  leader_log : ∀ p, (s.procs p).lastActiveViewNum % c.numProcesses = p.val →
    (s.procs p).log = VL (s.procs p).lastActiveViewNum
  start_log : ∀ p, ∃ L, StartLog s (s.procs p).lastActiveViewNum L ∧ L <+: (s.procs p).log
  commit_le : ∀ p, (s.procs p).commitNum ≤ (s.procs p).log.length
  commit_chosen : ∀ p, ∃ w ≤ (s.procs p).lastActiveViewNum, Chosen s VL w (s.procs p).commitNum
  no_dvc : ∀ p, (s.procs p).status = .viewChange →
    ∀ L cn lav, Msg.doViewChange p.val (s.procs p).viewNum L cn lav ∉ s.msgs
  leader_started : ∀ p w, Started s w → w % c.numProcesses = p.val →
    w ≤ (s.procs p).lastActiveViewNum
  started_nodup : ∀ v, Started s v → (VL v).Nodup
  msg_inv : ∀ m ∈ s.msgs, MsgInv s VL m

/-! ## Messages by kind -/

/-- The sender of a PREPAREOK or DO-VIEW-CHANGE. -/
def sender : Msg Cmd → Nat
  | .prepareOk q _ _ => q
  | .doViewChange q _ _ _ _ => q
  | _ => 0

theorem of_mem_okFilter {s : Sys c Cmd} {w k : Nat} {m : Msg Cmd}
    (h : m ∈ s.msgs.filter (isPrepareOkFor w k)) :
    ∃ q, m = .prepareOk q w k ∧ Msg.prepareOk q w k ∈ s.msgs := by
  obtain ⟨hm, hf⟩ := List.mem_filter.mp h
  cases m with
  | prepareOk q w' k' =>
    simp only [isPrepareOkFor, Bool.and_eq_true, beq_iff_eq] at hf
    obtain ⟨rfl, rfl⟩ := hf
    exact ⟨q, rfl, hm⟩
  | _ => simp [isPrepareOkFor] at hf

theorem of_isDoViewChangeFor {v : Nat} {m : Msg Cmd} (h : isDoViewChangeFor v m = true) :
    ∃ q L cn lav, m = .doViewChange q v L cn lav := by
  cases m with
  | doViewChange q v' L cn lav =>
    simp only [isDoViewChangeFor, beq_iff_eq] at h
    exact ⟨q, L, cn, lav, by rw [h]⟩
  | _ => simp [isDoViewChangeFor] at h

theorem startLog_started {s : Sys c Cmd} {v : Nat} {L : List Cmd} (h : StartLog s v L) :
    Started s v := by
  rcases h with ⟨h, _⟩ | ⟨cn, h⟩
  · exact Or.inl h
  · exact Or.inr ⟨L, cn, h⟩

theorem startLog_of_started {s : Sys c Cmd} {v : Nat} (h : Started s v) :
    ∃ L, StartLog s v L := by
  rcases h with h | ⟨L, cn, h⟩
  · exact ⟨[], Or.inl ⟨h, rfl⟩⟩
  · exact ⟨L, Or.inr ⟨cn, h⟩⟩

/-! ## Quorum intersection -/

section quorum

variable {s : Sys c Cmd} {VL : Nat → List Cmd}

/--
A DO-VIEW-CHANGE quorum for `v` and the majority that chose the first `k`
entries of view `w < v` share a process. Its DO-VIEW-CHANGE reports a last
normal view of at least `w`, and if exactly `w`, a log of at least `k`
entries.
-/
theorem quorum_meets_chosen (h : Inv s VL) {v w k : Nat} {Q : List (Msg Cmd)}
    (hQ : ∀ m ∈ Q, m ∈ s.msgs ∧ isDoViewChangeFor v m = true)
    (hcard : card Q ≥ c.numProcesses / 2 + 1)
    (hstarted : Started s w) (hk : k ≤ (VL w).length)
    (hoks : card (s.msgs.filter (isPrepareOkFor w k)) ≥ c.numProcesses / 2) (hwv : w < v) :
    ∃ r L cn lav, Msg.doViewChange r v L cn lav ∈ Q ∧ w ≤ lav ∧ (w = lav → k ≤ L.length) := by
  -- The senders of the DO-VIEW-CHANGE quorum.
  obtain ⟨D, hDnd, hDlen, hD⟩ := exists_nodup_image (f := sender) (l := Q) (by
    intro a ha b hb hab
    obtain ⟨q, L, cn, lav, rfl⟩ := of_isDoViewChangeFor (hQ a ha).2
    obtain ⟨q', L', cn', lav', rfl⟩ := of_isDoViewChangeFor (hQ b hb).2
    simp only [sender] at hab
    subst hab
    obtain ⟨_, _, _, _, _, _, _, _, _, _, _, huniq⟩ := h.msg_inv _ (hQ _ ha).1
    obtain ⟨rfl, rfl, rfl⟩ := huniq _ _ _ (hQ _ hb).1
    rfl)
  -- The senders of the PREPAREOKs.
  obtain ⟨P, hPnd, hPlen, hP⟩ :=
    exists_nodup_image (f := sender) (l := s.msgs.filter (isPrepareOkFor w k)) (by
      intro a ha b hb hab
      obtain ⟨q, rfl, _⟩ := of_mem_okFilter ha
      obtain ⟨q', rfl, _⟩ := of_mem_okFilter hb
      simp only [sender] at hab
      rw [hab])
  have hlead : w % c.numProcesses ∉ P := by
    intro hmem
    obtain ⟨m, hm, hsend⟩ := hP _ hmem
    obtain ⟨q, rfl, hq⟩ := of_mem_okFilter hm
    obtain ⟨_, _, hne, _⟩ := h.msg_inv _ hq
    exact hne hsend
  have hbound : ∀ x ∈ w % c.numProcesses :: P, x < c.numProcesses := by
    intro x hx
    rcases List.mem_cons.mp hx with rfl | hx
    · exact Nat.mod_lt _ c.numProcesses_pos
    · obtain ⟨m, hm, rfl⟩ := hP _ hx
      obtain ⟨q, rfl, hq⟩ := of_mem_okFilter hm
      obtain ⟨p, rfl, _⟩ := h.msg_inv _ hq
      exact p.isLt
  have hboundD : ∀ x ∈ D, x < c.numProcesses := by
    intro x hx
    obtain ⟨m, hm, rfl⟩ := hD _ hx
    obtain ⟨q, L, cn, lav, rfl⟩ := of_isDoViewChangeFor (hQ m hm).2
    obtain ⟨p, rfl, _⟩ := h.msg_inv _ (hQ _ hm).1
    exact p.isLt
  obtain ⟨r, hrD, hrP⟩ := pigeonhole hDnd (List.nodup_cons.mpr ⟨hlead, hPnd⟩) hboundD hbound
    (by simp only [List.length_cons]; omega)
  obtain ⟨m, hm, hsend⟩ := hD _ hrD
  obtain ⟨q, L, cn, lav, rfl⟩ := of_isDoViewChangeFor (hQ m hm).2
  simp only [sender] at hsend
  subst hsend
  obtain ⟨p, hp, _, _, _, hlead_log, _, _, _, hhist, hleader, _⟩ := h.msg_inv _ (hQ _ hm).1
  refine ⟨q, L, cn, lav, hm, ?_⟩
  rcases List.mem_cons.mp hrP with hr | hr
  · -- The leader of `w`.
    have hwl := hleader w hstarted hr.symm hwv
    refine ⟨hwl, fun hw => ?_⟩
    subst hw
    rw [hlead_log hr.symm]
    exact hk
  · obtain ⟨m', hm', hsend'⟩ := hP _ hr
    obtain ⟨q', rfl, hq'⟩ := of_mem_okFilter hm'
    simp only [sender] at hsend'
    subst hsend'
    exact hhist w k hq' hwv

/--
VR Revisited §8.1: entries chosen in view `w` are in the log every later
view starts from.
-/
theorem chosen_prefix (h : Inv s VL) (v : Nat) :
    ∀ w k L, Chosen s VL w k → w < v → StartLog s v L → (VL w).take k <+: L := by
  intro w k L hch hwv hsl
  rcases hch with rfl | ⟨hstarted, hk, hoks⟩
  · simp
  rcases hsl with ⟨rfl, _⟩ | ⟨cn, hsv⟩
  · omega
  obtain ⟨_, _, _, Q, hQ, hcard, d, lavd, hd, hmax⟩ := h.msg_inv _ hsv
  obtain ⟨r, Lr, cnr, lavr, hr, hwr, hwk⟩ := quorum_meets_chosen h hQ hcard hstarted hk hoks hwv
  obtain ⟨_, _, hlt, _, hpre, _, ⟨L₀, hL₀, hL₀L⟩, _⟩ := h.msg_inv _ (hQ _ hd).1
  rcases hmax r Lr cnr lavr hr with hgt | ⟨heq, hlen⟩
  · -- The new view starts from a log of a later view: by induction.
    have hw : w < lavd := Nat.lt_of_le_of_lt hwr hgt
    have ih := chosen_prefix h lavd w k L₀ (Or.inr ⟨hstarted, hk, hoks⟩) hw hL₀
    exact ih.trans hL₀L
  · -- It starts from the longest log of view `w` itself.
    subst heq
    rcases Nat.lt_or_ge w lavd with hw | hw
    · have ih := chosen_prefix h lavd w k L₀ (Or.inr ⟨hstarted, hk, hoks⟩) hw hL₀
      exact ih.trans hL₀L
    · have hweq : w = lavd := Nat.le_antisymm hwr hw
      have hkL : k ≤ L.length := Nat.le_trans (hwk hweq) hlen
      subst hweq
      rw [take_eq_of_prefix hpre hkL]
      exact List.take_prefix _ _
termination_by v
decreasing_by all_goals omega

/-! ## Consequences -/

theorem chosen_take_length {w k : Nat} (hch : Chosen s VL w k) : ((VL w).take k).length = k := by
  rcases hch with rfl | ⟨_, hk, _⟩
  · simp
  · simp [List.length_take, Nat.min_eq_left hk]

/-- A process's committed prefix is the chosen prefix of some view's log. -/
theorem committed_eq_chosen (h : Inv s VL) (p : Fin c.numProcesses) :
    ∃ w, Chosen s VL w (s.procs p).commitNum ∧
      committed (s.procs p) = (VL w).take (s.procs p).commitNum := by
  obtain ⟨w, hw, hch⟩ := h.commit_chosen p
  refine ⟨w, hch, ?_⟩
  unfold committed
  rcases Nat.lt_or_ge w (s.procs p).lastActiveViewNum with hlt | hge
  · obtain ⟨L, hsl, hL⟩ := h.start_log p
    have hpre := (chosen_prefix h _ w _ L hch hlt hsl).trans hL
    have := take_length_of_prefix hpre
    rw [chosen_take_length hch] at this
    exact this
  · have hweq : w = (s.procs p).lastActiveViewNum := Nat.le_antisymm hw hge
    subst hweq
    exact (take_eq_of_prefix (h.log_prefix p) (h.commit_le p)).symm

/-- Chosen prefixes of view logs are prefix-comparable. -/
theorem chosen_comparable (h : Inv s VL) {w₁ k₁ w₂ k₂ : Nat} (h₁ : Chosen s VL w₁ k₁)
    (h₂ : Chosen s VL w₂ k₂) :
    (VL w₁).take k₁ <+: (VL w₂).take k₂ ∨ (VL w₂).take k₂ <+: (VL w₁).take k₁ := by
  -- With `w₁ < w₂`, both are prefixes of view `w₂`'s log.
  have hlt : ∀ {a b ka kb}, Chosen s VL a ka → Chosen s VL b kb → a < b →
      (VL a).take ka <+: (VL b).take kb ∨ (VL b).take kb <+: (VL a).take ka := by
    intro a b ka kb ha hb hab
    rcases hb with rfl | ⟨hstarted, _, _⟩
    · exact Or.inr (by simp)
    obtain ⟨L, hsl⟩ := startLog_of_started hstarted
    have hpa := chosen_prefix h b a ka L ha hab hsl
    rcases hsl with ⟨rfl, _⟩ | ⟨cn, hsv⟩
    · omega
    obtain ⟨_, hLb, _⟩ := h.msg_inv _ hsv
    exact prefix_comparable (hpa.trans hLb) (List.take_prefix _ _)
  rcases Nat.lt_trichotomy w₁ w₂ with hw | rfl | hw
  · exact hlt h₁ h₂ hw
  · exact prefix_comparable (List.take_prefix _ _) (List.take_prefix _ _)
  · exact (hlt h₂ h₁ hw).symm

theorem inv_prefixLogConsistency {s : State c Cmd} (h : Inv s.toSys VL) :
    PrefixLogConsistency s := by
  intro a b
  obtain ⟨wa, ha, hca⟩ := committed_eq_chosen h a
  obtain ⟨wb, hb, hcb⟩ := committed_eq_chosen h b
  show committed (s.procs a) <+: committed (s.procs b) ∨ committed (s.procs b) <+: committed (s.procs a)
  rw [hca, hcb]
  exact chosen_comparable h ha hb

theorem inv_viewNumCommitNumInv {s : State c Cmd} (h : Inv s.toSys VL) :
    ViewNumCommitNumInv s := by
  intro a b _ hna hnb hview
  have hla := (h.normal_iff a).mp hna
  have hlb := (h.normal_iff b).mp hnb
  obtain ⟨w, hw, hch⟩ := h.commit_chosen a
  obtain ⟨L, hsl, hL⟩ := h.start_log b
  have hlt : w < (s.procs b).lastActiveViewNum := by
    show w < (s.toSys.procs b).lastActiveViewNum
    omega
  have hpre := (chosen_prefix h _ w _ L hch hlt hsl).trans hL
  have := hpre.length_le
  rw [chosen_take_length hch] at this
  exact this

theorem inv_log_nodup (h : Inv s VL) (p : Fin c.numProcesses) : (s.procs p).log.Nodup := by
  obtain ⟨L, hsl, _⟩ := h.start_log p
  exact (h.log_prefix p).sublist.nodup (h.started_nodup _ (startLog_started hsl))

end quorum

end VsrTla
