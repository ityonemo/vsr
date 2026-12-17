/-
Liveness, the protocol's part: no state the protocol can reach is stuck.

From any reachable state, any `f + 1` replicas `G` can on their own, with the
other replicas silent, reach a view whose primary is in `G`, with every
replica of `G` normal in that view, holding the same log, all of it
committed (`reach_synced`). From there they can commit any new request
(`synced_extend`).

What this leaves to assumptions is the scheduling: that, once the network
among `G` is timely and the other replicas stay silent, timers and message
deliveries happen in an order like the one constructed here (§9.3: "when
timeouts are set well enough"). VR, like every consensus protocol, cannot
guarantee progress in a network that stays asynchronous (FLP).
`Vrr/Temporal.lean` proves the eventual version under such assumptions.

The construction follows §6 and §5:

1. A replica of `G` that is not a normal primary times out, view by view, to
   a view `V` above every view in `G` with `primary V ∈ G` (§6.1). If every
   replica of `G` is a normal primary, the one in the lower view first moves
   to the higher view on its primary's COMMIT (§5.1, §7).
2. The rest of `G` follow it to `V` on its START-VIEW-CHANGE (§6.1).
3. Each sends DO-VIEW-CHANGE (§6.2), and `primary V` starts the view from
   those of `G` (§6.3); the others install it (§6.4).
4. The primary commits the log on the backups' PREPARE-OKs (§5.4), and the
   backups apply its COMMIT (§5.5, §5.6).
-/

import Vrr.Safety

set_option linter.unusedSectionVars false

namespace Vrr

open VsrTla (card update length_le_of_nodup_subset nodup_eraseDups prefix_self)

variable {c : Config} {Cmd : Type} [DecidableEq Cmd]

/-! ## Runs of a set of replicas -/

/-- Steps by replicas in `G` only, none of them a restart. -/
inductive GSteps (G : List (Replica c)) : Sys c Cmd → Sys c Cmd → Prop where
  | refl (s : Sys c Cmd) : GSteps G s s
  | tail {s s' s'' : Sys c Cmd} : GSteps G s s' → (p : Replica c) → p ∈ G → Step p s' s'' →
      GSteps G s s''

namespace GSteps

variable {G : List (Replica c)}

theorem trans {s s' s'' : Sys c Cmd} (h₁ : GSteps G s s') (h₂ : GSteps G s' s'') :
    GSteps G s s'' := by
  induction h₂ with
  | refl => exact h₁
  | tail _ p hp hs ih => exact .tail ih p hp hs

theorem single {s s' : Sys c Cmd} {p : Replica c} (hp : p ∈ G) (h : Step p s s') :
    GSteps G s s' :=
  .tail (.refl s) p hp h

theorem reachable {s s' : Sys c Cmd} (h : GSteps G s s') (hr : Reachable s) : Reachable s' := by
  induction h with
  | refl => exact hr
  | tail _ p _ hs ih => exact .step ih ⟨p, Or.inl hs⟩

end GSteps

/-- A step by `p` from a reachable state only adds messages and changes only `p`. -/
theorem step_frame {s s' : Sys c Cmd} {p : Replica c} (hr : Reachable s) (h : Step p s s') :
    (∀ m ∈ s.msgs, m ∈ s'.msgs) ∧ ∀ q, q ≠ p → s'.procs q = s.procs q := by
  obtain ⟨VL, hinv⟩ := reachable_inv hr
  obtain ⟨_, _, hf, _⟩ := inv_step hinv h
  exact ⟨fun m hm => hf.mem hm, hf.other⟩

theorem GSteps.msgs_mono {G : List (Replica c)} {s s' : Sys c Cmd} (h : GSteps G s s')
    (hr : Reachable s) : ∀ m ∈ s.msgs, m ∈ s'.msgs := by
  induction h with
  | refl => exact fun _ hm => hm
  | tail hg p _ hs ih => exact fun m hm => (step_frame (hg.reachable hr) hs).1 m (ih m hm)

/-! ## The steps used, as functions of the state -/

section doSteps

variable (s : Sys c Cmd) (p : Replica c)

def doSVC (w : Nat) : Sys c Cmd :=
  ⟨update s.procs p
    { s.procs p with
      viewNum := w
      status := .viewChange
      lastNormalView :=
        if (s.procs p).status = .normal then (s.procs p).viewNum else (s.procs p).lastNormalView
      dvcSent := false },
    s.msgs ++ [.startViewChange w p.val]⟩

def doLaterView (w : Nat) : Sys c Cmd :=
  ⟨update s.procs p
    { s.procs p with
      viewNum := w
      status := .viewChange
      lastNormalView := (s.procs p).viewNum
      dvcSent := false },
    s.msgs ++ [.getState w (s.procs p).commitNum p.val]⟩

def doDVC : Sys c Cmd :=
  ⟨update s.procs p { s.procs p with dvcSent := true },
    s.msgs ++ [.doViewChange (s.procs p).viewNum (s.procs p).log (s.procs p).lastNormalView
      (s.procs p).commitNum p.val]⟩

def doStartView (Q : List (Msg Cmd)) (log : List Cmd) : Sys c Cmd :=
  ⟨update s.procs p
    { s.procs p with
      status := .normal
      log := log
      commitNum := (Q.map dvcCommit).foldl max 0
      lastNormalView := (s.procs p).viewNum },
    s.msgs ++ [.startView (s.procs p).viewNum log ((Q.map dvcCommit).foldl max 0)]⟩

def doAcceptStartView (w : Nat) (log : List Cmd) (k : Nat) : Sys c Cmd :=
  ⟨update s.procs p
    { s.procs p with
      log := log
      viewNum := w
      status := .normal
      lastNormalView := w
      commitNum := max (s.procs p).commitNum k },
    s.msgs ++ (if k < log.length then [.prepareOk w log.length p.val] else [])⟩

def doRequest (cmd : Cmd) : Sys c Cmd :=
  ⟨update s.procs p { s.procs p with log := (s.procs p).log ++ [cmd] },
    s.msgs ++ [.prepare (s.procs p).viewNum cmd ((s.procs p).log.length + 1)
      (s.procs p).commitNum]⟩

def doAcceptPrepare (cmd : Cmd) (k : Nat) : Sys c Cmd :=
  ⟨update s.procs p
    { s.procs p with
      log := (s.procs p).log ++ [cmd]
      commitNum := max (s.procs p).commitNum k },
    s.msgs ++ [.prepareOk (s.procs p).viewNum ((s.procs p).log.length + 1) p.val]⟩

def doSetCommit (k : Nat) : Sys c Cmd :=
  ⟨update s.procs p { s.procs p with commitNum := k }, s.msgs⟩

def doSendCommit : Sys c Cmd :=
  ⟨s.procs, s.msgs ++ [.commit (s.procs p).viewNum (s.procs p).commitNum]⟩

end doSteps

@[simp] theorem update_self {α : Type} {f : Replica c → α} {p : Replica c} {x : α} :
    update f p x p = x := by
  simp [update]

@[simp] theorem update_other {α : Type} {f : Replica c → α} {p q : Replica c} {x : α}
    (h : q ≠ p) : update f p x q = f q := by
  simp [update, h]

/-! ## Counting -/

/-- A list that names every replica of `G` but `P` has at least `f` distinct entries. -/
theorem card_ge_of_others {G : List (Replica c)} (hnd : G.Nodup) (hlen : G.length = c.f + 1)
    {P : Replica c} (hP : P ∈ G) {l : List Nat} (hmem : ∀ q ∈ G, q ≠ P → q.val ∈ l) :
    card l ≥ c.f := by
  have hnd' : ((G.erase P).map Fin.val).Nodup :=
    VsrTla.nodup_map_of_inj (hnd.erase P) (fun _ _ _ _ e => Fin.ext e)
  have hsub : ∀ x ∈ (G.erase P).map Fin.val, x ∈ l.eraseDups := by
    intro x hx
    obtain ⟨q, hq, rfl⟩ := List.mem_map.mp hx
    obtain ⟨hne, hq⟩ := (hnd.mem_erase_iff).mp hq
    exact List.mem_eraseDups.mpr (hmem q hq hne)
  have := length_le_of_nodup_subset hnd' (nodup_eraseDups l) hsub
  rw [List.length_map, List.length_erase_of_mem hP, hlen] at this
  exact this

/-! ## Facts about the steps -/

section facts

variable {s : Sys c Cmd} {p q : Replica c}

@[simp] theorem doSVC_msgs (w : Nat) : (doSVC s p w).msgs = s.msgs ++ [.startViewChange w p.val] :=
  rfl
@[simp] theorem doSVC_other (w : Nat) (h : q ≠ p) : (doSVC s p w).procs q = s.procs q := by
  simp [doSVC, h]
@[simp] theorem doSVC_self (w : Nat) :
    ((doSVC s p w).procs p).viewNum = w ∧ ((doSVC s p w).procs p).status = .viewChange ∧
      ((doSVC s p w).procs p).dvcSent = false := by
  simp [doSVC]

end facts

/-! ## Naming the steps -/

section names

variable {s s' : Sys c Cmd} {p : Replica c}

theorem Step.ofClientRequest (h : clientRequest p s s') : Step p s s' := by
  simp only [Step, h, true_or]
theorem Step.ofSendCommit (h : sendCommit p s s') : Step p s s' := by
  simp only [Step, h, true_or, or_true]
theorem Step.ofCommitOps (h : commitOps p s s') : Step p s s' := by
  simp only [Step, h, true_or, or_true]
theorem Step.ofAcceptPrepare (h : acceptPrepare p s s') : Step p s s' := by
  simp only [Step, h, true_or, or_true]
theorem Step.ofAcceptCommit (h : acceptCommit p s s') : Step p s s' := by
  simp only [Step, h, true_or, or_true]
theorem Step.ofTimeout (h : timeout p s s') : Step p s s' := by
  simp only [Step, h, true_or, or_true]
theorem Step.ofHigherViewChange (h : higherViewChange p s s') : Step p s s' := by
  simp only [Step, h, true_or, or_true]
theorem Step.ofSendDoViewChange (h : sendDoViewChange p s s') : Step p s s' := by
  simp only [Step, h, true_or, or_true]
theorem Step.ofStartView (h : startView p s s') : Step p s s' := by
  simp only [Step, h, true_or, or_true]
theorem Step.ofAcceptStartView (h : acceptStartView p s s') : Step p s s' := by
  simp only [Step, h, true_or, or_true]
theorem Step.ofLaterView (h : laterView p s s') : Step p s s' := by
  simp only [Step, h, true_or, or_true]

end names

/-! ## The phases -/

section phases

variable {G : List (Replica c)}

theorem not_recovering_of {s : Sys c Cmd} (hr : Reachable s) (p : Replica c) :
    (s.procs p).status ≠ .recovering := by
  obtain ⟨VL, h⟩ := reachable_inv hr
  exact h.not_recovering p

theorem commit_le_of {s : Sys c Cmd} (hr : Reachable s) (p : Replica c) :
    (s.procs p).commitNum ≤ (s.procs p).log.length := by
  obtain ⟨VL, h⟩ := reachable_inv hr
  exact h.commit_le p

/-- A replica of `G` that is not a normal primary times out `j + 1` times in a row. -/
theorem timeouts {s : Sys c Cmd} {d : Replica c} (hd : d ∈ G) (hr : Reachable s)
    (hnp : ¬ ((s.procs d).status = .normal ∧ isPrimary s d)) (j : Nat) :
    ∃ s', GSteps G s s' ∧ (s'.procs d).viewNum = (s.procs d).viewNum + j + 1 ∧
      (s'.procs d).status = .viewChange ∧ (s'.procs d).dvcSent = false ∧
      Msg.startViewChange ((s.procs d).viewNum + j + 1) d.val ∈ s'.msgs ∧
      (∀ q, q ≠ d → s'.procs q = s.procs q) := by
  induction j with
  | zero =>
    refine ⟨doSVC s d ((s.procs d).viewNum + 1), GSteps.single hd (Step.ofTimeout
      ⟨hnp, not_recovering_of hr d, Nat.lt_succ_self _, rfl, rfl⟩), ?_⟩
    obtain ⟨hv, hst, hds⟩ := doSVC_self (s := s) (p := d) ((s.procs d).viewNum + 1)
    exact ⟨hv, hst, hds, by simp, fun q hq => doSVC_other _ hq⟩
  | succ j ih =>
    obtain ⟨s1, hg, hv, hst, _, _, hoth⟩ := ih
    have hr1 := hg.reachable hr
    have hnp1 : ¬ ((s1.procs d).status = .normal ∧ isPrimary s1 d) := by
      rw [hst]
      intro h
      cases h.1
    refine ⟨doSVC s1 d ((s1.procs d).viewNum + 1), hg.trans (GSteps.single hd (Step.ofTimeout
      ⟨hnp1, not_recovering_of hr1 d, Nat.lt_succ_self _, rfl, rfl⟩)), ?_⟩
    obtain ⟨hv', hst', hds'⟩ := doSVC_self (s := s1) (p := d) ((s1.procs d).viewNum + 1)
    refine ⟨by rw [hv', hv]; omega, hst', hds', by simp [hv]; omega, fun q hq => ?_⟩
    rw [doSVC_other _ hq, hoth q hq]

/-- In view `V`, has started a view change and sent its START-VIEW-CHANGE. -/
def AtV (s : Sys c Cmd) (V : Nat) (q : Replica c) : Prop :=
  (s.procs q).viewNum = V ∧ (s.procs q).status = .viewChange ∧ (s.procs q).dvcSent = false ∧
    Msg.startViewChange V q.val ∈ s.msgs

/-- In view `V`, has sent its START-VIEW-CHANGE and DO-VIEW-CHANGE. -/
def SentV (s : Sys c Cmd) (V : Nat) (q : Replica c) : Prop :=
  (s.procs q).viewNum = V ∧ (s.procs q).status = .viewChange ∧ (s.procs q).dvcSent = true ∧
    Msg.startViewChange V q.val ∈ s.msgs ∧
    Msg.doViewChange V (s.procs q).log (s.procs q).lastNormalView (s.procs q).commitNum q.val ∈
      s.msgs

/--
Processing a list of replicas one at a time: a replica already done is left
alone, the others take one step that does it, and what is done stays done
when other replicas act and messages are added.
-/
theorem forall_list {Pre Post : Sys c Cmd → Replica c → Prop}
    (hstable : ∀ s s' q, Post s q → s'.procs q = s.procs q → (∀ m ∈ s.msgs, m ∈ s'.msgs) →
      Post s' q)
    (hpre_stable : ∀ s s' q, Pre s q → s'.procs q = s.procs q → (∀ m ∈ s.msgs, m ∈ s'.msgs) →
      Pre s' q)
    (hstep : ∀ s q, Reachable s → q ∈ G → Pre s q → ¬ Post s q →
      ∃ s', GSteps G s s' ∧ Post s' q ∧ ∀ r, r ≠ q → s'.procs r = s.procs r)
    (l : List (Replica c)) (hl : ∀ q ∈ l, q ∈ G) :
    ∀ s, Reachable s → (∀ q ∈ l, Pre s q ∨ Post s q) →
      ∃ s', GSteps G s s' ∧ (∀ q ∈ l, Post s' q) ∧ (∀ q, q ∉ l → s'.procs q = s.procs q) := by
  induction l with
  | nil => exact fun s _ _ => ⟨s, .refl s, by simp, fun _ _ => rfl⟩
  | cons q l ih =>
    intro s hr hpre
    obtain ⟨s1, hg1, hq1, hoth1⟩ : ∃ s1, GSteps G s s1 ∧ Post s1 q ∧
        ∀ r, r ≠ q → s1.procs r = s.procs r := by
      by_cases hdone : Post s q
      · exact ⟨s, .refl s, hdone, fun _ _ => rfl⟩
      · exact hstep s q hr (hl q (List.mem_cons_self ..))
          ((hpre q (List.mem_cons_self ..)).resolve_right hdone) hdone
    have hr1 := hg1.reachable hr
    have hmono1 := hg1.msgs_mono hr
    have hpre1 : ∀ r ∈ l, Pre s1 r ∨ Post s1 r := by
      intro r hrl
      by_cases hrq : r = q
      · subst hrq
        exact Or.inr hq1
      · rcases hpre r (List.mem_cons_of_mem _ hrl) with h | h
        · exact Or.inl (hpre_stable s s1 r h (hoth1 r hrq) hmono1)
        · exact Or.inr (hstable s s1 r h (hoth1 r hrq) hmono1)
    obtain ⟨s2, hg2, hpost2, hoth2⟩ := ih (fun r hr => hl r (List.mem_cons_of_mem _ hr)) s1 hr1 hpre1
    refine ⟨s2, hg1.trans hg2, ?_, ?_⟩
    · intro r hr
      rcases List.mem_cons.mp hr with rfl | hr
      · by_cases hrl : r ∈ l
        · exact hpost2 r hrl
        · exact hstable s1 s2 r hq1 (hoth2 r hrl) (hg2.msgs_mono hr1)
      · exact hpost2 r hr
    · intro r hr
      have hrq : r ≠ q := fun e => hr (e ▸ List.mem_cons_self ..)
      rw [hoth2 r (fun h => hr (List.mem_cons_of_mem _ h)), hoth1 r hrq]

/-! ### Moving `G` into view `V` -/

/-- The replicas of `G` below `V` follow a START-VIEW-CHANGE for `V` (§6.1). -/
theorem follow_all {V : Nat} {d : Replica c} (l : List (Replica c)) (hl : ∀ q ∈ l, q ∈ G)
    (s : Sys c Cmd) (hr : Reachable s) (hsvc : Msg.startViewChange V d.val ∈ s.msgs)
    (hpre : ∀ q ∈ l, (s.procs q).viewNum < V ∨ AtV s V q) :
    ∃ s', GSteps G s s' ∧ (∀ q ∈ l, AtV s' V q) ∧ (∀ q, q ∉ l → s'.procs q = s.procs q) := by
  refine forall_list (G := G)
    (Pre := fun s q => (s.procs q).viewNum < V ∧ Msg.startViewChange V d.val ∈ s.msgs)
    (Post := fun s q => AtV s V q) ?_ ?_ ?_ l hl s hr ?_
  · intro s s' q h hq hm
    obtain ⟨h1, h2, h3, h4⟩ := h
    exact ⟨hq ▸ h1, hq ▸ h2, hq ▸ h3, hm _ h4⟩
  · intro s s' q h hq hm
    exact ⟨hq ▸ h.1, hm _ h.2⟩
  · intro s q hr hq hpre _
    refine ⟨doSVC s q V, GSteps.single hq (Step.ofHigherViewChange
      ⟨V, Or.inl ⟨d.val, hpre.2⟩, not_recovering_of hr q, hpre.1, rfl, rfl⟩), ?_,
      fun r hrq => doSVC_other _ hrq⟩
    obtain ⟨hv, hst, hds⟩ := doSVC_self (s := s) (p := q) V
    exact ⟨hv, hst, hds, by simp⟩
  · intro q hq
    rcases hpre q hq with h | h
    · exact Or.inl ⟨h, hsvc⟩
    · exact Or.inr h

/-- Every replica of `G` in view `V` sends DO-VIEW-CHANGE (§6.2). -/
theorem dvc_all {V : Nat} (hnd : G.Nodup) (hlen : G.length = c.f + 1)
    (s : Sys c Cmd) (hr : Reachable s) (hat : ∀ q ∈ G, AtV s V q) :
    ∃ s', GSteps G s s' ∧ (∀ q ∈ G, SentV s' V q) := by
  suffices h : ∃ s', GSteps G s s' ∧ (∀ q ∈ G, SentV s' V q) ∧
      (∀ q, q ∉ G → s'.procs q = s.procs q) by
    obtain ⟨s', hg, hpost, _⟩ := h
    exact ⟨s', hg, hpost⟩
  refine forall_list (G := G)
    (Pre := fun s q => AtV s V q ∧ ∀ r ∈ G, Msg.startViewChange V r.val ∈ s.msgs)
    (Post := fun s q => SentV s V q) ?_ ?_ ?_ G (fun _ h => h) s hr
    (fun q hq => Or.inl ⟨hat q hq, fun r hr => (hat r hr).2.2.2⟩)
  · intro s s' q h hq hm
    obtain ⟨h1, h2, h3, h4, h5⟩ := h
    exact ⟨hq ▸ h1, hq ▸ h2, hq ▸ h3, hm _ h4, hq ▸ hm _ h5⟩
  · intro s s' q h hq hm
    obtain ⟨⟨h1, h2, h3, h4⟩, h5⟩ := h
    exact ⟨⟨hq ▸ h1, hq ▸ h2, hq ▸ h3, hm _ h4⟩, fun r hr => hm _ (h5 r hr)⟩
  · intro s q _ hq hpre _
    obtain ⟨⟨hv, hst, hds, hsvc⟩, hall⟩ := hpre
    have hcard : card (s.msgs.filterMap (svcFrom (s.procs q).viewNum q.val)) ≥ c.f := by
      apply card_ge_of_others hnd hlen hq
      intro r hr hrq
      refine List.mem_filterMap.mpr ⟨_, hall r hr, ?_⟩
      have : r.val ≠ q.val := fun e => hrq (Fin.ext e)
      simp [svcFrom, hv, this]
    refine ⟨doDVC s q, GSteps.single hq (Step.ofSendDoViewChange ⟨hst, hds, hcard, rfl, rfl⟩),
      ?_, fun r hrq => by simp [doDVC, hrq]⟩
    refine ⟨by simp [doDVC, hv], by simp [doDVC, hst], by simp [doDVC], by simp [doDVC, hsvc], ?_⟩
    simp [doDVC, hv]

/-- A replica of a nonempty list that maximizes one measure, then another. -/
theorem exists_lex_max (l : List (Replica c)) (hne : l ≠ []) (f g : Replica c → Nat) :
    ∃ m ∈ l, ∀ q ∈ l, f q < f m ∨ (f q = f m ∧ g q ≤ g m) := by
  induction l with
  | nil => exact absurd rfl hne
  | cons a l ih =>
    by_cases hl : l = []
    · subst hl
      refine ⟨a, List.mem_cons_self .., fun q hq => ?_⟩
      rw [List.mem_singleton.mp hq]
      exact Or.inr ⟨rfl, Nat.le_refl _⟩
    · obtain ⟨m, hm, hmax⟩ := ih hl
      by_cases hbetter : f m < f a ∨ (f m = f a ∧ g m ≤ g a)
      · refine ⟨a, List.mem_cons_self .., fun q hq => ?_⟩
        rcases List.mem_cons.mp hq with rfl | hq
        · exact Or.inr ⟨rfl, Nat.le_refl _⟩
        · rcases hmax q hq with h | ⟨h, h'⟩ <;> rcases hbetter with h2 | ⟨h2, h2'⟩
          · exact Or.inl (Nat.lt_trans h h2)
          · exact Or.inl (h2 ▸ h)
          · exact Or.inl (h ▸ h2)
          · exact Or.inr ⟨h.trans h2, Nat.le_trans h' h2'⟩
      · refine ⟨m, List.mem_cons_of_mem _ hm, fun q hq => ?_⟩
        rcases List.mem_cons.mp hq with rfl | hq
        · omega
        · exact hmax q hq

/-! ### Starting view `V` -/

/--
The replicas of `G` are normal in view `V` with log `L`, its primary among
them; if the primary has not committed all of `L`, every backup of `G` has
acknowledged it.
-/
def Installed (G : List (Replica c)) (s : Sys c Cmd) (V : Nat) (L : List Cmd) : Prop :=
  primary c V ∈ G ∧
    (∀ q ∈ G, (s.procs q).viewNum = V ∧ (s.procs q).status = .normal ∧ (s.procs q).log = L) ∧
    ((s.procs (primary c V)).commitNum < L.length →
      ∀ q ∈ G, q ≠ primary c V → Msg.prepareOk V L.length q.val ∈ s.msgs)

/-- The replicas of `G` are normal in view `V`, its primary among them, all with log `L` committed. -/
def Synced (G : List (Replica c)) (s : Sys c Cmd) (V : Nat) (L : List Cmd) : Prop :=
  primary c V ∈ G ∧
    ∀ q ∈ G, (s.procs q).viewNum = V ∧ (s.procs q).status = .normal ∧ (s.procs q).log = L ∧
      (s.procs q).commitNum = L.length

/-- `primary V` starts view `V` from the DO-VIEW-CHANGEs of `G` (§6.3), and the rest install it (§6.4). -/
theorem start_all {V : Nat} (hnd : G.Nodup) (hlen : G.length = c.f + 1)
    (hP : primary c V ∈ G) (s : Sys c Cmd) (hr : Reachable s) (hsent : ∀ q ∈ G, SentV s V q) :
    ∃ s' L, GSteps G s s' ∧ Installed G s' V L := by
  let P := primary c V
  have hne : G ≠ [] := by
    intro h
    rw [h] at hlen
    simp at hlen
  obtain ⟨m, hmG, hmax⟩ := exists_lex_max G hne (fun q => (s.procs q).lastNormalView)
    (fun q => (s.procs q).log.length)
  let dvcOf : Replica c → Msg Cmd := fun q =>
    .doViewChange V (s.procs q).log (s.procs q).lastNormalView (s.procs q).commitNum q.val
  let Q := G.map dvcOf
  let L := (s.procs m).log
  let K := (Q.map dvcCommit).foldl max 0
  obtain ⟨hvP, hstP, _, _, _⟩ := hsent P hP
  have hsenders : Q.map dvcSender = G.map Fin.val := by
    simp only [Q, List.map_map]
    rfl
  have hstart : startView P s (doStartView s P Q L) := by
    refine ⟨hstP, by rw [hvP], Q, ?_, ?_, ?_, ?_, L, (s.procs m).lastNormalView,
      (s.procs m).commitNum, m.val, ?_, ?_, rfl, rfl⟩
    · intro x hx
      obtain ⟨q, hq, rfl⟩ := List.mem_map.mp hx
      refine ⟨(hsent q hq).2.2.2.2, ?_⟩
      simp [dvcOf, isDoViewChangeFor, hvP]
    · rw [hsenders]
      exact VsrTla.nodup_map_of_inj hnd (fun _ _ _ _ e => Fin.ext e)
    · simp [Q, hlen]
    · rw [hsenders]
      exact List.mem_map_of_mem hP
    · rw [hvP]
      exact List.mem_map_of_mem hmG
    · intro L₂ lnv₂ k₂ j₂ h₂
      rw [hvP] at h₂
      obtain ⟨q, hq, hqe⟩ := List.mem_map.mp h₂
      simp only [dvcOf, Msg.doViewChange.injEq] at hqe
      obtain ⟨_, rfl, rfl, _, _⟩ := hqe
      exact hmax q hq
  have hg1 : GSteps G s (doStartView s P Q L) := GSteps.single hP (Step.ofStartView hstart)
  let s1 := doStartView s P Q L
  have hr1 : Reachable s1 := hg1.reachable hr
  have hsv : Msg.startView V L K ∈ s1.msgs := by simp [s1, doStartView, hvP, K]
  have hP1 : (s1.procs P).viewNum = V ∧ (s1.procs P).status = .normal ∧ (s1.procs P).log = L ∧
      (s1.procs P).commitNum = K := by
    simp [s1, doStartView, hvP, K]
  -- The backups install the view.
  let Post : Sys c Cmd → Replica c → Prop := fun s q =>
    (s.procs q).viewNum = V ∧ (s.procs q).status = .normal ∧ (s.procs q).log = L ∧
      (q = P → (s.procs q).commitNum = K) ∧
      (q ≠ P → K < L.length → Msg.prepareOk V L.length q.val ∈ s.msgs)
  let Pre : Sys c Cmd → Replica c → Prop := fun s q =>
    (q = P ∧ Post s q) ∨ (q ≠ P ∧ (s.procs q).viewNum = V ∧ (s.procs q).status = .viewChange ∧
      Msg.startView V L K ∈ s.msgs)
  have hpost_stable : ∀ s s' q, Post s q → s'.procs q = s.procs q →
      (∀ m ∈ s.msgs, m ∈ s'.msgs) → Post s' q := by
    intro s s' q h hq hm
    obtain ⟨h1, h2, h3, h4, h5⟩ := h
    exact ⟨hq ▸ h1, hq ▸ h2, hq ▸ h3, fun e => hq ▸ h4 e, fun e hk => hm _ (h5 e hk)⟩
  obtain ⟨s2, hg2, hpost, _⟩ := forall_list (G := G) (Pre := Pre) (Post := Post) hpost_stable
    (by
      intro s s' q h hq hm
      rcases h with ⟨e, h⟩ | ⟨e, h1, h2, h3⟩
      · exact Or.inl ⟨e, hpost_stable s s' q h hq hm⟩
      · exact Or.inr ⟨e, hq ▸ h1, hq ▸ h2, hm _ h3⟩)
    (by
      intro s q hr hq hpre hnot
      rcases hpre with ⟨_, h⟩ | ⟨hqP, hv, hst, hsvm⟩
      · exact absurd h hnot
      · have hpq : primary c V ≠ q := fun e => hqP e.symm
        refine ⟨doAcceptStartView s q V L K, GSteps.single hq (Step.ofAcceptStartView
          ⟨not_recovering_of hr q, V, L, K, hsvm, hpq, Or.inr ⟨hv, hst⟩, rfl, rfl⟩), ?_,
          fun r hrq => by simp [doAcceptStartView, hrq]⟩
        refine ⟨by simp [doAcceptStartView], by simp [doAcceptStartView],
          by simp [doAcceptStartView], fun e => absurd e hqP, fun _ hk => ?_⟩
        simp [doAcceptStartView, hk])
    G (fun _ h => h) s1 hr1
    (by
      intro q hq
      by_cases hqP : q = P
      · subst hqP
        exact Or.inr ⟨hP1.1, hP1.2.1, hP1.2.2.1, fun _ => hP1.2.2.2, fun e => absurd rfl e⟩
      · obtain ⟨hv, hst, _, _, _⟩ := hsent q hq
        have hq1 : s1.procs q = s.procs q := by simp [s1, doStartView, hqP]
        exact Or.inl (Or.inr ⟨hqP, hq1 ▸ hv, hq1 ▸ hst, hsv⟩))
  refine ⟨s2, L, hg1.trans hg2, hP, fun q hq => ?_, fun hk q hq hqP => ?_⟩
  · obtain ⟨h1, h2, h3, _⟩ := hpost q hq
    exact ⟨h1, h2, h3⟩
  · obtain ⟨_, _, _, hK, _⟩ := hpost P hP
    obtain ⟨_, _, _, _, hack⟩ := hpost q hq
    exact hack hqP (hK rfl ▸ hk)

/-! ### Committing -/

/-- The primary commits `L` on its backups' PREPARE-OKs (§5.4), and they apply its COMMIT (§5.5). -/
theorem installed_to_synced {V : Nat} {L : List Cmd} (hnd : G.Nodup)
    (hlen : G.length = c.f + 1) (s : Sys c Cmd) (hr : Reachable s) (hin : Installed G s V L) :
    ∃ s', GSteps G s s' ∧ Synced G s' V L := by
  obtain ⟨hP, hall, hack⟩ := hin
  let P := primary c V
  obtain ⟨hvP, hstP, hlP⟩ := hall P hP
  have hprim : isPrimary s P := by
    show primary c (s.procs P).viewNum = P
    rw [hvP]
  obtain ⟨s1, hg1, hv1, hst1, hl1, hc1, hoth1⟩ : ∃ s1, GSteps G s s1 ∧
      (s1.procs P).viewNum = V ∧ (s1.procs P).status = .normal ∧ (s1.procs P).log = L ∧
      (s1.procs P).commitNum = L.length ∧ ∀ q, q ≠ P → s1.procs q = s.procs q := by
    by_cases hk : (s.procs P).commitNum < L.length
    · have hcard : card (ackers s (s.procs P).viewNum L.length P.val) ≥ c.f := by
        apply card_ge_of_others hnd hlen hP
        intro q hq hqP
        rw [hvP]
        exact mem_ackers.mpr ⟨L.length, hack hk q hq hqP, Nat.le_refl _,
          fun e => hqP (Fin.ext e)⟩
      refine ⟨doSetCommit s P L.length, GSteps.single hP (Step.ofCommitOps
        ⟨hstP, hprim, L.length, hk, by rw [hlP]; exact Nat.le_refl _, hcard, rfl, rfl⟩), ?_⟩
      exact ⟨by simp [doSetCommit, hvP], by simp [doSetCommit, hstP], by simp [doSetCommit, hlP],
        by simp [doSetCommit], fun q hq => by simp [doSetCommit, hq]⟩
    · have := commit_le_of hr P
      rw [hlP] at this
      exact ⟨s, .refl s, hvP, hstP, hlP, by omega, fun _ _ => rfl⟩
  have hr1 := hg1.reachable hr
  have hprim1 : isPrimary s1 P := by
    show primary c (s1.procs P).viewNum = P
    rw [hv1]
  let s2 := doSendCommit s1 P
  have hg2 : GSteps G s1 s2 :=
    GSteps.single hP (Step.ofSendCommit ⟨hst1, hprim1, rfl, rfl⟩)
  have hr2 := hg2.reachable hr1
  have hcm : Msg.commit V L.length ∈ s2.msgs := by simp [s2, doSendCommit, hv1, hc1]
  let Post : Sys c Cmd → Replica c → Prop := fun s q =>
    (s.procs q).viewNum = V ∧ (s.procs q).status = .normal ∧ (s.procs q).log = L ∧
      (s.procs q).commitNum = L.length
  let Pre : Sys c Cmd → Replica c → Prop := fun s q =>
    (q = P ∧ Post s q) ∨ (q ≠ P ∧ (s.procs q).viewNum = V ∧ (s.procs q).status = .normal ∧
      (s.procs q).log = L ∧ Msg.commit V L.length ∈ s.msgs)
  have hpost_stable : ∀ s s' q, Post s q → s'.procs q = s.procs q →
      (∀ m ∈ s.msgs, m ∈ s'.msgs) → Post s' q := by
    intro s s' q h hq _
    obtain ⟨h1, h2, h3, h4⟩ := h
    exact ⟨hq ▸ h1, hq ▸ h2, hq ▸ h3, hq ▸ h4⟩
  obtain ⟨s3, hg3, hpost, _⟩ := forall_list (G := G) (Pre := Pre) (Post := Post) hpost_stable
    (by
      intro s s' q h hq hm
      rcases h with ⟨e, h⟩ | ⟨e, h1, h2, h3, h4⟩
      · exact Or.inl ⟨e, hpost_stable s s' q h hq hm⟩
      · exact Or.inr ⟨e, hq ▸ h1, hq ▸ h2, hq ▸ h3, hm _ h4⟩)
    (by
      intro s q hr hq hpre hnot
      rcases hpre with ⟨_, h⟩ | ⟨hqP, hv, hst, hl, hcmm⟩
      · exact absurd h hnot
      · have hle := commit_le_of hr q
        rw [hl] at hle
        have hlt : (s.procs q).commitNum < L.length := by
          refine Nat.lt_of_le_of_ne hle (fun e => hnot ⟨hv, hst, hl, e⟩)
        have hnp : ¬ isPrimary s q := by
          show primary c (s.procs q).viewNum ≠ q
          rw [hv]
          exact fun e => hqP e.symm
        refine ⟨doSetCommit s q L.length, GSteps.single hq (Step.ofAcceptCommit
          ⟨hst, hnp, L.length, by rw [hv]; exact hcmm, hlt, by rw [hl]; exact Nat.le_refl _, rfl, rfl⟩), ?_,
          fun r hrq => by simp [doSetCommit, hrq]⟩
        exact ⟨by simp [doSetCommit, hv], by simp [doSetCommit, hst], by simp [doSetCommit, hl],
          by simp [doSetCommit]⟩)
    G (fun _ h => h) s2 hr2
    (by
      intro q hq
      by_cases hqP : q = P
      · subst hqP
        exact Or.inr ⟨hv1, hst1, hl1, hc1⟩
      · have hq2 : s2.procs q = s.procs q := hoth1 q hqP
        obtain ⟨hv, hst, hl⟩ := hall q hq
        exact Or.inl (Or.inr ⟨hqP, hq2 ▸ hv, hq2 ▸ hst, hq2 ▸ hl, hcm⟩))
  exact ⟨s3, hg1.trans (hg2.trans hg3), hP, hpost⟩

/-- From a synced state, `G` commits a new request (§5.2–§5.5). -/
theorem synced_extend {V : Nat} {L : List Cmd} (hnd : G.Nodup) (hlen : G.length = c.f + 1)
    (s : Sys c Cmd) (hr : Reachable s) (hs : Synced G s V L) (cmd : Cmd) (hcmd : cmd ∉ L) :
    ∃ s', GSteps G s s' ∧ Synced G s' V (L ++ [cmd]) := by
  obtain ⟨hP, hall⟩ := hs
  let P := primary c V
  obtain ⟨hvP, hstP, hlP, hcP⟩ := hall P hP
  have hprim : isPrimary s P := by
    show primary c (s.procs P).viewNum = P
    rw [hvP]
  let s1 := doRequest s P cmd
  have hg1 : GSteps G s s1 :=
    GSteps.single hP (Step.ofClientRequest ⟨hstP, hprim, cmd, by rw [hlP]; exact hcmd, rfl, rfl⟩)
  have hr1 := hg1.reachable hr
  have hprep : Msg.prepare V cmd (L.length + 1) L.length ∈ s1.msgs := by
    simp [s1, doRequest, hvP, hlP, hcP]
  have hP1 : (s1.procs P).viewNum = V ∧ (s1.procs P).status = .normal ∧
      (s1.procs P).log = L ++ [cmd] ∧ (s1.procs P).commitNum = L.length := by
    simp [s1, doRequest, hvP, hstP, hlP, hcP]
  let Post : Sys c Cmd → Replica c → Prop := fun s q =>
    (s.procs q).viewNum = V ∧ (s.procs q).status = .normal ∧ (s.procs q).log = L ++ [cmd] ∧
      (q = P → (s.procs q).commitNum = L.length) ∧
      (q ≠ P → Msg.prepareOk V (L.length + 1) q.val ∈ s.msgs)
  let Pre : Sys c Cmd → Replica c → Prop := fun s q =>
    (q = P ∧ Post s q) ∨ (q ≠ P ∧ (s.procs q).viewNum = V ∧ (s.procs q).status = .normal ∧
      (s.procs q).log = L ∧ Msg.prepare V cmd (L.length + 1) L.length ∈ s.msgs)
  have hpost_stable : ∀ s s' q, Post s q → s'.procs q = s.procs q →
      (∀ m ∈ s.msgs, m ∈ s'.msgs) → Post s' q := by
    intro s s' q h hq hm
    obtain ⟨h1, h2, h3, h4, h5⟩ := h
    exact ⟨hq ▸ h1, hq ▸ h2, hq ▸ h3, fun e => hq ▸ h4 e, fun e => hm _ (h5 e)⟩
  obtain ⟨s2, hg2, hpost, _⟩ := forall_list (G := G) (Pre := Pre) (Post := Post) hpost_stable
    (by
      intro s s' q h hq hm
      rcases h with ⟨e, h⟩ | ⟨e, h1, h2, h3, h4⟩
      · exact Or.inl ⟨e, hpost_stable s s' q h hq hm⟩
      · exact Or.inr ⟨e, hq ▸ h1, hq ▸ h2, hq ▸ h3, hm _ h4⟩)
    (by
      intro s q _ hq hpre hnot
      rcases hpre with ⟨_, h⟩ | ⟨hqP, hv, hst, hl, hpm⟩
      · exact absurd h hnot
      · have hnp : ¬ isPrimary s q := by
          show primary c (s.procs q).viewNum ≠ q
          rw [hv]
          exact fun e => hqP e.symm
        refine ⟨doAcceptPrepare s q cmd L.length, GSteps.single hq (Step.ofAcceptPrepare
          ⟨hst, hnp, cmd, (s.procs q).log.length + 1, L.length, by rw [hv, hl]; exact hpm,
            rfl, rfl, rfl⟩), ?_, fun r hrq => by simp [doAcceptPrepare, hrq]⟩
        exact ⟨by simp [doAcceptPrepare, hv], by simp [doAcceptPrepare, hst],
          by simp [doAcceptPrepare, hl], fun e => absurd e hqP,
          fun _ => by simp [doAcceptPrepare, hv, hl]⟩)
    G (fun _ h => h) s1 hr1
    (by
      intro q hq
      by_cases hqP : q = P
      · subst hqP
        exact Or.inr ⟨hP1.1, hP1.2.1, hP1.2.2.1, fun _ => hP1.2.2.2, fun e => absurd rfl e⟩
      · have hq1 : s1.procs q = s.procs q := by simp [s1, doRequest, hqP]
        obtain ⟨hv, hst, hl, _⟩ := hall q hq
        exact Or.inl (Or.inr ⟨hqP, hq1 ▸ hv, hq1 ▸ hst, hq1 ▸ hl, hprep⟩))
  have hin : Installed G s2 V (L ++ [cmd]) := by
    refine ⟨hP, fun q hq => ?_, fun _ q hq hqP => ?_⟩
    · obtain ⟨h1, h2, h3, _⟩ := hpost q hq
      exact ⟨h1, h2, h3⟩
    · obtain ⟨_, _, _, _, h5⟩ := hpost q hq
      simpa using h5 hqP
  obtain ⟨s3, hg3, hs3⟩ := installed_to_synced hnd hlen s2 ((hg1.trans hg2).reachable hr) hin
  exact ⟨s3, hg1.trans (hg2.trans hg3), hs3⟩

/-! ### Getting a replica to time out -/

/--
Some replica of `G` can time out: one that is not a normal primary. If every
replica of `G` is a normal primary, then either `G` is a single replica, in
the view it leads, or the one in the lower view moves to the higher on the
other's COMMIT (§5.1, §7) and can then time out.
-/
theorem driver_or_installed (hnd : G.Nodup) (hlen : G.length = c.f + 1) (s : Sys c Cmd) :
    (∃ s' d, GSteps G s s' ∧ d ∈ G ∧ ¬ ((s'.procs d).status = .normal ∧ isPrimary s' d)) ∨
      ∃ V L, Installed G s V L := by
  by_cases h : ∃ d ∈ G, ¬ ((s.procs d).status = .normal ∧ isPrimary s d)
  · obtain ⟨d, hd, hnp⟩ := h
    exact Or.inl ⟨s, d, .refl s, hd, hnp⟩
  have hall : ∀ d ∈ G, (s.procs d).status = .normal ∧ isPrimary s d := by
    intro d hd
    apply Classical.byContradiction
    intro hn
    exact h ⟨d, hd, hn⟩
  match G, hnd, hlen, hall with
  | [], _, hlen, _ => simp at hlen
  | [g], _, _, hall =>
    obtain ⟨hn, hpg⟩ := hall g (List.mem_singleton_self _)
    refine Or.inr ⟨(s.procs g).viewNum, (s.procs g).log, ?_, ?_, ?_⟩
    · rw [show primary c (s.procs g).viewNum = g from hpg]
      exact List.mem_singleton_self _
    · intro q hq
      rw [List.mem_singleton.mp hq]
      exact ⟨rfl, hn, rfl⟩
    · intro _ q hq hqP
      rw [List.mem_singleton.mp hq] at hqP
      exact absurd hpg.symm hqP
  | a :: b :: G', hnd, _, hall =>
    have hab : a ≠ b := by
      intro e
      subst e
      exact (List.nodup_cons.mp hnd).1 (List.mem_cons_self ..)
    have ha := hall a (List.mem_cons_self ..)
    have hb := hall b (List.mem_cons_of_mem _ (List.mem_cons_self ..))
    have hbG : b ∈ a :: b :: G' := List.mem_cons_of_mem _ (List.mem_cons_self ..)
    have haG : a ∈ a :: b :: G' := List.mem_cons_self ..
    have hne : (s.procs a).viewNum ≠ (s.procs b).viewNum := by
      intro e
      have hpa : primary c (s.procs a).viewNum = a := ha.2
      have hpb : primary c (s.procs b).viewNum = b := hb.2
      rw [e] at hpa
      exact hab (hpa.symm.trans hpb)
    -- The replica `x` in the lower view hears the COMMIT of `y`, the primary of the higher.
    have lower : ∀ x y, x ∈ a :: b :: G' → y ∈ a :: b :: G' →
        (s.procs x).status = .normal ∧ isPrimary s x →
        (s.procs y).status = .normal ∧ isPrimary s y →
        (s.procs x).viewNum < (s.procs y).viewNum →
        ∃ s' d, GSteps (a :: b :: G') s s' ∧ d ∈ a :: b :: G' ∧
          ¬ ((s'.procs d).status = .normal ∧ isPrimary s' d) := by
      intro x y hx hy hxp hyp hlt
      have hxy : x ≠ y := fun e => by subst e; omega
      let s1 := doSendCommit s y
      have hg1 : GSteps (a :: b :: G') s s1 :=
        GSteps.single hy (Step.ofSendCommit ⟨hyp.1, hyp.2, rfl, rfl⟩)
      have hx1 : s1.procs x = s.procs x := rfl
      have hcm : Msg.commit (s.procs y).viewNum (s.procs y).commitNum ∈ s1.msgs := by
        simp [s1, doSendCommit]
      let s2 := doLaterView s1 x (s.procs y).viewNum
      have hg2 : GSteps (a :: b :: G') s1 s2 :=
        GSteps.single hx (Step.ofLaterView ⟨by rw [hx1]; exact hxp.1, _, _, hcm, rfl,
          by rw [hx1]; exact hlt, rfl, rfl⟩)
      refine ⟨s2, x, hg1.trans hg2, hx, fun h => ?_⟩
      have : (s2.procs x).status = .viewChange := by simp [s2, doLaterView]
      rw [this] at h
      cases h.1
    rcases Nat.lt_or_gt_of_ne hne with hlt | hlt
    · exact Or.inl (lower a b haG hbG ha hb hlt)
    · exact Or.inl (lower b a hbG haG hb ha hlt)

/--
**Liveness, the protocol's part.** From any reachable state, any `f + 1`
replicas can on their own, with the others silent and without restarts,
reach a view whose primary is one of them, in which all of them are normal
with the same log, all of it committed.
-/
theorem reach_synced (hnd : G.Nodup) (hlen : G.length = c.f + 1) (s : Sys c Cmd)
    (hr : Reachable s) : ∃ s' V L, GSteps G s s' ∧ Synced G s' V L := by
  obtain ⟨s1, hg1, V, L, hin⟩ : ∃ s1, GSteps G s s1 ∧ ∃ V L, Installed G s1 V L := by
    rcases driver_or_installed hnd hlen s with ⟨s1, d, hg1, hd, hnp⟩ | ⟨V, L, hin⟩
    · have hr1 := hg1.reachable hr
      obtain ⟨g, hg⟩ : ∃ g, g ∈ G := by
        cases G with
        | nil => simp at hlen
        | cons g _ => exact ⟨g, List.mem_cons_self ..⟩
      let M := (G.map fun q => (s1.procs q).viewNum).foldl max 0
      have hM : ∀ q ∈ G, (s1.procs q).viewNum ≤ M :=
        fun q hq => le_foldl_max (List.mem_map_of_mem (f := fun q => (s1.procs q).viewNum) hq) 0
      let V := c.n * (M + 1) + g.val
      have hPV : primary c V = g := by
        apply Fin.ext
        show (c.n * (M + 1) + g.val) % c.n = g.val
        rw [Nat.mul_add_mod, Nat.mod_eq_of_lt g.isLt]
      have hMV : M < V := by
        have := Nat.le_mul_of_pos_left (M + 1) c.n_pos
        show M < c.n * (M + 1) + g.val
        omega
      have hdM := hM d hd
      obtain ⟨s2, hg2, hv2, hst2, hds2, hsvc2, hoth2⟩ :=
        timeouts hd hr1 hnp (V - (s1.procs d).viewNum - 1)
      have hVd : (s1.procs d).viewNum + (V - (s1.procs d).viewNum - 1) + 1 = V := by omega
      rw [hVd] at hv2 hsvc2
      have hr2 := hg2.reachable hr1
      obtain ⟨s3, hg3, hat3, _⟩ := follow_all G (fun _ h => h) s2 hr2 hsvc2 (by
        intro q hq
        by_cases hqd : q = d
        · subst hqd
          exact Or.inr ⟨hv2, hst2, hds2, hsvc2⟩
        · rw [hoth2 q hqd]
          exact Or.inl (Nat.lt_of_le_of_lt (hM q hq) hMV))
      have hr3 := hg3.reachable hr2
      obtain ⟨s4, hg4, hsent4⟩ := dvc_all hnd hlen s3 hr3 hat3
      have hr4 := hg4.reachable hr3
      obtain ⟨s5, L, hg5, hin⟩ := start_all hnd hlen (hPV ▸ hg) s4 hr4 hsent4
      exact ⟨s5, hg1.trans (hg2.trans (hg3.trans (hg4.trans hg5))), V, L, hin⟩
    · exact ⟨s, .refl s, V, L, hin⟩
  obtain ⟨s2, hg2, hs2⟩ := installed_to_synced hnd hlen s1 (hg1.reachable hr) hin
  exact ⟨s2, V, L, hg1.trans hg2, hs2⟩

/--
**Progress.** From any reachable state, any `f + 1` replicas can on their
own commit a new request: they reach a view whose primary is among them,
with log `L ++ [cmd]` committed at all of them.
-/
theorem progress (hnd : G.Nodup) (hlen : G.length = c.f + 1) (s : Sys c Cmd)
    (hr : Reachable s) (cmd : Cmd) :
    ∃ s' V L, GSteps G s s' ∧ Synced G s' V L ∧ cmd ∈ L := by
  obtain ⟨s1, V, L, hg1, hs1⟩ := reach_synced hnd hlen s hr
  by_cases hcmd : cmd ∈ L
  · exact ⟨s1, V, L, hg1, hs1, hcmd⟩
  · obtain ⟨s2, hg2, hs2⟩ := synced_extend hnd hlen s1 (hg1.reachable hr) hs1 cmd hcmd
    exact ⟨s2, V, L ++ [cmd], hg1.trans hg2, hs2, by simp⟩

end phases

end Vrr
