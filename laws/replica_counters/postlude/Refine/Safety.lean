module

public import Refine.Cluster

@[expose] public section

/-! The model's safety properties, of the code (SPECIFICATION.md §9). Every
run of a cluster of `Vsr.Replica`s is matched by a reachable state of the
model (`cluster_refines`), whose replicas the code's replicas show. So what
the model proves of its reachable states holds of the code's replicas, as they
read in their fields, and of the messages on the code's network: S2 Survival,
S3 Quorum, S4 One history per view, I2 and I6 with duplicate-free logs, and
M1 and M2 for every step of the cluster. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config} {A : Term → Prop}

/-- The replica `r` shows the view `v`, the status `st`, the last normal view
`lnv`, a log of the commands `A` and the commit-number `k`. -/
def Shows (r : Term) (v : Nat) (st : Vrr.Status) (lnv : Nat) (A : List Term) (k : Nat) : Prop :=
  Bound "view_number" r (.integer v) ∧ Bound "status" r (statusTerm st) ∧
    Bound "last_normal_view" r (.integer lnv) ∧ (∃ L, Bound "log" r (Term.list L) ∧ LogAbs 1 L A) ∧
    Bound "commit_number" r (.integer k)

theorem Shows.of_abs {r : Term} {ps : Vrr.ProcState Term} (abs : Abs r ps) :
    Shows r ps.viewNum ps.status ps.lastNormalView ps.log ps.commitNum :=
  ⟨abs.view, abs.status, abs.lnv, abs.log, abs.commit⟩

/-- A log entry carries one command. -/
theorem Entry.unique {n n' : Nat} {e cmd cmd' : Term} (h : Entry n e cmd) (h' : Entry n' e cmd') :
    n = n' ∧ cmd = cmd' := by
  obtain ⟨client, request, op, num, hc, hr, ho, rfl⟩ := h
  obtain ⟨client', request', op', num', hc', hr', ho', rfl⟩ := h'
  obtain rfl := bound_unique hc hc'
  obtain rfl := bound_unique hr hr'
  obtain rfl := bound_unique ho ho'
  have := bound_unique num num'
  simp only [Term.integer.injEq, Int.natCast_inj] at this
  exact ⟨this, rfl⟩

/-- A log carries one list of commands. -/
theorem LogAbs.unique : ∀ {m : Nat} {L A A' : List Term}, LogAbs m L A → LogAbs m L A' → A = A'
  | _, [], [], [], _, _ => rfl
  | _, _ :: _, _ :: _, _ :: _, ⟨e, rest⟩, ⟨e', rest'⟩ => by
    rw [(Entry.unique e e').2, LogAbs.unique rest rest']
  | _, [], _ :: _, _, h, _ => h.elim
  | _, _ :: _, [], _, h, _ => h.elim
  | _, [], [], _ :: _, _, h => h.elim
  | _, _ :: _, _ :: _, [], _, h => h.elim

/-- What a replica shows, it shows one way. -/
theorem Shows.unique {r : Term} {v v' lnv lnv' k k' : Nat} {st st' : Vrr.Status} {A A' : List Term}
    (h : Shows r v st lnv A k) (h' : Shows r v' st' lnv' A' k') :
    v = v' ∧ st = st' ∧ lnv = lnv' ∧ A = A' ∧ k = k' := by
  obtain ⟨hv, hs, hl, ⟨L, hL, hA⟩, hk⟩ := h
  obtain ⟨hv', hs', hl', ⟨L', hL', hA'⟩, hk'⟩ := h'
  obtain rfl := list_inj (bound_unique hL hL')
  have ev := bound_unique hv hv'
  have el := bound_unique hl hl'
  have ek := bound_unique hk hk'
  simp only [Term.integer.injEq, Int.natCast_inj] at ev el ek
  exact ⟨ev, statusTerm_inj (bound_unique hs hs'), el, LogAbs.unique hA hA', ek⟩

/-- Every replica of a run shows a view, a status, a last normal view, a log
and a commit-number. -/
theorem cluster_shows {depth : Nat} {ids : Vrr.Replica c → Term} {cs : Cluster c}
    (run : ClusterReach depth ids cs) (p : Vrr.Replica c) :
    ∃ v st lnv A k, Shows (cs.reps p) v st lnv A k := by
  obtain ⟨s, rel⟩ := cluster_refines run
  exact ⟨_, _, _, _, _, Shows.of_abs (rel.holds p).abs⟩

/-- What the replicas of a run show is what the replicas of a related
reachable state of the model hold. -/
theorem shows_procs {d : Dispatcher} {ids : Vrr.Replica c → Term} {cs : Cluster c} {s : Vrr.Sys c Term}
    (rel : ClusterRel d ids cs s) {p : Vrr.Replica c} {v lnv k : Nat} {st : Vrr.Status} {A : List Term}
    (shows : Shows (cs.reps p) v st lnv A k) :
    (s.procs p).viewNum = v ∧ (s.procs p).status = st ∧ (s.procs p).lastNormalView = lnv ∧
      (s.procs p).log = A ∧ (s.procs p).commitNum = k :=
  (Shows.of_abs (rel.holds p).abs).unique shows

/-- I2, I6 and duplicate-free logs, of the code: a replica's commit-number is
within its log, its last normal view is at most its view and is its view
while it is normal, and its log has no command twice. -/
theorem cluster_well_formed {depth : Nat} {ids : Vrr.Replica c → Term} {cs : Cluster c}
    (run : ClusterReach depth ids cs) {p : Vrr.Replica c} {v lnv k : Nat} {st : Vrr.Status} {A : List Term}
    (shows : Shows (cs.reps p) v st lnv A k) :
    k ≤ A.length ∧ lnv ≤ v ∧ (st = .normal → lnv = v) ∧ A.Nodup := by
  obtain ⟨s, rel⟩ := cluster_refines run
  obtain ⟨rfl, rfl, rfl, rfl, rfl⟩ := shows_procs rel shows
  exact Vrr.wellFormed rel.reach p

/-- S2 Survival, of the code: what a replica committed while last normal in
some view is in the log of every replica normal in a later view. -/
theorem cluster_survival {depth : Nat} {ids : Vrr.Replica c → Term} {cs : Cluster c}
    (run : ClusterReach depth ids cs) {a b : Vrr.Replica c}
    {va lnva ka vb lnvb kb : Nat} {sta : Vrr.Status} {Aa Ab : List Term}
    (showsA : Shows (cs.reps a) va sta lnva Aa ka) (showsB : Shows (cs.reps b) vb .normal lnvb Ab kb)
    (later : lnva < vb) : Aa.take ka <+: Ab := by
  obtain ⟨s, rel⟩ := cluster_refines run
  obtain ⟨-, -, hla, hAa, hka⟩ := shows_procs rel showsA
  obtain ⟨hvb, hsb, -, hAb, -⟩ := shows_procs rel showsB
  have := Vrr.survival rel.reach a b hsb (by omega)
  simpa [Vrr.committed, hAa, hka, hAb] using this

/-- S3 Quorum, of the code: what a replica has committed is in the logs of
`f + 1` different replicas. -/
theorem cluster_quorum {depth : Nat} {ids : Vrr.Replica c → Term} {cs : Cluster c}
    (run : ClusterReach depth ids cs) {a : Vrr.Replica c} {va lnva ka : Nat} {sta : Vrr.Status}
    {Aa : List Term} (showsA : Shows (cs.reps a) va sta lnva Aa ka) :
    ∃ Q : List (Vrr.Replica c), Q.Nodup ∧ c.f + 1 ≤ Q.length ∧
      ∀ b ∈ Q, ∀ vb stb lnvb Ab kb, Shows (cs.reps b) vb stb lnvb Ab kb → Aa.take ka <+: Ab := by
  obtain ⟨s, rel⟩ := cluster_refines run
  obtain ⟨-, -, -, rfl, rfl⟩ := shows_procs rel showsA
  obtain ⟨Q, nodup, size, held⟩ := Vrr.quorum rel.reach a
  refine ⟨Q, nodup, size, fun b hb vb stb lnvb Ab kb showsB => ?_⟩
  obtain ⟨-, -, -, rfl, -⟩ := shows_procs rel showsB
  exact held b hb

/-- A START-VIEW on the code's network is one of the model's. -/
theorem MsgAbs.startView_of {ids : Vrr.Replica c → Term} {to m : Term} {M : Vrr.Msg Term}
    (abs : MsgAbs ids to m M) (struct : Bound "__struct__" m (.atom "Elixir.Vsr.Message.StartView")) :
    ∃ (v : Nat) (L cmds : List Term) (k : Nat), Bound "view" m (.integer v) ∧ Bound "log" m (Term.list L) ∧
      LogAbs 1 L cmds ∧ Bound "commit_number" m (.integer k) ∧ M = .startView v cmds k := by
  rcases abs with ⟨_, _, _, _, s, -⟩ | ⟨_, _, _, s, -⟩ | ⟨_, _, s, -⟩ | ⟨_, _, s, -⟩ |
    ⟨_, _, _, _, _, _, s, -⟩ | ⟨v, L, cmds, k, -, view, log, entries, -, commit, rfl⟩ | ⟨_, _, _, s, -⟩ |
    ⟨_, _, _, _, _, _, s, -⟩
  all_goals first
    | exact ⟨v, L, cmds, k, view, log, entries, commit, rfl⟩
    | exact absurd (bound_unique s struct) (by simp)

/-- A PREPARE on the code's network is one of the model's. -/
theorem MsgAbs.prepare_of {ids : Vrr.Replica c → Term} {to m : Term} {M : Vrr.Msg Term}
    (abs : MsgAbs ids to m M) (struct : Bound "__struct__" m (.atom "Elixir.Vsr.Message.Prepare")) :
    ∃ (v : Nat) (cmd : Term) (n k : Nat), Bound "view" m (.integer v) ∧ Entry n m cmd ∧
      M = .prepare v cmd n k := by
  rcases abs with ⟨v, cmd, n, k, -, view, entry, -, rfl⟩ | ⟨_, _, _, s, -⟩ | ⟨_, _, s, -⟩ | ⟨_, _, s, -⟩ |
    ⟨_, _, _, _, _, _, s, -⟩ | ⟨_, _, _, _, s, -⟩ | ⟨_, _, _, s, -⟩ | ⟨_, _, _, _, _, _, s, -⟩
  all_goals first
    | exact ⟨v, cmd, n, k, view, entry, rfl⟩
    | exact absurd (bound_unique s struct) (by simp)

/-- S4 One history per view, of the code: any two START-VIEWs on the network
for a view carry the same commands and commit-number, and any two PREPAREs for
a view and op-number the same command. -/
theorem cluster_one_history {depth : Nat} {ids : Vrr.Replica c → Term} {cs : Cluster c}
    (run : ClusterReach depth ids cs) :
    (∀ to m to' m' (v : Nat) (L L' A A' : List Term) (k k' : Nat), (to, m) ∈ cs.net → (to', m') ∈ cs.net →
      Bound "__struct__" m (.atom "Elixir.Vsr.Message.StartView") →
      Bound "__struct__" m' (.atom "Elixir.Vsr.Message.StartView") →
      Bound "view" m (.integer v) → Bound "view" m' (.integer v) →
      Bound "log" m (Term.list L) → LogAbs 1 L A → Bound "log" m' (Term.list L') → LogAbs 1 L' A' →
      Bound "commit_number" m (.integer k) → Bound "commit_number" m' (.integer k') → A = A' ∧ k = k') ∧
    (∀ to m to' m' (v n : Nat) (cmd cmd' : Term), (to, m) ∈ cs.net → (to', m') ∈ cs.net →
      Bound "__struct__" m (.atom "Elixir.Vsr.Message.Prepare") →
      Bound "__struct__" m' (.atom "Elixir.Vsr.Message.Prepare") →
      Bound "view" m (.integer v) → Bound "view" m' (.integer v) → Entry n m cmd → Entry n m' cmd' →
      cmd = cmd') := by
  obtain ⟨s, rel⟩ := cluster_refines run
  have one := Vrr.oneHistory rel.reach
  have tagged : "Elixir.Vsr.Message.StartView" ∈ modelled ∧ "Elixir.Vsr.Message.Prepare" ∈ modelled := by
    simp [modelled]
  refine ⟨fun to m to' m' v L L' A A' k k' hm hm' s s' hv hv' hL hA hL' hA' hk hk' => ?_,
    fun to m to' m' v n cmd cmd' hm hm' s s' hv hv' he he' => ?_⟩
  · obtain ⟨M, abs, inM⟩ := rel.net to m hm _ tagged.1 s
    obtain ⟨M', abs', inM'⟩ := rel.net to' m' hm' _ tagged.1 s'
    obtain ⟨v₀, L₀, A₀, k₀, hv₀, hL₀, hA₀, hk₀, rfl⟩ := abs.startView_of s
    obtain ⟨v₁, L₁, A₁, k₁, hv₁, hL₁, hA₁, hk₁, rfl⟩ := abs'.startView_of s'
    obtain rfl := list_inj (bound_unique hL hL₀)
    obtain rfl := list_inj (bound_unique hL' hL₁)
    obtain rfl := LogAbs.unique hA hA₀
    obtain rfl := LogAbs.unique hA' hA₁
    have e₀ := bound_unique hv hv₀
    have e₁ := bound_unique hv' hv₁
    have f₀ := bound_unique hk hk₀
    have f₁ := bound_unique hk' hk₁
    simp only [Term.integer.injEq, Int.natCast_inj] at e₀ e₁ f₀ f₁
    subst e₀ e₁ f₀ f₁
    exact one.1 _ _ _ _ _ inM inM'
  · obtain ⟨M, abs, inM⟩ := rel.net to m hm _ tagged.2 s
    obtain ⟨M', abs', inM'⟩ := rel.net to' m' hm' _ tagged.2 s'
    obtain ⟨v₀, cmd₀, n₀, k₀, hv₀, he₀, rfl⟩ := abs.prepare_of s
    obtain ⟨v₁, cmd₁, n₁, k₁, hv₁, he₁, rfl⟩ := abs'.prepare_of s'
    obtain ⟨rfl, rfl⟩ := Entry.unique he he₀
    obtain ⟨rfl, rfl⟩ := Entry.unique he' he₁
    have e₀ := bound_unique hv hv₀
    have e₁ := bound_unique hv' hv₁
    simp only [Term.integer.injEq, Int.natCast_inj] at e₀ e₁
    subst e₀ e₁
    exact one.2 _ _ _ _ _ _ inM inM'

/-- Steps keep views and commit-numbers from decreasing and committed
commands growing, for every replica (M1, M2). -/
theorem Steps.monotone {p : Vrr.Replica c} {s s' : Vrr.Sys c Term} (steps : Steps A p s s')
    (reach : Vrr.Reachable s) : Vrr.Monotone s s' := by
  induction steps with
  | refl => exact fun _ => ⟨Nat.le_refl _, Nat.le_refl _, List.prefix_refl _⟩
  | step step _ _ ih =>
    intro q
    obtain ⟨v₁, k₁, c₁⟩ := Vrr.monotone reach ⟨_, Or.inl step⟩ q
    obtain ⟨v₂, k₂, c₂⟩ := ih (.step reach ⟨_, Or.inl step⟩) q
    exact ⟨Nat.le_trans v₁ v₂, Nat.le_trans k₁ k₂, c₁.trans c₂⟩

/-- M1 and M2, of the code: no step of a run, crashes and restarts included,
lowers a replica's view or commit-number, and every step keeps its committed
commands a prefix of its later ones. -/
theorem cluster_monotone {depth : Nat} {ids : Vrr.Replica c → Term} {cs cs' : Cluster c}
    (run : ClusterReach depth ids cs) (step : ClusterStep (disp (depth + 2)) ids cs cs') (p : Vrr.Replica c)
    {v v' lnv lnv' k k' : Nat} {st st' : Vrr.Status} {A A' : List Term}
    (shows : Shows (cs.reps p) v st lnv A k) (shows' : Shows (cs'.reps p) v' st' lnv' A' k') :
    v ≤ v' ∧ k ≤ k' ∧ A.take k <+: A'.take k' := by
  obtain ⟨s, rel⟩ := cluster_refines run
  obtain ⟨s', rel', q, _, steps⟩ := cluster_step depth rel step
  obtain ⟨rfl, -, -, rfl, rfl⟩ := shows_procs rel shows
  obtain ⟨rfl, -, -, rfl, rfl⟩ := shows_procs rel' shows'
  exact steps.monotone rel.reach p

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
