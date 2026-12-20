module

public import Vrr.Model

@[expose] public section

/-! The commands of the model come from clients: a step of a replica other
than accepting a request (§5.2) only moves commands from logs and messages
to other logs and messages. So a property every command a client sends has
holds of every command in the system (`CmdsOk.step`).

The code needs this of the commands it executes: `Vsr.LawKv` executes the
operations it knows, and raises on any other. -/

namespace Vrr

variable {c : Config} {Cmd : Type} [DecidableEq Cmd]

/-- The commands a message carries. -/
def Msg.cmds : Msg Cmd → List Cmd
  | .prepare _ cmd _ _ => [cmd]
  | .doViewChange _ log _ _ _ => log
  | .startView _ log _ => log
  | .newState _ l _ _ _ => l
  | .recoveryResponse _ _ (some (log, _)) _ _ => log
  | _ => []

/-- Every command in the logs and on the network has the property `P`. -/
def CmdsOk (P : Cmd → Prop) (s : Sys c Cmd) : Prop :=
  (∀ q, ∀ x ∈ (s.procs q).log, P x) ∧ ∀ m ∈ s.msgs, ∀ x ∈ m.cmds, P x

theorem CmdsOk.log {P : Cmd → Prop} {s : Sys c Cmd} (ok : CmdsOk P s) (q : Replica c) :
    ∀ x ∈ (s.procs q).log, P x := ok.1 q

theorem CmdsOk.msg {P : Cmd → Prop} {s : Sys c Cmd} (ok : CmdsOk P s) {m : Msg Cmd} (h : m ∈ s.msgs) :
    ∀ x ∈ m.cmds, P x := ok.2 m h

/-- A step that sets `p`'s state to one whose commands have `P`, and sends
messages whose commands have `P`. -/
theorem CmdsOk.of_update {P : Cmd → Prop} {s s' : Sys c Cmd} {p : Replica c} {ps : ProcState Cmd}
    {extra : List (Msg Cmd)} (ok : CmdsOk P s) (procs : s'.procs = update s.procs p ps)
    (log : ∀ x ∈ ps.log, P x) (msgs : s'.msgs = s.msgs ++ extra) (sent : ∀ m ∈ extra, ∀ x ∈ m.cmds, P x) :
    CmdsOk P s' := by
  refine ⟨fun q x hx => ?_, fun m hm x hx => ?_⟩
  · rw [procs] at hx
    by_cases hq : q = p
    · subst hq; simp [update] at hx; exact log x hx
    · simp [update, hq] at hx; exact ok.1 q x hx
  · rw [msgs] at hm
    rcases List.mem_append.mp hm with hm | hm
    · exact ok.2 m hm x hx
    · exact sent m hm x hx

/-- A step that changes no replica's state. -/
theorem CmdsOk.of_same {P : Cmd → Prop} {s s' : Sys c Cmd} {extra : List (Msg Cmd)} (ok : CmdsOk P s)
    (procs : s'.procs = s.procs) (msgs : s'.msgs = s.msgs ++ extra)
    (sent : ∀ m ∈ extra, ∀ x ∈ m.cmds, P x) : CmdsOk P s' := by
  refine ⟨fun q x hx => ?_, fun m hm x hx => ?_⟩
  · rw [procs] at hx; exact ok.1 q x hx
  · rw [msgs] at hm
    rcases List.mem_append.mp hm with hm | hm
    · exact ok.2 m hm x hx
    · exact sent m hm x hx

/-- Every step keeps every command having `P`, given that a request it
accepts has `P`. -/
theorem CmdsOk.step {P : Cmd → Prop} {s s' : Sys c Cmd} {p : Replica c} (ok : CmdsOk P s)
    (step : Step p s s') (request : clientRequest p s s' → ∀ x ∈ (s'.procs p).log, P x) : CmdsOk P s' := by
  have own := ok.1 p
  rcases step with h | h | h | h | h | h | h | h | h | h | h | h | h | h
  · -- clientRequest
    have new := request h
    obtain ⟨-, -, cmd, -, procs, msgs⟩ := h
    have mine : ∀ x ∈ (s.procs p).log ++ [cmd], P x := by
      have := new; rw [procs] at this; simpa [update] using this
    refine ok.of_update procs mine msgs ?_
    intro m hm x hx
    simp only [List.mem_singleton] at hm
    subst hm
    simp only [Msg.cmds, List.mem_singleton] at hx
    subst hx
    exact mine _ (by simp)
  · obtain ⟨-, -, procs, msgs⟩ := h
    exact ok.of_same procs msgs (by simp [Msg.cmds])
  · obtain ⟨-, -, k, -, -, -, procs, msgs⟩ := h
    exact ok.of_update (extra := []) procs own (by simp [msgs]) (by simp)
  · obtain ⟨-, -, cmd, n, k, sent, -, procs, msgs⟩ := h
    refine ok.of_update procs ?_ msgs (by simp [Msg.cmds])
    intro x hx
    rcases List.mem_append.mp hx with hx | hx
    · exact own x hx
    · simp only [List.mem_singleton] at hx; subst hx
      exact ok.2 _ sent x (by simp [Msg.cmds])
  · obtain ⟨-, -, k, -, -, -, procs, msgs⟩ := h
    exact ok.of_update (extra := []) procs own (by simp [msgs]) (by simp)
  · obtain ⟨-, -, -, procs, msgs⟩ := h
    exact ok.of_update procs own msgs (by simp [Msg.cmds])
  · obtain ⟨w, -, -, -, procs, msgs⟩ := h
    exact ok.of_update procs own msgs (by simp [Msg.cmds])
  · obtain ⟨-, -, -, procs, msgs⟩ := h
    exact ok.of_update procs own msgs (by simpa [Msg.cmds] using own)
  · obtain ⟨-, -, Q, hQ, -, -, -, log, lnv, k, j, mem, -, procs, msgs⟩ := h
    have fromQ : ∀ x ∈ log, P x := fun x hx => ok.2 _ (hQ _ mem).1 x (by simpa [Msg.cmds] using hx)
    exact ok.of_update procs fromQ msgs (by simpa [Msg.cmds] using fromQ)
  · obtain ⟨-, w, log, k, sent, -, -, procs, msgs⟩ := h
    have fromM : ∀ x ∈ log, P x := fun x hx => ok.2 _ sent x (by simpa [Msg.cmds] using hx)
    refine ok.of_update procs fromM msgs ?_
    split <;> simp [Msg.cmds]
  · obtain ⟨-, m, w, -, -, -, procs, msgs⟩ := h
    exact ok.of_update procs own msgs (by simp [Msg.cmds])
  · obtain ⟨-, procs, msgs⟩ := h
    exact ok.of_same procs msgs (by simp [Msg.cmds])
  · obtain ⟨-, n', i, -, -, -, procs, msgs⟩ := h
    exact ok.of_same procs msgs (by
      simp only [List.mem_singleton, forall_eq, Msg.cmds]
      exact fun x hx => own x (List.mem_of_mem_drop hx))
  · obtain ⟨l, n, k, sent, -, cases, msgs⟩ := h
    have fromM : ∀ x ∈ l, P x := fun x hx => ok.2 _ sent x (by simpa [Msg.cmds] using hx)
    rcases cases with ⟨-, -, procs⟩ | ⟨-, -, procs⟩
    · refine ok.of_update procs ?_ msgs (by simp [Msg.cmds])
      intro x hx
      rcases List.mem_append.mp hx with hx | hx
      · exact own x hx
      · exact fromM x hx
    · refine ok.of_update procs ?_ msgs (by simp [Msg.cmds])
      intro x hx
      rcases List.mem_append.mp hx with hx | hx
      · exact own x (List.mem_of_mem_take hx)
      · exact fromM x hx

/-- Every property of all commands `s` has, `s'` has: the steps from `s` to
`s'` brought in no command. -/
def CmdsKept (s s' : Sys c Cmd) : Prop := ∀ P : Cmd → Prop, CmdsOk P s → CmdsOk P s'

theorem CmdsKept.refl (s : Sys c Cmd) : CmdsKept s s := fun _ ok => ok

theorem CmdsKept.trans {s₁ s₂ s₃ : Sys c Cmd} (a : CmdsKept s₁ s₂) (b : CmdsKept s₂ s₃) : CmdsKept s₁ s₃ :=
  fun P ok => b P (a P ok)

/-- A step that keeps its replica's log brings in no command. -/
theorem CmdsKept.step {s s' : Sys c Cmd} {p : Replica c} (step : Step p s s')
    (log : (s'.procs p).log = (s.procs p).log) : CmdsKept s s' :=
  fun P ok => ok.step step fun _ => log ▸ ok.1 p

/-- A step that sends no PREPARE is not a client's request, and brings in no
command. -/
theorem CmdsKept.of_msgs {s s' : Sys c Cmd} {p : Replica c} (step : Step p s s')
    (notPrepare : ∀ v cmd n k, s'.msgs ≠ s.msgs ++ [.prepare v cmd n k]) : CmdsKept s s' :=
  fun P ok => ok.step step fun ⟨_, _, _, _, _, msgs⟩ => absurd msgs (notPrepare _ _ _ _)

/-- Every property of all commands `s` has, and that every command `A` allows
has, `s'` has: the steps from `s` to `s'` brought in only commands `A`
allows. -/
def CmdsFrom (A : Cmd → Prop) (s s' : Sys c Cmd) : Prop :=
  ∀ P : Cmd → Prop, CmdsOk P s → (∀ x, A x → P x) → CmdsOk P s'

theorem CmdsFrom.refl (A : Cmd → Prop) (s : Sys c Cmd) : CmdsFrom A s s := fun _ ok _ => ok

theorem CmdsFrom.trans {A : Cmd → Prop} {s₁ s₂ s₃ : Sys c Cmd} (a : CmdsFrom A s₁ s₂) (b : CmdsFrom A s₂ s₃) :
    CmdsFrom A s₁ s₃ :=
  fun P ok allowed => b P (a P ok allowed) allowed

theorem CmdsKept.from {A : Cmd → Prop} {s s' : Sys c Cmd} (kept : CmdsKept s s') : CmdsFrom A s s' :=
  fun P ok _ => kept P ok

/-- A client's request for a command `A` allows. -/
theorem CmdsFrom.request {A : Cmd → Prop} {s s' : Sys c Cmd} {p : Replica c} {cmd : Cmd}
    (step : Step p s s') (log : (s'.procs p).log = (s.procs p).log ++ [cmd]) (asked : A cmd) : CmdsFrom A s s' :=
  fun P ok allowed => ok.step step fun _ x hx => by
    rw [log] at hx
    rcases List.mem_append.mp hx with hx | hx
    · exact ok.1 p x hx
    · rw [List.mem_singleton.mp hx]
      exact allowed _ asked

/-- No command of the initial state. -/
theorem CmdsOk.init {P : Cmd → Prop} {s : Sys c Cmd} (init : Init s) : CmdsOk P s := by
  obtain ⟨msgs, procs⟩ := init
  refine ⟨fun q x hx => ?_, fun m hm => ?_⟩
  · rw [procs] at hx; simp [initProc] at hx
  · rw [msgs] at hm; simp at hm

end Vrr
