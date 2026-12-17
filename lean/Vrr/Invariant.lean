/-
The inductive invariant of the VR Revisited model, for behaviours without
crashes, and what it implies: S1–S4, I2, I6 and duplicate-free logs.

As for the TLA+ port, the invariant is about a state together with a ghost
`VL : Nat → List Cmd`, the log of each view: what `primary(v)` holds while
it is normal in `v`, frozen once it leaves.

The argument is VR Revisited §8.1. The first `k` entries of view `w` are
*chosen* once the primary of `w` and `f` backups whose PREPARE-OKs cover op
`k` hold them (`Chosen`, §5.4). The DO-VIEW-CHANGE quorum of any later view
shares a replica with them, so the log that view starts from contains those
entries (`chosen_prefix`).
-/

import Vrr.Model

set_option linter.unusedSectionVars false

namespace Vrr

open VsrTla (card update take_eq_of_prefix take_length_of_prefix getElem?_of_prefix
  prefix_comparable pigeonhole exists_nodup_image nodup_eraseDups length_le_of_nodup_subset
  nodup_map_of_inj prefix_self)

variable {c : Config} {Cmd : Type} [DecidableEq Cmd]

/-! ## Definitions -/

/-- View `v` has started: it is view 0, or its START-VIEW was sent. -/
def Started (s : Sys c Cmd) (v : Nat) : Prop :=
  v = 0 ∨ ∃ L k, Msg.startView v L k ∈ s.msgs

/-- View `v` started from log `L`. -/
def StartLog (s : Sys c Cmd) (v : Nat) (L : List Cmd) : Prop :=
  (v = 0 ∧ L = []) ∨ ∃ k, Msg.startView v L k ∈ s.msgs

/--
The first `k` entries of view `w`'s log are chosen: the primary of `w` and
`f` backups whose PREPARE-OKs for `w` cover op `k` hold them.
-/
def Chosen (s : Sys c Cmd) (VL : Nat → List Cmd) (w k : Nat) : Prop :=
  k = 0 ∨
    (Started s w ∧ k ≤ (VL w).length ∧ card (ackers s w k (primary c w).val) ≥ c.f)

/-- What each message in the network attests. -/
def MsgInv (s : Sys c Cmd) (VL : Nat → List Cmd) : Msg Cmd → Prop
  | .prepare v cmd n k =>
    Started s v ∧ 1 ≤ n ∧ n ≤ (VL v).length ∧ (VL v)[n - 1]? = some cmd ∧ k < n ∧
      ∃ w ≤ v, Chosen s VL w k
  | .prepareOk v n q =>
    ∃ p : Replica c, p.val = q ∧ Started s v ∧ n ≤ (VL v).length ∧
      v ≤ (s.procs p).lastNormalView ∧
      ((s.procs p).lastNormalView = v → n ≤ (s.procs p).log.length)
  | .commit v k => Started s v ∧ ∃ w ≤ v, Chosen s VL w k
  | .startViewChange _ _ => True
  | .doViewChange v L lnv k q =>
    ∃ p : Replica c, p.val = q ∧ lnv < v ∧ v ≤ (s.procs p).viewNum ∧
      L <+: VL lnv ∧ (primary c lnv = p → L = VL lnv) ∧
      (∃ L₀, StartLog s lnv L₀ ∧ L₀ <+: L) ∧ k ≤ L.length ∧
      (∃ w ≤ lnv, Chosen s VL w k) ∧
      (∀ w n, Msg.prepareOk w n q ∈ s.msgs → w < v → w ≤ lnv ∧ (w = lnv → n ≤ L.length)) ∧
      (∀ w, Started s w → primary c w = p → w < v → w ≤ lnv) ∧
      (∀ L' lnv' k', Msg.doViewChange v L' lnv' k' q ∈ s.msgs →
        L' = L ∧ lnv' = lnv ∧ k' = k)
  | .startView v L k =>
    0 < v ∧ L <+: VL v ∧
      (∀ L' k', Msg.startView v L' k' ∈ s.msgs → L' = L ∧ k' = k) ∧
      k ≤ L.length ∧ (∃ w ≤ v, Chosen s VL w k) ∧
      ∃ Q : List (Msg Cmd), (∀ m ∈ Q, m ∈ s.msgs ∧ isDoViewChangeFor v m = true) ∧
        (Q.map dvcSender).Nodup ∧ c.f + 1 ≤ Q.length ∧
        ∃ lnv k₀ j, Msg.doViewChange v L lnv k₀ j ∈ Q ∧
          ∀ L₂ lnv₂ k₂ j₂, Msg.doViewChange v L₂ lnv₂ k₂ j₂ ∈ Q →
            lnv₂ < lnv ∨ (lnv₂ = lnv ∧ L₂.length ≤ L.length)
  | .getState _ _ _ => True
  | .newState v l n k _ =>
    Started s v ∧ ∃ R, R <+: VL v ∧ R.length = n ∧ l.length ≤ n ∧
      l = R.drop (n - l.length) ∧ (∃ L₀, StartLog s v L₀ ∧ L₀ <+: R) ∧ k ≤ n ∧
      ∃ w ≤ v, Chosen s VL w k
  | .recovery _ _ => False
  | .recoveryResponse _ _ _ _ _ => False

/-- The inductive invariant, for behaviours without crashes. -/
structure Inv (s : Sys c Cmd) (VL : Nat → List Cmd) : Prop where
  not_recovering : ∀ p, (s.procs p).status ≠ .recovering
  lnv_le_view : ∀ p, (s.procs p).lastNormalView ≤ (s.procs p).viewNum
  normal_iff : ∀ p,
    (s.procs p).status = .normal ↔ (s.procs p).lastNormalView = (s.procs p).viewNum
  log_prefix : ∀ p, (s.procs p).log <+: VL (s.procs p).lastNormalView
  leader_log : ∀ p, primary c (s.procs p).lastNormalView = p →
    (s.procs p).log = VL (s.procs p).lastNormalView
  start_log : ∀ p, ∃ L, StartLog s (s.procs p).lastNormalView L ∧ L <+: (s.procs p).log
  commit_le : ∀ p, (s.procs p).commitNum ≤ (s.procs p).log.length
  commit_chosen : ∀ p, ∃ w ≤ (s.procs p).lastNormalView, Chosen s VL w (s.procs p).commitNum
  no_dvc : ∀ p, (s.procs p).status = .viewChange → (s.procs p).dvcSent = false →
    ∀ L lnv k, Msg.doViewChange (s.procs p).viewNum L lnv k p.val ∉ s.msgs
  own_dvc : ∀ p, (s.procs p).status = .viewChange → (s.procs p).dvcSent = true →
    ∃ k ≥ (s.procs p).commitNum,
      Msg.doViewChange (s.procs p).viewNum (s.procs p).log (s.procs p).lastNormalView k p.val ∈
        s.msgs
  leader_started : ∀ p w, Started s w → primary c w = p → w ≤ (s.procs p).lastNormalView
  started_nodup : ∀ v, Started s v → (VL v).Nodup
  msg_inv : ∀ m ∈ s.msgs, MsgInv s VL m

/-! ## Messages by kind -/

theorem mem_ackers {s : Sys c Cmd} {v k pv x : Nat} :
    x ∈ ackers s v k pv ↔ ∃ n, Msg.prepareOk v n x ∈ s.msgs ∧ k ≤ n ∧ x ≠ pv := by
  unfold ackers
  rw [List.mem_filterMap]
  constructor
  · rintro ⟨m, hm, hf⟩
    cases m with
    | prepareOk v' n q =>
      simp only [ackFrom] at hf
      split at hf
      · rename_i hc
        obtain ⟨rfl, hk, hq⟩ := hc
        cases hf
        exact ⟨n, hm, hk, hq⟩
      · cases hf
    | _ => simp [ackFrom] at hf
  · rintro ⟨n, hm, hk, hx⟩
    exact ⟨_, hm, by simp [ackFrom, hk, hx]⟩

theorem ackers_append {s s' : Sys c Cmd} {new : List (Msg Cmd)} (h : s'.msgs = s.msgs ++ new)
    (v k pv : Nat) : card (ackers s v k pv) ≤ card (ackers s' v k pv) := by
  apply VsrTla.card_mono
  intro x hx
  obtain ⟨n, hm, hk, hne⟩ := mem_ackers.mp hx
  exact mem_ackers.mpr ⟨n, by rw [h]; exact List.mem_append_left _ hm, hk, hne⟩

theorem of_isDoViewChangeFor {v : Nat} {m : Msg Cmd} (h : isDoViewChangeFor v m = true) :
    ∃ L lnv k j, m = .doViewChange v L lnv k j := by
  cases m with
  | doViewChange v' L lnv k j =>
    simp only [isDoViewChangeFor, beq_iff_eq] at h
    exact ⟨L, lnv, k, j, by rw [h]⟩
  | _ => simp [isDoViewChangeFor] at h

theorem startLog_started {s : Sys c Cmd} {v : Nat} {L : List Cmd} (h : StartLog s v L) :
    Started s v := by
  rcases h with ⟨h, _⟩ | ⟨k, h⟩
  · exact Or.inl h
  · exact Or.inr ⟨L, k, h⟩

theorem startLog_of_started {s : Sys c Cmd} {v : Nat} (h : Started s v) :
    ∃ L, StartLog s v L := by
  rcases h with h | ⟨L, k, h⟩
  · exact ⟨[], Or.inl ⟨h, rfl⟩⟩
  · exact ⟨L, Or.inr ⟨k, h⟩⟩

/-! ## Quorum intersection -/

section quorum

variable {s : Sys c Cmd} {VL : Nat → List Cmd}

/-- A set of DO-VIEW-CHANGEs for view `v` from `f + 1` different replicas (§6.3). -/
structure DvcQuorum (s : Sys c Cmd) (v : Nat) (Q : List (Msg Cmd)) : Prop where
  mem : ∀ m ∈ Q, m ∈ s.msgs ∧ isDoViewChangeFor v m = true
  nodup : (Q.map dvcSender).Nodup
  size : c.f + 1 ≤ Q.length

/--
A DO-VIEW-CHANGE quorum for `v` and the replicas that chose the first `k`
entries of view `w < v` share a replica. Its DO-VIEW-CHANGE reports a last
normal view of at least `w`, and if exactly `w`, a log of at least `k`
entries.
-/
theorem quorum_meets_chosen (h : Inv s VL) {v w k : Nat} {Q : List (Msg Cmd)}
    (hQ : DvcQuorum s v Q) (hstarted : Started s w) (hk : k ≤ (VL w).length)
    (hacks : card (ackers s w k (primary c w).val) ≥ c.f) (hwv : w < v) :
    ∃ L lnv k' r, Msg.doViewChange v L lnv k' r ∈ Q ∧ w ≤ lnv ∧ (w = lnv → k ≤ L.length) := by
  let A := (ackers s w k (primary c w).val).eraseDups
  have hAnd : A.Nodup := nodup_eraseDups _
  have hAmem : ∀ x ∈ A, ∃ n, Msg.prepareOk w n x ∈ s.msgs ∧ k ≤ n ∧ x ≠ (primary c w).val :=
    fun x hx => mem_ackers.mp (List.mem_eraseDups.mp hx)
  have hPnd : ((primary c w).val :: A).Nodup := by
    refine List.nodup_cons.mpr ⟨fun hmem => ?_, hAnd⟩
    obtain ⟨_, _, _, hne⟩ := hAmem _ hmem
    exact hne rfl
  have hPb : ∀ x ∈ (primary c w).val :: A, x < c.n := by
    intro x hx
    rcases List.mem_cons.mp hx with rfl | hx
    · exact (primary c w).isLt
    · obtain ⟨n, hm, _⟩ := hAmem x hx
      obtain ⟨p, rfl, _⟩ := h.msg_inv _ hm
      exact p.isLt
  have hDb : ∀ x ∈ Q.map dvcSender, x < c.n := by
    intro x hx
    obtain ⟨m, hm, rfl⟩ := List.mem_map.mp hx
    obtain ⟨L, lnv, k', j, rfl⟩ := of_isDoViewChangeFor (hQ.mem m hm).2
    obtain ⟨p, rfl, _⟩ := h.msg_inv _ (hQ.mem _ hm).1
    exact p.isLt
  have hlen : c.n < (Q.map dvcSender).length + ((primary c w).val :: A).length := by
    simp only [List.length_map, List.length_cons]
    have := hQ.size
    have : A.length ≥ c.f := hacks
    unfold Config.n
    omega
  obtain ⟨r, hrD, hrP⟩ := pigeonhole hQ.nodup hPnd hDb hPb hlen
  obtain ⟨m, hm, hsend⟩ := List.mem_map.mp hrD
  obtain ⟨L, lnv, k', j, rfl⟩ := of_isDoViewChangeFor (hQ.mem m hm).2
  simp only [dvcSender] at hsend
  subst hsend
  obtain ⟨p, hp, _, _, _, hlead, _, _, _, hhist, hleader, _⟩ := h.msg_inv _ (hQ.mem _ hm).1
  refine ⟨L, lnv, k', j, hm, ?_⟩
  rcases List.mem_cons.mp hrP with hr | hr
  · have hpw : primary c w = p := Fin.ext (by rw [hp, hr])
    have hwl := hleader w hstarted hpw hwv
    refine ⟨hwl, fun hw => ?_⟩
    subst hw
    rw [hlead hpw]
    exact hk
  · obtain ⟨n, hok, hkn, _⟩ := hAmem _ hr
    obtain ⟨hwl, hn⟩ := hhist w n hok hwv
    exact ⟨hwl, fun hw => Nat.le_trans hkn (hn hw)⟩

/--
The log chosen from a DO-VIEW-CHANGE quorum for `v` contains every prefix
chosen in a view before `v`, given that the logs views before `v` started
from do (`ih`).
-/
theorem quorum_prefix (h : Inv s VL) {v : Nat}
    (ih : ∀ u < v, ∀ w k L₀, Chosen s VL w k → w < u → StartLog s u L₀ →
      (VL w).take k <+: L₀)
    {Q : List (Msg Cmd)} (hQ : DvcQuorum s v Q) {L : List Cmd} {lnvd kd jd : Nat}
    (hd : Msg.doViewChange v L lnvd kd jd ∈ Q)
    (hmax : ∀ L₂ lnv₂ k₂ j₂, Msg.doViewChange v L₂ lnv₂ k₂ j₂ ∈ Q →
      lnv₂ < lnvd ∨ (lnv₂ = lnvd ∧ L₂.length ≤ L.length))
    {w k : Nat} (hch : Chosen s VL w k) (hwv : w < v) : (VL w).take k <+: L := by
  rcases hch with rfl | ⟨hstarted, hk, hacks⟩
  · simp
  obtain ⟨Lr, lnvr, kr, r, hr, hwr, hwk⟩ := quorum_meets_chosen h hQ hstarted hk hacks hwv
  obtain ⟨_, _, hlt, _, hpre, _, ⟨L₀, hsl₀, hL₀⟩, _⟩ := h.msg_inv _ (hQ.mem _ hd).1
  have hch : Chosen s VL w k := Or.inr ⟨hstarted, hk, hacks⟩
  rcases Nat.lt_or_ge w lnvd with hw | hw
  · exact (ih lnvd hlt w k L₀ hch hw hsl₀).trans hL₀
  · rcases hmax Lr lnvr kr r hr with hgt | ⟨heq, hlen⟩
    · omega
    · have hweq : w = lnvd := by omega
      subst hweq
      have hkL : k ≤ L.length := Nat.le_trans (hwk heq.symm) hlen
      rw [take_eq_of_prefix hpre hkL]
      exact List.take_prefix _ _

/--
VR Revisited §8.1: entries chosen in view `w` are in the log every later
view starts from.
-/
theorem chosen_prefix (h : Inv s VL) (v : Nat) :
    ∀ w k L, Chosen s VL w k → w < v → StartLog s v L → (VL w).take k <+: L := by
  intro w k L hch hwv hsl
  rcases hsl with ⟨rfl, _⟩ | ⟨k₀, hsv⟩
  · omega
  obtain ⟨_, _, _, _, _, Q, hQm, hQnd, hQs, lnvd, kd, jd, hd, hmax⟩ := h.msg_inv _ hsv
  exact quorum_prefix h (fun u hu => chosen_prefix h u) ⟨hQm, hQnd, hQs⟩ hd hmax hch hwv
termination_by v

/-! ## Consequences -/

theorem chosen_take_length {w k : Nat} (hch : Chosen s VL w k) : ((VL w).take k).length = k := by
  rcases hch with rfl | ⟨_, hk, _⟩
  · simp
  · simp [List.length_take, Nat.min_eq_left hk]

/-- A chosen prefix of view `w` is in the log of every replica last normal in `w` or later. -/
theorem chosen_in_log (h : Inv s VL) {w k : Nat} (hch : Chosen s VL w k)
    (p : Replica c) (hw : w ≤ (s.procs p).lastNormalView)
    (hlen : w = (s.procs p).lastNormalView → k ≤ (s.procs p).log.length) :
    (VL w).take k <+: (s.procs p).log := by
  rcases Nat.lt_or_ge w (s.procs p).lastNormalView with hlt | hge
  · obtain ⟨L, hsl, hL⟩ := h.start_log p
    exact (chosen_prefix h _ w k L hch hlt hsl).trans hL
  · have hweq : w = (s.procs p).lastNormalView := Nat.le_antisymm hw hge
    have := hlen hweq
    subst hweq
    rw [take_eq_of_prefix (h.log_prefix p) this]
    exact List.take_prefix _ _

/-- A replica's committed prefix is the chosen prefix of some view's log. -/
theorem committed_eq_chosen (h : Inv s VL) (p : Replica c) :
    ∃ w ≤ (s.procs p).lastNormalView, Chosen s VL w (s.procs p).commitNum ∧
      committed (s.procs p) = (VL w).take (s.procs p).commitNum := by
  obtain ⟨w, hw, hch⟩ := h.commit_chosen p
  refine ⟨w, hw, hch, ?_⟩
  have hpre := chosen_in_log h hch p hw (fun _ => h.commit_le p)
  have := take_length_of_prefix hpre
  rw [chosen_take_length hch] at this
  exact this

/-- Chosen prefixes of view logs are prefix-comparable. -/
theorem chosen_comparable (h : Inv s VL) {w₁ k₁ w₂ k₂ : Nat} (h₁ : Chosen s VL w₁ k₁)
    (h₂ : Chosen s VL w₂ k₂) :
    (VL w₁).take k₁ <+: (VL w₂).take k₂ ∨ (VL w₂).take k₂ <+: (VL w₁).take k₁ := by
  have hlt : ∀ {a b ka kb}, Chosen s VL a ka → Chosen s VL b kb → a < b →
      (VL a).take ka <+: (VL b).take kb ∨ (VL b).take kb <+: (VL a).take ka := by
    intro a b ka kb ha hb hab
    rcases hb with rfl | ⟨hstarted, _, _⟩
    · exact Or.inr (by simp)
    obtain ⟨L, hsl⟩ := startLog_of_started hstarted
    have hpa := chosen_prefix h b a ka L ha hab hsl
    rcases hsl with ⟨rfl, _⟩ | ⟨k, hsv⟩
    · omega
    obtain ⟨_, hLb, _⟩ := h.msg_inv _ hsv
    exact prefix_comparable (hpa.trans hLb) (List.take_prefix _ _)
  rcases Nat.lt_trichotomy w₁ w₂ with hw | rfl | hw
  · exact hlt h₁ h₂ hw
  · exact prefix_comparable (List.take_prefix _ _) (List.take_prefix _ _)
  · exact (hlt h₂ h₁ hw).symm

theorem inv_agreement (h : Inv s VL) : Agreement s := by
  intro a b
  obtain ⟨wa, _, ha, hca⟩ := committed_eq_chosen h a
  obtain ⟨wb, _, hb, hcb⟩ := committed_eq_chosen h b
  rw [hca, hcb]
  exact chosen_comparable h ha hb

theorem inv_survival (h : Inv s VL) : Survival s := by
  intro a b hnb hlt
  have hlb := (h.normal_iff b).mp hnb
  obtain ⟨w, hw, hch, hca⟩ := committed_eq_chosen h a
  rw [hca]
  exact chosen_in_log h hch b (by omega) (fun e => absurd e (by omega))

end quorum

end Vrr
